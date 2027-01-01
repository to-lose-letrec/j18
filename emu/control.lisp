;;;; emu/control.lisp -- control (00-07), the stack (16, 17) and the system
;;;; class (70-72).
;;;; Source of truth: doc/instruction-set.md "Control", "Move" (PUSH, POP),
;;;; "System".

(in-package #:j18/emu)

(defun target (cpu word)
  "The address a jump, call or XCT goes to. Mode 0 and immediate trap."
  (operand-address (evaluate-operand cpu word :word :target t)))

;;; 00 is illegal by having no executor.

;;; 01 HALT n
(define-executor #o01 (cpu word entry)
  (require-exec cpu)
  (setf (state cpu) :halted
        (halt-code cpu) (ldb +imm12-field+ word))
  :next)

;;; 02 TRAP n: the entry through slot 40, PRI unchanged. Not an error, so
;;; not a condition: it enters directly, pushing the PC after its own word,
;;; so the handler's "saved PC minus one" always finds the TRAP word, under
;;; XCT included.
;;;
;;; If T is set at this time, there is a trace pending, and it should be
;;; marked as such. A trap does not write it into ST itself - T is set
;;; ahead of this.
(define-executor #o02 (cpu word entry)
  (when (= 1 (ldb +st-t+ (st cpu)))
    (setf (ldb +st-tp+ (st cpu)) 1))
  (enter cpu +trap-slot+)
  :entered)

;;; 03 JRST disp: PC <- next + disp, signed 12 bits.
(define-executor #o03 (cpu word entry)
  (setf (pc cpu) (word+ (pc cpu) (signed (ldb +imm12-field+ word) 12)))
  :jump)

;;; 04 JFCL mask, addr: clear the masked flags; jump if any was set.
(define-executor #o04 (cpu word entry)
  (let* ((address (target cpu word))
         (mask (ldb +reg-field+ word))
         (flags (& (st cpu) mask)))
    (setf (st cpu) (logandc2 (st cpu) mask))
    (cond ((zerop flags) :next)
          (t (setf (pc cpu) address) :jump))))

;;; 05 JSP R, addr: R <- the next instruction; PC <- addr.
(define-executor #o05 (cpu word entry)
  (let ((address (target cpu word)))
    (setf (reg cpu (ldb +reg-field+ word)) (pc cpu))
    (setf (pc cpu) address)
    :jump))

;;; 06 PUSHJ R, addr: the target is evaluated before the push.
(define-executor #o06 (cpu word entry)
  (let ((address (target cpu word))
        (n (ldb +reg-field+ word)))
    (setf (sreg cpu n) (word+ (sreg cpu n) -1))
    (write-word cpu (sreg cpu n) (pc cpu))
    (setf (pc cpu) address)
    :jump))

;;; 07 JUMP R, addr: jump if R meets the condition. NOP is JUMP never (R0),
;;; which forms a target and touches nothing.
(define-executor #o07 (cpu word entry)
  (let ((address (target cpu word)))
    (cond ((condition-holds-p (ldb +aux-field+ word) (signed (reg cpu (ldb +reg-field+ word))))
           (setf (pc cpu) address)
           :jump)
          (t :next))))

;;; 16 POP R, {mask}; 17 PUSH R, {mask}. Bit n is Rn, 7 PC, 8 ST. PUSH
;;; stores in descending order, POP loads ascending, so the frame reads as
;;; the register file in order from the pointer. The pointer's own bit
;;; traps before anything moves.

(defun check-mask (cpu n mask)
  (when (and (< n 7) (logbitp n mask)) (trap cpu :illegal)))

(define-executor #o17 (cpu word entry)
  (let ((n (ldb +reg-field+ word))
        (mask (ldb +mask-field+ word)))
    (check-mask cpu n mask)
    (loop for bit from 8 downto 0
          when (logbitp bit mask)
            do (setf (sreg cpu n) (word+ (sreg cpu n) -1))
               (write-word cpu (sreg cpu n)
                           (case bit (8 (st cpu)) (7 (pc cpu)) (t (reg cpu bit)))))
    :next))

(define-executor #o16 (cpu word entry)
  (let ((n (ldb +reg-field+ word))
        (mask (ldb +mask-field+ word))
        (new-pc nil)
        (new-st nil))
    (check-mask cpu n mask)
    (loop for bit from 0 to 8
          when (logbitp bit mask)
            do (let ((value (read-word cpu (sreg cpu n))))
                 (setf (sreg cpu n) (word+ (sreg cpu n) 1))
                 (case bit
                   (8 (setf new-st value))
                   (7 (setf new-pc value))
                   (t (setf (reg cpu bit) value)))))
    ;; Loads of PC and ST take effect after the instruction. In user mode a
    ;; load of ST writes only the right byte.
    (when new-st
      (setf (st cpu) (if (user-mode-p cpu)
                         (dpb new-st (byte 9 0) (st cpu))
                         new-st)))
    (when new-pc (setf (pc cpu) new-pc))
    (if new-pc :jump :next)))

;;; 70 XCT addr, with PXCT by aux. The executed instruction runs with PC at
;;; its own address, so its PC-relative operands measure from its own next
;;; word; then PC returns past the XCT for :next and :skip, so a skip skips
;;; the word after the XCT. :jump leaves the PC the jump set; :restart goes
;;; back to the outermost start, the whole chain being one instruction.
(define-executor #o70 (cpu word entry)
  (let ((aux (ldb +aux-field+ word)))
    (unless (zerop aux) (require-exec cpu))
    (when (>= *xct-depth* 4) (trap cpu :illegal))
    (let ((address (target cpu word))
          (after (pc cpu)))
      (let ((*xct-depth* (1+ *xct-depth*))
            (*pxct-reads*  (or *pxct-reads*  (logbitp 0 aux)))
            (*pxct-writes* (or *pxct-writes* (logbitp 1 aux)))
            (*executed-address* address))
        (setf (pc cpu) address)
        (let ((outcome (execute cpu (fetch cpu))))
          (when (member outcome '(:next :skip))
            (setf (pc cpu) after))
          outcome)))))

;;; 71 WAIT: stop fetching until an interrupt above PRI; RTI continues after.
(define-executor #o71 (cpu word entry)
  (require-exec cpu)
  (setf (state cpu) :waiting)
  :next)

;;; 72 SPL n: PRI <- aux.
(define-executor #o72 (cpu word entry)
  (require-exec cpu)
  (setf (st cpu) (dpb (ldb +aux-field+ word) +st-pri+ (st cpu)))
  :next)
