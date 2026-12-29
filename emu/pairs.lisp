;;;; emu/pairs.lisp -- pairs and blocks: opcodes 40-46.
;;;; Source of truth: doc/instruction-set.md "Pairs and blocks".
;;;; The pair width does the class's bookkeeping: a pair operand steps
;;;; by two, a pair immediate traps, a register pair on R6 traps, and
;;;; both words of a memory pair pass through TRANSLATE.

(in-package #:j18/emu)

(defconstant +pair-mask+ (1- (ash 1 36)))

(defun pair+ (&rest addends)
  "Sum modulo 2^36."
  (logand (apply #'+ addends) +pair-mask+))

;;; 40 DMOVE R, op: the pair <- op, or for DMOVN its negation, wrapping.
(define-executor #o40 (cpu word entry)
  (let ((op (operand-value (evaluate-operand cpu word :pair))))
    (setf (pair cpu (ldb +reg-field+ word))
          (ecase (ldb +aux-field+ word)
            (0 op)                 ; DMOVE
            (1 (pair+ (- op)))))   ; DMOVN
    :next))

;;; 41 DMOVEM R, addr: the mirror.
(define-executor #o41 (cpu word entry)
  (setf (operand-value (evaluate-operand cpu word :pair))
        (pair cpu (ldb +reg-field+ word)))
  :next)

;;; 42 BLT R, addr: words from the address in R to the address in R+1,
;;; ascending, while the destination is at or below addr. The pair is the
;;; live state, written back and held after every word, so a bounds trap
;;; leaves it at the faulting word, where every other instruction's
;;; registers go back to its start, and an interrupt can resume it. After each word,
;;; if a level is pending the executor returns :restart: the loop winds
;;; PC back to the BLT, the interrupt is taken with that PC saved, and
;;; RTI re-executes the BLT where the pair says. One word always moves
;;; before yielding, so a steady interrupt stream cannot starve it, and
;;; the yield is always on a word boundary. BLTB, aux 1, is the same on
;;; byte indices.
(define-executor #o42 (cpu word entry)
  (let* ((n (ldb +reg-field+ word))
         (width (if (= 1 (ldb +aux-field+ word)) :byte :word))
         (end (operand-address (evaluate-operand cpu word width :target t))))
    (loop
      (when (> (reg cpu (1+ n)) end) (return :next))
      (setf (operand-value (memory-operand cpu (reg cpu (1+ n)) width))
            (operand-value (memory-operand cpu (reg cpu n) width)))
      (setf (reg cpu n)      (word+ (reg cpu n) 1)
            (reg cpu (1+ n)) (word+ (reg cpu (1+ n)) 1))
      (hold cpu)
      (when (pending-level cpu) (return :restart)))))

;;; 43 DADD, 44 DSUB: the pair +/- the two-word operand, C and V as ADD
;;; and SUB write them but from the 36-bit result, skip on it as signed.
(defun dadd-or-dsub (cpu word)
  (let* ((n (ldb +reg-field+ word))
         (op (operand-value (evaluate-operand cpu word :pair)))
         (sign (if (= (ldb +opcode-field+ word) #o44) -1 1))   ; 43 adds, 44 subtracts
         (raw (+ (pair cpu n) (* sign op)))
         (exact (+ (signed (pair cpu n) 36) (* sign (signed op 36))))
         (result (logand raw +pair-mask+)))
    (write-arithmetic-flags cpu raw exact 36)
    (setf (pair cpu n) result)
    (if (condition-holds-p (ldb +aux-field+ word) (signed result 36)) :skip :next)))

(define-executor #o43 (cpu word entry) (dadd-or-dsub cpu word))
(define-executor #o44 (cpu word entry) (dadd-or-dsub cpu word))

;;; 45 DMUL: the low 36 bits of the product, the same either signedness.
(define-executor #o45 (cpu word entry)
  (let ((n (ldb +reg-field+ word))
        (op (operand-value (evaluate-operand cpu word :pair))))
    (setf (pair cpu n) (pair+ (* (pair cpu n) op)))
    :next))

;;; 46 DDIV: aux bit 0 chooses the remainder, bit 1 unsigned. ND on a zero
;;; divisor or a quotient that does not fit, which for 36 by 36 bits is
;;; only -2^35 / -1; the pair is then unchanged.
(define-executor #o46 (cpu word entry)
  (let* ((n (ldb +reg-field+ word))
         (aux (ldb +aux-field+ word))
         (op (operand-value (evaluate-operand cpu word :pair)))
         (unsigned (logbitp 1 aux))
         (dividend (if unsigned (pair cpu n) (signed (pair cpu n) 36)))
         (divisor (if unsigned op (signed op 36)))
         (half (ash 1 35)))
    (if (zerop divisor)
        (setf (ldb +st-nd+ (st cpu)) 1)
        (multiple-value-bind (q r) (truncate dividend divisor)
          (if (if unsigned (<= q +pair-mask+) (<= (- half) q (1- half)))
              (setf (pair cpu n) (logand (if (logbitp 0 aux) r q) +pair-mask+))
              (setf (ldb +st-nd+ (st cpu)) 1))))
    :next))
