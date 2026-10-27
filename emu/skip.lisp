;;;; emu/skip.lisp -- test, skip and jump: opcodes 30-37, and test-and-modify
;;;; 60-62, TDN's family with a store.
;;;; Source of truth: doc/instruction-set.md "Test, skip and jump".
;;;; Nothing in this class short-circuits its operand: CAM never and SKIP
;;;; with reg 7 still read the word, which matters on the I/O page.

(in-package #:j18/emu)

;;; 32 SKIP R, op: test op against zero, skip on the condition; R <- op
;;; whether or not the skip is taken, unless reg is 7. Always reads op.
(define-executor #o32 (cpu word entry)
  (let* ((value (operand-value (evaluate-operand cpu word :word)))
         (n (ldb +reg-field+ word)))
    (when (< n 7) (setf (reg cpu n) value))
    (if (condition-holds-p (ldb +aux-field+ word) (signed value)) :skip :next)))

;;; 30 CAM, 31 CAMU: skip if R stands in the relation to op. The relation
;;; is the sign of the exact difference, not of an 18-bit one, so CAMG
;;; with R = 377777 and op = -400000 skips.
(defun compare (cpu word unsigned)
  (let* ((n (ldb +reg-field+ word))
         (op (operand-value (evaluate-operand cpu word :word)))
         (r (reg cpu n))
         (difference (if unsigned (- r op) (- (signed r) (signed op)))))
    (if (condition-holds-p (ldb +aux-field+ word) difference) :skip :next)))

(define-executor #o30 (cpu word entry) (compare cpu word nil))
(define-executor #o31 (cpu word entry) (compare cpu word t))

;;; 33 TDN and 60 TDZ, 61 TDO, 62 TDC: the bits of R selected by op are
;;; tested as they were, then left alone, cleared, set or complemented.
;;; The skip is on the old selected bits, so TRZN clears a flag and skips
;;; if it was set, and TRON claims one and skips if it was already taken.
;;; E and N are the useful conditions; the other six read the selected
;;; bits as a signed word.
(defun test-bits (cpu word modify)
  (let* ((n (ldb +reg-field+ word))
         (op (operand-value (evaluate-operand cpu word :word)))
         (r (reg cpu n))
         (selected (logand r op)))
    (setf (reg cpu n)
          (ecase modify
            (:leave r)
            (:clear (logandc2 r op))
            (:set (logior r op))
            (:complement (logxor r op))))
    (if (condition-holds-p (ldb +aux-field+ word) (signed selected)) :skip :next)))

(define-executor #o33 (cpu word entry) (test-bits cpu word :leave))
(define-executor #o60 (cpu word entry) (test-bits cpu word :clear))
(define-executor #o61 (cpu word entry) (test-bits cpu word :set))
(define-executor #o62 (cpu word entry) (test-bits cpu word :complement))

;;; 34 AOS, 35 SOS: the operand stepped in place, R loaded with the new
;;; value unless reg is 7, skip on it. The opcode's low bit is the
;;; direction. An immediate traps in the operand's writer.
(defun step-memory (cpu word)
  (let* ((n (ldb +reg-field+ word))
         (operand (evaluate-operand cpu word :word))
         (new (word+ (operand-value operand)
                     (if (logbitp 0 (ldb +opcode-field+ word)) -1 1))))
    (setf (operand-value operand) new)
    (when (< n 7) (setf (reg cpu n) new))
    (if (condition-holds-p (ldb +aux-field+ word) (signed new)) :skip :next)))

(define-executor #o34 (cpu word entry) (step-memory cpu word))
(define-executor #o35 (cpu word entry) (step-memory cpu word))

;;; 36 AOJ, 37 SOJ: the target first, then R stepped, then the jump on
;;; the new R. AOJA R1, (R1) therefore goes where R1 pointed before the
;;; step, by the side-effect rule and as the PDP-10 computes E first.
(defun step-and-jump (cpu word)
  (let* ((n (ldb +reg-field+ word))
         (address (target cpu word))
         (new (word+ (reg cpu n) (if (logbitp 0 (ldb +opcode-field+ word)) -1 1))))
    (setf (reg cpu n) new)
    (cond ((condition-holds-p (ldb +aux-field+ word) (signed new))
           (setf (pc cpu) address)
           :jump)
          (t :next))))

(define-executor #o36 (cpu word entry) (step-and-jump cpu word))
(define-executor #o37 (cpu word entry) (step-and-jump cpu word))
