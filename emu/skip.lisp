;;;; emu/skip.lisp -- test, skip and jump: opcodes 30-37.
;;;; Source of truth: doc/instruction-set.md "Test, skip and jump".
;;;; SKIP first, since it is the loop's :skip outcome and a register load
;;;; in one; the rest of the class follows.

(in-package #:j18/emu)

;;; 32 SKIP R, op: test op against zero, skip on the condition; R <- op
;;; whether or not the skip is taken, unless reg is 7. Always reads op.
(define-executor #o32 (cpu word entry)
  (let* ((value (operand-value (evaluate-operand cpu word :word)))
         (n (ldb +reg-field+ word)))
    (when (< n 7) (setf (reg cpu n) value))
    (if (condition-holds-p (ldb +aux-field+ word) value) :skip :next)))
