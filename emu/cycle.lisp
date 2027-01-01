;;;; emu/cycle.lisp -- the cycle loop: fetch, decode, execute, and the one
;;;; entry path for traps and interrupts.
;;;; Source of truth: doc/design.md "Interrupts and traps" (entry, slots,
;;;; priority, taken between instructions), doc/instruction-set.md
;;;; "Conventions" (what a trap saves, side effects, illegal encodings) and "System" (XCT, WAIT, SPL, HALT).

(in-package #:j18/emu)

;;; Executors: a second 64-vector keyed by opcode. The ISA table stays pure
;;; data; this is where an opcode gets its meaning. An executor runs with PC
;;; past the instruction word and returns an outcome: :next, :skip the
;;; following instruction, :jump (it set PC itself), or :restart (BLT
;;; yielding to an interrupt: PC goes back to the instruction's start).

(defparameter *executors* (make-array 64 :initial-element nil)
  "Indexed by opcode. Nil traps as illegal, which is what an unassigned opcode is.")

(defmacro define-executor (opcode (cpu word entry) &body body)
  `(setf (aref *executors* ,opcode)
         (lambda (,cpu ,word ,entry)
           (declare (ignorable ,entry))
           ,@body)))

;;; Decode checks: everything that can be known from the word and the table,
;;; trapped before any operand side effect. The per-aux exceptions (IMUL on
;;; R6, MOVNS with reg 7, the C shifts on R6) belong to their executors.

(defun check-word (cpu word entry)
  "Trap :illegal for an unassigned opcode, a reg code the entry's reg kind
forbids, or a reserved aux; :privileged for any use of ISP in user mode."
  (unless entry (trap cpu :illegal))
  (let ((reg (ldb +reg-field+ word))
        (aux (ldb +aux-field+ word)))
    ;; The reg field, in the two formats that have one. The entry's REG
    ;; kind says what code 7 (and for pairs, 6) means there.
    (when (member (instruction-format entry) '(:operand :mask))
      (ecase (instruction-reg entry)
        (:register (when (= reg 7) (trap cpu :illegal)))      ; R0-R6 only
        (:pair     (when (>= reg 6) (trap cpu :illegal)))     ; Rn:Rn+1; no R7 to pair R6 with
        (:stack    (when (and (= reg 7) (user-mode-p cpu))   ; 7 is ISP, the kernel's
                     (trap cpu :privileged)))
        (:optional)                                           ; 7 is "no register": SKIP, AOS, SOS
        (:mask)                                               ; JFCL: a flag mask, 7 is all three
        (:ignored)))                                          ; XCT: assembled 0, never read
    ;; The aux field, in the operand format only (the mask and 12-bit forms
    ;; use those bits for data). The entry's AUX kind says which codes are
    ;; assigned; a reserved code traps rather than being ignored, so a
    ;; future variant can never have been silently misused.
    (when (eq (instruction-format entry) :operand)
      (ecase (instruction-aux entry)
        ;; A variant is one of up to eight operations sharing the opcode,
        ;; each with its own mnemonic: MOVE, MOVN, MOVM, SWAB, EXCH and
        ;; MOVEA under 10. The entry's NAMES vector lists them by aux code,
        ;; and a nil there is a code the opcode does not assign.
        (:variant   (unless (aref (instruction-names entry) aux)
                      (trap cpu :illegal)))
        (:none      (unless (zerop aux) (trap cpu :illegal)))       ; no aux meaning: DEP, DMOVEM, DMUL
        (:flags     (unless (zerop aux) (trap cpu :illegal)))       ; JFCL's aux is free and reserved
        (:context   (when (logbitp 2 aux) (trap cpu :illegal)))     ; XCT: bits 0-1 PXCT, bit 2 reserved
        (:condition)                                                ; all eight codes are conditions
        (:level)))))                                                ; SPL: all eight are levels

(defun execute (cpu word)
  "Decode and run WORD, PC already past it. Returns the executor's outcome."
  (let* ((opcode (ldb +opcode-field+ word))
         (entry (instruction opcode))
         (executor (aref *executors* opcode)))
    (check-word cpu word entry)
    (unless executor (trap cpu :illegal))
    (funcall executor cpu word entry)))

;;; Helpers executors share.

(defun user-mode-p (cpu)
  (= 1 (ldb +st-u+ (st cpu))))

(defun require-exec (cpu)
  "The privileged instructions call this first: HALT, WAIT, SPL, PXCT."
  (when (user-mode-p cpu) (trap cpu :privileged)))

(defun sreg (cpu n)
  "The stack register of PUSH, POP and PUSHJ: reg code 7 names ISP."
  (if (= n 7) (isp cpu) (reg cpu n)))

(defun (setf sreg) (value cpu n)
  (if (= n 7)
      (move-isp cpu value)
      (setf (reg cpu n) value)))

(defun move-isp (cpu value)
  "ISP <- VALUE, noting a downward crossing of ISPLIM for the stack trap.
With ISPLIM 0 nothing is ever below it."
  (with-cpu (cpu)
    (let ((old isp))
      (setf isp (& value +word-mask+))
      (when (and (>= old isplim) (< isp isplim))
        (setf stack-crossed t)))
    isp))

;;; Entry. The slot map: TRAP 40, levels 1-7 at 42-56, illegal 60,
;;; privileged 62, bounds 64, trace 66, interrupt stack 70.

(defconstant +trap-slot+ #o40)
(defconstant +stack-halt+ #o7777
  "The halt code of an entry that began with ISP below ISPLIM.")

(defun level-slot (level)
  (+ #o40 (* 2 level)))

(defun trap-slot (kind)
  (ecase kind
    (:illegal #o60) (:privileged #o62) (:bounds #o64) (:trace #o66) (:stack #o70)))

(defun push-isp (cpu value)
  "A push on the interrupt stack, in physical memory: ISP is the kernel's
and the entry must not fault, whatever mode or PXCT context it came from."
  (with-cpu (cpu)
    (move-isp cpu (word+ isp -1))
    (setf (aref memory isp) (& value +word-mask+))))

(defvar *trap-hook* nil
  "When non-nil, called with the CPU and the slot before every trap or
interrupt entry. The emulator never sets it; the debugger binds it.")

(defun enter (cpu slot &key stack)
  "The hardware's PUSH ISP, {ST, PC}, then clear U and T, set PRI to 7, and
fetch the slot: nothing interrupts a handler until it lowers PRI itself or
returns. The ST pushed is the old one; the push happens in the new mode. Never faults: an entry that begins with ISP below
ISPLIM halts instead, unless it is the stack trap's own (STACK), which by
construction begins there; so does an entry whose frame would land past the
top of memory, which is where ISP's reset value of 0 points on a machine
smaller than the address space. An entry whose pushes cross ISPLIM takes
the stack trap at once, on top of the frame that crossed."
  (with-cpu (cpu)
    (when (or (and (< isp isplim) (not stack))
              (> (max (word+ isp -1) (word+ isp -2)) (memtop cpu)))
      (setf state :halted
            halt-code +stack-halt+)
      (return-from enter nil))
    (when *trap-hook* (funcall *trap-hook* cpu slot))
    (let ((old-st st))
      (setf (ldb +st-u+ st)    0
            (ldb +st-t+ st)    0
            (ldb +st-skip+ st) 0
            (ldb +st-tp+ st)   0)
      (setf (ldb +st-pri+ st) 7)
      (push-isp cpu old-st)
      (push-isp cpu pc)
      (setf pc slot))
    (take-stack-trap cpu)
    slot))

(defun take-stack-trap (cpu)
  "The stack trap, if ISP crossed ISPLIM since the last one: slot 70."
  (with-cpu (cpu)
    (when stack-crossed
      (setf stack-crossed nil)
      (enter cpu (trap-slot :stack) :stack t))))

;;; Interrupts, taken between instructions.

(defun pending-level (cpu)
  "The highest level requested, enabled and above PRI, or nil."
  (with-cpu (cpu)
    ;; Highest level first, and only levels strictly above PRI: a request
    ;; at or below PRI is held off. So the loop runs 7, 6, ... down to
    ;; PRI + 1, and at PRI 7 it runs no iterations at all, which is why
    ;; nothing interrupts a freshly reset machine.
    (loop with ready = (& irq pi-enable)
          for level from 7 above (ldb +st-pri+ st)
          when (logbitp level ready) return level)))

(defun takes-level-p (state level)
  "Which pending levels a processor in STATE answers. Running and waiting
answer any level above PRI; halted answers only 7, the console key, which
is how a halted machine resumes into the executive DDT."
  (ecase state
    ((:running :waiting) t)
    (:halted (= level 7))))

(defun take-interrupt (cpu)
  "Enter the pending level if there is one and the state takes it. Returns
the level taken."
  (with-cpu (cpu)
    (let ((level (pending-level cpu)))
      (when (and level (takes-level-p state level))
        (setf state :running)
        (enter cpu (level-slot level))
        level))))

;;; The loop.

(defun hold (cpu)
  "Note R0-R6 as what a fault puts back. The cycle does it before every
instruction; BLT does it after every word it moves."
  (replace (held cpu) (regs cpu)))

(defun cycle (cpu)
  "One instruction: fetch, execute, apply the outcome. On a trap the
instruction is undone as far as the processor's own state goes, so that it
can be run again: R0-R6, ISP and ST go back to what they were when it
began, the PC saved is its start, and then the slot is entered. Words it
stored stay stored. Then the stack trap if a push through ISP crossed
ISPLIM, and an interrupt if one is due. An instruction that began with T
set and made no entry leaves TP set as it ends. A cycle that finds TP set
runs nothing: it clears TP and takes the trace trap in the instruction's
place."
  (with-cpu (cpu)
    (let ((start pc)
          (old-st st)
          (old-isp isp)
          (old-crossed stack-crossed)
          (traced   (= 1 (ldb +st-t+ st)))
          (skipping (= 1 (ldb +st-skip+ st)))
          (trace-pending (= 1 (ldb +st-tp+ st))))
      (hold cpu)
      (handler-case
          (progn
            (when trace-pending
              (setf (ldb +st-tp+ st) 0)
              (enter cpu (trap-slot :trace))
              (return-from cycle cpu))
            (when skipping
              (setf pc                 (word+ pc (instruction-length (read-word cpu pc :fetch)))
                    (ldb +st-skip+ st) 0
                    start              pc
                    old-st             st))
            (let ((word (fetch cpu)))
              (ecase (execute cpu word)
                (:next)
                (:jump)
                (:skip    (setf (ldb +st-skip+ st) 1))
                (:entered (setf traced nil))
                (:restart (setf pc start)))))
        (machine-trap (condition)
          (replace regs (held cpu))
          (setf pc start
                st old-st
                isp old-isp
                stack-crossed old-crossed
                traced nil)
          (enter cpu (trap-slot (trap-kind condition)))))
      (incf icount)
      (take-stack-trap cpu)                   ; A software push through ISP crossed
      (when traced (setf (ldb +st-tp+ st) 1)) ; Trace pending!
      (take-interrupt cpu)
      cpu)))

(defun run (cpu &key (budget most-positive-fixnum))
  "Cycle until the processor halts or waits, or BUDGET instructions have
run. A halted or waiting processor is woken only by an interrupt, so each
call checks for one first; a budget of 0 is that check alone. Devices are
polled once per iteration, running, waiting or halted, so host input
arrives while the processor sleeps. Returns the
state, so the REPL can read the halt code and continue at PC."
  (loop
    (poll-devices cpu)
    (unless (eq (state cpu) :running) (take-interrupt cpu))
    (unless (eq (state cpu) :running) (return (state cpu)))
    (when (minusp (decf budget)) (return :running))
    (cycle cpu)))
