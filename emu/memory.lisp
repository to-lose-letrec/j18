;;;; emu/memory.lisp -- traps, address translation and the memory ports.
;;;; Source of truth: doc/design.md "Protection and privilege" (segments,
;;;; page maps, what traps, faults not restartable) and "Interrupts and traps" (vectors).

(in-package #:j18/emu)

(deftype trap-kind () '(member :illegal :privileged :bounds :trace :stack))

(define-condition machine-trap (error)
  ((kind    :initarg :kind    :reader trap-kind)
   (address :initarg :address :reader trap-address :initform nil))
  (:documentation "Raised from inside an instruction. The cycle loop catches it
and enters the vector: 60 illegal, 62 privileged, 64 bounds, 66 trace, 70 stack.")
  (:report (lambda (c s)
             (format s "~(~A~) trap~@[ at ~O~]" (trap-kind c) (trap-address c)))))

(defun trap (cpu kind &optional address fault-kind)
  "Abandon the current instruction with a KIND trap. A memory fault also
records the virtual ADDRESS and the FAULT-KIND (:fetch, :read, :write,
:protected, :nonexistent or :bad-map) in APR for the handler. The cycle
loop undoes the instruction, so the handler can run it again."
  (cond (fault-kind
         (setf (fault-addr cpu) address
               (fault-kind cpu) fault-kind))
        (*executed-address*
         (setf (fault-addr cpu) *executed-address*
               (fault-kind cpu) nil)))
  (error 'machine-trap :kind kind :address address))

(declaim (inline reg (setf reg)))
(defun reg (cpu n)
  "Rn, 0-6. Idx 7 is the PC and is never looked up here."
  (aref (regs cpu) n))
(defun (setf reg) (value cpu n)
  (setf (aref (regs cpu) n) (& value +word-mask+)))

(defun user-context-p (cpu access)
  "Is an ACCESS (:fetch, :read or :write) checked and relocated: user mode,
or exec mode under a PXCT whose context bits name that direction. A fetch
is never PXCT'd; the instruction itself is the kernel's."
  (or (= 1 (ldb +st-u+ (st cpu)))
      (and (eq access :read)  *pxct-reads*)
      (and (eq access :write) *pxct-writes*)))

;;; The I/O page, 10000-17777, is routed after translation, so a user
;;; program reaches a device only through a segment or a page the kernel mapped.
(defconstant +io-base+  #o10000)
(defconstant +io-limit+ #o20000)

(defun io-page-p (physical)
  (<= +io-base+ physical (1- +io-limit+)))

;;; A page-map entry, one word: V at bit 17, W at 16, S at 15 for the
;;; system, 14 and 13 zero, the physical page number in 12-0.
(define-constant +entry-valid+    (byte 1 17))
(define-constant +entry-writable+ (byte 1 16))
(define-constant +entry-reserved+ (byte 2 13))
(define-constant +entry-page+     (byte 13 0))

(defun checked-entry (cpu address access base limit)
  "The map entry for ADDRESS in a paged half, after every check: BASE is
the address of the half's map and LIMIT its length in pages. The page
number is bits 16-9 of ADDRESS, so each half's map is indexed from zero.

The program's errors: a page at or past the length, or one whose entry is
not valid, faults as a reference past a segment's limit does, with ACCESS
as the kind, and a write to a page without W is :protected. The system's
errors are :bad-map: the entry's word is not in natural memory, or is in
the I/O page; or a valid entry has bit 14 or 13 set, or names a page the
machine does not have. An entry that is not valid is looked at no further,
so its other bits are the system's to use."
  (let ((page (ldb (byte 8 9) address))
        (at   (+ base (ldb (byte 8 9) address))))
    (cond ((>= page limit)
           (trap cpu :bounds address access))
          ((or (> at (memtop cpu)) (io-page-p at))
           (trap cpu :bounds address :bad-map))
          (t
           (let ((entry (aref (memory cpu) at)))
             (cond ((zerop (ldb +entry-valid+ entry))
                    (trap cpu :bounds address access))
                   ((or (plusp (ldb +entry-reserved+ entry))
                        (>= (ldb +entry-page+ entry) (npages cpu)))
                    (trap cpu :bounds address :bad-map))
                   ((and (eq access :write) (zerop (ldb +entry-writable+ entry)))
                    (trap cpu :bounds address :protected))
                   (t entry)))))))

(defun translate-paged (cpu address access base limit)
  "A paged half: the entry's page number replaces the top three octal
digits of ADDRESS and the low three stand. The result may be above natural
memory."
  (+ (* (ldb +entry-page+ (checked-entry cpu address access base limit)) +page-words+)
     (ldb (byte 9 0) address)))

(defun map-operand (cpu address access)
  "What MOVEA under PXCT yields, the KL10's MAP. For a segment it is the
physical address. For a paged half it is the map entry, flags and page
number, since a physical address there may not fit a word; the offset is
the low nine bits of ADDRESS, which the kernel has. Either way the checks
of an ACCESS are made and may trap."
  (let ((high (logbitp 17 address)))
    (if (and (user-context-p cpu access)
             (logbitp (if high 1 0) (apr-mode cpu)))
        (checked-entry cpu address access
                       (if high (hbase cpu) (lbase cpu))
                       (if high (hlim cpu) (llim cpu)))
        (translate cpu address access))))

(defun translate (cpu address access)
  "Virtual word ADDRESS to physical. Exec mode is the identity. In the user
context bit 17 picks the half, and the half's bit in MODE says whether its
base and limit are a segment or a page map. For a segment the offset below
bit 17 is checked against the limit and added to the base; a protected high
segment refuses writes and the add may not carry out of 18 bits, so a bad
base cannot reach the kernel. A limit of zero is no segment at all."
  (if (not (user-context-p cpu access))
      address
      (let* ((high   (logbitp 17 address))
             (offset (& address #o377777))
             (base   (if high (hbase cpu) (lbase cpu)))
             (limit  (if high (hlim cpu) (llim cpu)))
             (physical (+ base offset)))
        (cond ((logbitp (if high 1 0) (apr-mode cpu))
               (translate-paged cpu address access base limit))
              ((>= offset limit)
               (trap cpu :bounds address access))
              ((and high (hprot cpu) (eq access :write))
               (trap cpu :bounds address :protected))
              ((> physical +word-mask+)
               (trap cpu :bounds address access))
              (t physical)))))

(defun existing (cpu address physical)
  "PHYSICAL, if the machine has that word. A reference past the top of
memory traps as a bounds fault of kind :nonexistent, in exec mode too, as a
PDP-11 bus timeout did; the ROM finds the top of memory in APR word 6
rather than by probing, but a probe would work. The test is against all of
physical memory, not MEMTOP: a physical address above natural memory can
only have come through a page map."
  (if (>= physical (length (memory cpu)))
      (trap cpu :bounds address :nonexistent)
      physical))

;;; The ROM, two banks either side of the I/O page. A store into it is
;;; ignored, as a ROM with its write enable held off ignores one: no trap,
;;; the word unchanged, so a program finds out by reading it back. Only the
;;; loader writes it, standing in for whatever programs the ROM.
(defun rom-p (cpu physical)
  (and (rom cpu)
       (or (<= 0 physical #o7777)
           (<= #o20000 physical #o27777))))

(defun read-word (cpu address &optional (access :read))
  (let ((physical (translate cpu address access)))
    (if (io-page-p physical)
        (io-read cpu physical)
        (aref (memory cpu) (existing cpu address physical)))))

(defun write-word (cpu address value)
  (let ((physical (translate cpu address :write)))
    (cond ((io-page-p physical)
           (io-write cpu physical (& value +word-mask+)))
          ((rom-p cpu physical))
          (t (setf (aref (memory cpu) (existing cpu address physical)) (& value +word-mask+))))))

(defun fetch (cpu)
  "The word at PC, with PC stepped past it. Instruction fetch is never
PXCT'd: the instruction is the kernel's own."
  (prog1 (read-word cpu (pc cpu) :fetch)
    (setf (pc cpu) (word+ (pc cpu) 1))))

(defun fetch-extension (cpu)
  "The extension word after the instruction. PC steps past it first, so a
PC-relative operand measured from (pc cpu) afterwards is measured from the
next instruction, as the conventions require."
  (fetch cpu))

(defun load-image (cpu octets &key (address 0))
  "Unpack a dense image into physical memory from ADDRESS; returns the
number of words placed, padding included."
  (let ((words (unpack-octets octets)))
    (when (> (+ address (length words)) (length (memory cpu)))
      (error "image of ~D words at ~O does not fit in ~D words of memory"
             (length words) address (length (memory cpu))))
    (replace (memory cpu) words :start1 address)
    (length words)))
