;;;; driver/debug.lisp -- the machine from the REPL: boot an image, run it
;;;; to a stop, step, break, look. Forms, not a language; the names avoid
;;;; everything in CL so (use-package :j18/debug) is safe in CL-USER. The
;;;; ROM DDT does this on the machine later; this is the Lisp side of it.

(defpackage #:j18/debug
  (:use #:cl)
  (:export #:*m* #:boot #:proceed #:si #:so #:r #:peek #:poke #:dis
           #:bp #:unbp #:bps #:address #:sym
           #:read-octets #:read-symbols #:stop-line #:register-block))

(in-package #:j18/debug)

(defvar *m* nil "The machine the forms act on; BOOT sets it.")
(defvar *symbols* (make-hash-table :test 'equal) "Name -> address, from the .sym file.")
(defvar *by-address* '() "(address . name) sorted ascending, for SYM.")
(defvar *breakpoints* '() "Addresses PROCEED stops before executing.")
(defvar *tap* nil "The host interface behind the machine's network device, when it has one.")
(defvar *display* nil "The machine's display, when it has one.")

;;; Files.

(defun read-octets (path)
  (with-open-file (in path :element-type '(unsigned-byte 8))
    (let ((octets (make-array (file-length in) :element-type '(unsigned-byte 8))))
      (read-sequence octets in)
      octets)))

(defun read-symbols (path)
  "The symbol file j18as -s writes: NAME value per line, octal. Returns
the table, with .ORIGIN and .ENTRY among the entries."
  (let ((table (make-hash-table :test 'equal)))
    (with-open-file (in path)
      (loop for line = (read-line in nil)
            while line
            do (let ((fields (remove "" (uiop:split-string line :separator '(#\Space #\Tab))
                                     :test #'string=)))
                 (when (= 2 (length fields))
                   (setf (gethash (string-upcase (first fields)) table)
                         (parse-integer (second fields) :radix 8))))))
    table))

(defun install-symbols (table)
  (setf *symbols* table
        *by-address* (sort (loop for name being the hash-keys of table using (hash-value address)
                                 unless (char= #\. (char name 0)) collect (cons address name))
                           #'< :key #'car)))

;;; Addresses and names.

(defun address (x)
  "An address: an integer as itself, a symbol or string by its name in the
symbol table, folded as the assembler folds."
  (etypecase x
    (integer x)
    ((or symbol string)
     (or (gethash (string-upcase (string x)) *symbols*)
         (error "No symbol ~A" x)))))

(defun sym (address &optional (reach #o1000))
  "The name for ADDRESS: a symbol at it, or the nearest below within REACH
as NAME+offset, or nil."
  (let ((best (find-if (lambda (pair) (<= (car pair) address)) *by-address* :from-end t)))
    (when (and best (< (- address (car best)) reach))
      (if (= (car best) address)
          (cdr best)
          (format nil "~A+~O" (cdr best) (- address (car best)))))))

(defun place (address)
  "ADDRESS for a message: 000013 or DONE (000013)."
  (let ((name (sym address)))
    (if name
        (format nil "~A (~6,'0O)" name address)
        (format nil "~6,'0O" address))))

(defun label (address)
  "The label column of a listing line: NAME: or blank."
  (let ((pair (assoc address *by-address*)))
    (if pair (format nil "~A:" (cdr pair)) "")))

;;; Looking.

(defun instruction-line (address)
  "One listing line: address, label, disassembly; and the length."
  (multiple-value-bind (text length)
      (j18/isa:disassemble-word (lambda (a) (j18/emu:read-word *m* a)) address #'sym)
    (values (format nil "~6,'0O ~8A~A" address (label address) text) length)))

(defun dis (&optional (start (j18/emu:pc *m*)) (count 8))
  "COUNT instructions from START, default the PC."
  (let ((address (address start)))
    (dotimes (i count)
      (multiple-value-bind (line length) (instruction-line address)
        (write-line line)
        (setf address (j18/isa:word+ address length)))))
  (values))

(defun peek (start &optional (count 1))
  "COUNT words from START, eight to a line; returns the first."
  (let ((address (address start)))
    (loop for i from 0 below count by 8
          do (format t "~6,'0O ~8A~{ ~6,'0O~}~%" (+ address i) (label (+ address i))
                     (loop for a from (+ address i) below (min (+ address count) (+ address i 8))
                           collect (j18/emu:read-word *m* a))))
    (j18/emu:read-word *m* address)))

(defun poke (start &rest values)
  "Write VALUES at consecutive words from START; returns START."
  (let ((address (address start)))
    (loop for value in values
          for a from address
          do (j18/emu:write-word *m* a value))
    address))

(defun flags-text (st)
  (format nil "~:[-~;C~]~:[-~;V~]~:[-~;N~]~:[-~;T~]"
          (logbitp 0 st) (logbitp 1 st) (logbitp 2 st) (logbitp 3 st)))

(defun register-block ()
  "R0-R6 on one line; PC, ISP, ST decoded, state and count on the next."
  (let ((st (j18/emu:st *m*)))
    (format nil "~{R~D ~6,'0O~^  ~}~%PC ~6,'0O  ISP ~6,'0O  ST ~6,'0O  ~:[exec~;user~] PRI ~D ~A  ~(~A~)  ~D instruction~:P"
            (loop for n below 7 collect n collect (j18/emu:reg *m* n))
            (j18/emu:pc *m*) (j18/emu:isp *m*) st
            (logbitp 9 st) (ldb (byte 3 10) st) (flags-text st)
            (j18/emu:state *m*) (j18/emu:icount *m*))))

(defun r (&optional n)
  "With no argument, print the register block. With N, 0-6 or :pc, :isp,
:st, that register's value; setf-able."
  (if n
      (case n
        (:pc (j18/emu:pc *m*)) (:isp (j18/emu:isp *m*)) (:st (j18/emu:st *m*))
        (t (j18/emu:reg *m* n)))
      (progn (write-line (register-block)) (values))))

(defun (setf r) (value n)
  (case n
    (:pc (setf (j18/emu:pc *m*) value))
    (:isp (setf (j18/emu:isp *m*) value))
    (:st (setf (j18/emu:st *m*) value))
    (t (setf (j18/emu:reg *m* n) value))))

;;; Breakpoints.

(defun bp (x)
  "Stop before executing the instruction at X."
  (pushnew (address x) *breakpoints*)
  (format t "breakpoint at ~A~%" (place (address x)))
  (values))

(defun unbp (x)
  (setf *breakpoints* (remove (address x) *breakpoints*))
  (values))

(defun bps ()
  (dolist (address (sort (copy-list *breakpoints*) #'<))
    (write-line (place address)))
  (values))

;;; Running.

(defun stop-line (reason detail)
  (format nil "~A at ~A after ~D instruction~:P"
          (ecase reason
            (:halted (format nil "halted ~O" detail))
            (:waiting "waiting")
            (:breakpoint "breakpoint")
            (:trap (format nil "~A, vector ~O unset" (slot-name detail) detail))
            (:budget "budget spent")
            (:interrupted "interrupted"))
          (place (j18/emu:pc *m*)) (j18/emu:icount *m*)))

(defun slot-name (slot)
  (case slot
    (#o40 "TRAP") (#o60 "illegal instruction trap") (#o62 "privileged instruction trap")
    (#o64 "bounds trap") (#o66 "trace trap") (#o70 "interrupt stack trap")
    (t (format nil "level ~D interrupt" (floor (- slot #o40) 2)))))

(defun one-cycle ()
  "One instruction under the trap hook. Returns the slot of a trap or
interrupt entered whose first word is still zero, meaning nothing
handles it, else nil."
  (let ((entered nil))
    (let ((j18/emu:*trap-hook* (lambda (cpu slot) (declare (ignore cpu)) (setf entered slot))))
      (j18/emu:cycle *m*))
    (and entered (zerop (aref (j18/emu:memory *m*) entered)) entered)))

(defun run-until (stop-p &key (budget most-positive-fixnum))
  "The loop of j18/emu:run with the debugger's stops: a breakpoint,
checked before every instruction but the first so PROCEED steps off one;
an unhandled trap; the budget; Ctrl-C. Returns the reason and a detail."
  (let ((first t))
    (handler-case
        (loop
          (j18/emu:poll-devices *m*)
          (unless (eq (j18/emu:state *m*) :running) (j18/emu:take-interrupt *m*))
          (case (j18/emu:state *m*)
            (:halted (return (values :halted (j18/emu:halt-code *m*))))
            (:waiting (return (values :waiting nil))))
          (when (and (not first) (funcall stop-p)) (return (values :breakpoint nil)))
          (when (minusp (decf budget)) (return (values :budget nil)))
          (setf first nil)
          (let ((slot (one-cycle)))
            (when slot (return (values :trap slot)))))
      #+sbcl (sb-sys:interactive-interrupt () (values :interrupted nil)))))

(defun proceed (&key (budget most-positive-fixnum))
  "Run to a stop, print why, return the reason and its detail."
  (multiple-value-bind (reason detail)
      (run-until (lambda () (member (j18/emu:pc *m*) *breakpoints*)) :budget budget)
    (write-line (stop-line reason detail))
    (values reason detail)))

(defun si (&optional (count 1))
  "Step COUNT instructions, printing the one about to execute after each."
  (dotimes (i count)
    (let ((slot (one-cycle)))
      (cond (slot (write-line (stop-line :trap slot)) (return))
            ((not (eq (j18/emu:state *m*) :running))
             (write-line (stop-line (j18/emu:state *m*) (j18/emu:halt-code *m*))) (return))
            (t (write-line (instruction-line (j18/emu:pc *m*)))))))
  (values))

(defun so ()
  "Step over: a PUSHJ or JSP runs to the word after it; anything else is SI."
  (let* ((pc (j18/emu:pc *m*))
         (word (j18/emu:read-word *m* pc))
         (opcode (ldb j18/isa:+opcode-field+ word)))
    (if (member opcode '(#o05 #o06))
        (let ((after (j18/isa:word+ pc (j18/isa:instruction-length word))))
          (multiple-value-bind (reason detail)
              (run-until (lambda () (= (j18/emu:pc *m*) after)))
            (if (eq reason :breakpoint)
                (write-line (instruction-line after))
                (write-line (stop-line reason detail)))))
        (si))
    (values)))

;;; Booting.

(defun boot (image &key sym origin entry (input *standard-input*) (output *standard-output*)
                         (divisor 0) (memory-words j18/isa:+memory-words+) disk (disk-latency 0)
                         line-input line-output tick net (net-latency 0) display quiet)
  "A fresh machine in *M* with IMAGE loaded at ORIGIN and PC at ENTRY, both
defaulting from the .sym file beside the image when there is one, a
UART on INPUT and OUTPUT with DIVISOR cycles per character, 0 for no
timing, a second UART on the streams LINE-INPUT and LINE-OUTPUT, either
of which may be nil for nothing connected, the console key, pressed by a
^Z in INPUT, a disk controller with
the image file DISK as its medium, or an empty drive, READY returning
DISK-LATENCY instructions after a command, a clock ticking on the host's
time, or every TICK instructions, the network interface when NET names a
TAP interface of the host's to carry its frames, a frame taking
NET-LATENCY instructions to send, the display when DISPLAY is true, t for
p7sim's own port or the number of another, and MEMORY-WORDS of
physical memory, the whole address space unless a smaller machine is
wanted. Returns the machine."
  (let* ((sym-path (or sym (probe-file (make-pathname :type "sym" :defaults image))))
         (table (if sym-path (read-symbols sym-path) (make-hash-table :test 'equal)))
         (origin (or origin (gethash ".ORIGIN" table) 0))
         (entry (or entry (gethash ".ENTRY" table) origin))
         (cpu (j18/emu:cpu-reset (make-instance 'j18/emu:j18-cpu :memory-words memory-words))))
    (install-symbols table)
    (setf *breakpoints* '())
    (let ((key (j18/emu:make-console-key cpu)))       ; ^Z on the console presses it
      (setf (j18/emu:divisor (j18/emu:make-uart cpu :input (j18/emu:key-filter (j18/emu:stream-input input) key)
                                                    :output output))
            divisor))
    (j18/emu:make-uart cpu :block j18/emu:+second-uart-block+
                           :input (if line-input (j18/emu:stream-input line-input) (constantly nil))
                           :output (or line-output (make-broadcast-stream)))
    (j18/emu:make-disk cpu :path disk :latency disk-latency)
    (j18/emu:make-clock cpu :interval tick)
    (when *tap*
      (j18/tap:close-tap *tap*)
      (setf *tap* nil))
    (when net
      (let ((tap (j18/tap:open-tap net)))
        (setf *tap* tap)
        (j18/emu:make-net cpu :input (lambda () (j18/tap:tap-read tap))
                              :output (lambda (frame) (j18/tap:tap-write tap frame))
                              :latency net-latency)))
    (when *display*                       ; the last machine's; its port is wanted
      (j18/display:close-display *display*)
      (setf *display* nil))
    (when display
      (setf *display* (if (integerp display)
                          (j18/display:make-display cpu :port display)
                          (j18/display:make-display cpu))))
    (let ((words (j18/emu:load-image cpu (read-octets image) :address origin)))
      (setf (j18/emu:pc cpu) entry
            *m* cpu)
      (unless quiet
        (format t "~A: ~D words at ~6,'0O, entry ~6,'0O~@[, ~D symbols~]~:[~;, memory to ~6,'0O~]~:[~;, ~O pages~]~%"
                image words origin entry (and sym-path (length *by-address*))
                (< memory-words j18/isa:+memory-words+) (j18/emu:memtop cpu)
                (> memory-words j18/isa:+memory-words+) (j18/emu:npages cpu))))
    cpu))
