;;;; emu/cpu.lisp -- the machine state: everything the processor remembers
;;;; between instructions, and nothing else.
;;;; Source of truth: doc/instruction-set.md "Conventions"; doc/design.md
;;;; "Status word", "Interrupts and traps", "Protection and privilege".

(in-package #:j18/emu)

(deftype cpu-state () '(member :running :halted :waiting))
(deftype level-mask () '(unsigned-byte 8))   ; bit n = level n, 1-7; bit 0 unused
(deftype fault-kind () '(member nil :fetch :read :write :protected :nonexistent :bad-map))

(defclass j18-cpu ()
  (;; Registers.
   (regs :accessor regs
         :initform (make-array 7 :element-type 'word :initial-element 0)
         :type (simple-array word (7))
         :documentation "R0-R6. Reg code 7 is ISP or 'no register' by instruction, never an index here.")
   (pc  :accessor pc  :initform 0 :type word)
   (isp :accessor isp :initform 0 :type word
        :documentation "Interrupt stack pointer, PI's data word. Resets to 0; the first push wraps to 777777.")
   (st  :accessor st  :initform 0 :type word
        :documentation "Status word: C V ND T in bits 0-3, U at 9, PRI at 10-12.")
   (held :accessor held
         :initform (make-array 7 :element-type 'word :initial-element 0)
         :type (simple-array word (7))
         :documentation "R0-R6 as they stood when the instruction began, which is what a fault
puts back. BLT moves it up after each word, its pair being its progress.")
   ;; Execution state.
   (state :accessor state :initform :running :type cpu-state
          :documentation "Running takes any interrupt above PRI; waiting likewise and becomes running;
halted takes only level 7 and becomes running.")
   (halt-code :accessor halt-code :initform 0 :type (unsigned-byte 12))
   ;; The PI device.
   (irq :accessor irq :initform 0 :type level-mask
        :documentation "Levels currently requesting, set by devices and the console key.")
   (pi-enable :accessor pi-enable :initform 0 :type level-mask
              :documentation "The PI CSR's enabled levels. A level interrupts when requested, enabled and above PRI.")
   (isplim :accessor isplim :initform 0 :type word
           :documentation "Interrupt stack limit, PI's word 2. A push through ISP crossing it downward
raises the stack trap; any other entry beginning below it halts. 0 checks nothing.")
   (stack-crossed :accessor stack-crossed :initform nil
                  :documentation "ISP crossed ISPLIM since the last stack trap; consumed by the next entry.")
   ;; The APR device.
   (lbase :accessor lbase :initform 0 :type word)
   (llim  :accessor llim  :initform 0 :type word :documentation "Low-segment limit in words; 0 means no segment.")
   (hbase :accessor hbase :initform 0 :type word)
   (hlim  :accessor hlim  :initform 0 :type word)
   (hprot :accessor hprot :initform nil :documentation "High segment write-protected.")
   (apr-mode :accessor apr-mode :initform 0 :type (unsigned-byte 2)
             :documentation "MODE, APR word 8: bit 0 for the low half of the user space and bit 1
for the high, clear for a segment and set for a page map. Zero at reset.")
   (fault-addr :accessor fault-addr :initform 0 :type word
               :documentation "Virtual address of the last fault, or the executed address of a trap under XCT.")
   (fault-kind :accessor fault-kind :initform nil :type fault-kind)
   ;; The I/O page: one slot per 16-word block, nil where no device is.
   (devices :accessor devices
            :initform (make-array 256 :initial-element nil)
            :type (simple-vector 256))
   (rom :accessor rom :initarg :rom :initform t
        :documentation "True when the ROM banks, 0-7777 and 20000-27777, ignore stores, as
the hardware's do. Nil makes them RAM, for a test that puts a bare program
and its data at low addresses.")
   ;; Bookkeeping.
   (icount :accessor icount :initform 0 :type (integer 0)
           :documentation "Instructions retired, for the clock, for tests and for single-step.")
   (memory :accessor memory
           :type (simple-array word (*))
           :documentation "Physical memory. Its length is the machine's size: the full
address space by default, less on a small machine and up to 4M words on a
large one (:memory-words at make-instance).")))

(defmethod shared-initialize :after ((cpu j18-cpu) slots &key (memory-words +memory-words+))
  (declare (ignore slots))
  "MEMORY-WORDS sizes physical memory: 2^18 fills natural memory, the 256K
words an 18-bit address reaches; 2^17 or 2^16 is a small machine; more, up
to 2^22, is memory only a page map reaches. The ROM and the I/O page lie
below any size worth having, so the map is the same; only the top of
memory moves. (On
SHARED-INITIALIZE, since emu/device.lisp owns the INITIALIZE-INSTANCE
method that installs the processor devices.)"
  (unless (<= 1 memory-words +physical-words+)
    (error "memory of ~D words: a machine has at most ~D" memory-words +physical-words+))
  (setf (slot-value cpu 'memory)
        (make-array memory-words :element-type 'word :initial-element 0)))

(declaim (inline memtop))
(defun memtop (cpu)
  "The address of the last word of natural memory, the memory an 18-bit
address reaches with no map: 777777 on a machine of 256K words or more."
  (1- (min (length (memory cpu)) +memory-words+)))

(declaim (inline npages))
(defun npages (cpu)
  "The number of whole pages of physical memory, natural memory included."
  (floor (length (memory cpu)) +page-words+))

(defmacro with-cpu ((cpu) &body body)
  "Bind every accessor as a place: (with-cpu (cpu) (setf pc 0))."
  `(with-accessors ((regs regs) (pc pc) (isp isp) (st st)
                    (state state) (halt-code halt-code)
                    (irq irq) (pi-enable pi-enable) (isplim isplim) (stack-crossed stack-crossed)
                    (lbase lbase) (llim llim) (hbase hbase) (hlim hlim) (hprot hprot) (apr-mode apr-mode)
                    (fault-addr fault-addr) (fault-kind fault-kind)
                    (icount icount) (memory memory))
       ,cpu
     (declare (ignorable regs pc isp st state halt-code irq pi-enable isplim stack-crossed
                         lbase llim hbase hlim hprot apr-mode fault-addr fault-kind
                         icount memory))
     ,@body))

;;; Status word fields.
(define-constant +st-c+    (byte 1 0))
(define-constant +st-v+    (byte 1 1))
(define-constant +st-nd+   (byte 1 2))
(define-constant +st-t+    (byte 1 3))
(define-constant +st-skip+ (byte 1 4))
(define-constant +st-tp+   (byte 1 5)) ; "Trace pending"
(define-constant +st-u+    (byte 1 9))
(define-constant +st-pri+  (byte 3 10))

;;; Per-instruction context: live while one instruction runs, unwound by
;;; any trap, so these are specials bound around the instruction, not slots.
(defvar *xct-depth* 0
  "How many XCTs deep the current instruction is; a chain deeper than four traps.")
(defvar *pxct-reads* nil
  "PXCT bit 0: the executed instruction's operand reads go through the user segments.")
(defvar *pxct-writes* nil
  "PXCT bit 1: likewise its operand writes.")
(defvar *executed-address* nil
  "Under XCT, the address of the instruction being executed. An illegal or
privileged trap raised there records it in APR, since the saved PC is that
of the XCT; a memory fault records its own address as always.")

(defgeneric device-reset (device)
  (:documentation "Back to the power-on state: interrupt enable clear, READY as the device has it."))

(defmethod cpu-reset ((cpu j18-cpu))
  "Reset per the conventions: PC 0, ISP 0, ST all zero but PRI = 7 (exec mode,
T clear, flags clear), running, no requests, no levels enabled, no segments
and both halves in segment mode,
no fault, counter zero. Registers and RAM undefined, rendered as zero. The
ROM banks, 0-7777 and 20000-27777, keep what the loader put there: a reset
is not a reprogramming. Without ROM they are RAM and are zeroed with it."
  (with-cpu (cpu)
    (fill regs 0)
    (if (rom cpu)
        (let ((size (length memory)))               ; the banks ROM-P names
          (fill memory 0 :start (min #o10000 size) :end (min #o20000 size))
          (fill memory 0 :start (min #o30000 size)))
        (fill memory 0))
    (setf pc 0  isp 0  st (dpb 7 +st-pri+ 0)
          state :running  halt-code 0
          irq 0  pi-enable 0  isplim 0  stack-crossed nil
          lbase 0  llim 0  hbase 0  hlim 0  hprot nil  apr-mode 0
          fault-addr 0  fault-kind nil
          icount 0)
    (loop for device across (devices cpu) when device do (device-reset device)))
  cpu)
