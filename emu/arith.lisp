;;;; emu/arith.lisp -- arithmetic: opcodes 20-27, and their memory twins
;;;; 50-52, which share the arithmetic and differ only in the destination.
;;;; Source of truth: doc/instruction-set.md "Arithmetic" and the flag
;;;; rules under "Conventions".

(in-package #:j18/emu)

;;; The 36-bit pair (Rn, Rn+1), high word in Rn.
(defun pair (cpu n)
  (dpb (reg cpu n) +pair-high+ (reg cpu (1+ n))))

(defun (setf pair) (value cpu n)
  (setf (reg cpu n)      (ldb +pair-high+ value)
        (reg cpu (1+ n)) (ldb +pair-low+ value))
  value)

;;; The flag writers share this: ADD, SUB, ADC, SBC on 18 bits, DADD and
;;; DSUB on 36, the memory twins ADDM and SUBM on 18.
(defun write-arithmetic-flags (cpu raw exact width)
  "C from the unsigned view RAW, carry or borrow out of the top bit; V set,
never cleared, when the signed view EXACT does not fit WIDTH bits."
  (flet ((fits-unsigned-p (n width)
           (and (>= n 0) (< n (ash 1 width))))
         (fits-signed-p (n width)
           (let ((half (ash 1 (1- width))))
             (and (>= n (- half)) (< n half)))))
    (setf (ldb +st-c+ (st cpu)) (if (fits-unsigned-p raw width) 0 1))
    (unless (fits-signed-p exact width)
      (setf (ldb +st-v+ (st cpu)) 1))))

;;; 20 ADD, 21 SUB, 22 ADC, 23 SBC: one body, the opcode's low two bits
;;; choosing subtract (bit 0) and the use of C (bit 1). These four and
;;; their memory twins are the only writers of C and V. C is the carry out
;;; of bit 17 for an add and the borrow for a subtract; each of them sets
;;; or clears it. V sets on signed overflow and stays set. R is read after
;;; the operand is formed, so ADD R1, (R1)+ adds to the stepped R1, as the
;;; PDP-11 does. The skip tests the 18-bit result as a signed number.
(defun add-words (cpu a b subtract carry)
  "A plus or minus B and CARRY, flags written as ADD and SUB write them;
the 18-bit result."
  (let* ((sign (if subtract -1 1))
         (raw (+ a (* sign (+ b carry))))                      ; unsigned view: C
         (exact (+ (signed a) (* sign (+ (signed b) carry)))))  ; signed view: V
    (write-arithmetic-flags cpu raw exact 18)
    (& raw +word-mask+)))

(defun add-or-subtract (cpu word)
  (let* ((n (ldb +reg-field+ word))
         (opcode (ldb +opcode-field+ word))
         (op (operand-value (evaluate-operand cpu word :word)))
         (carry (if (logbitp 1 opcode) (ldb +st-c+ (st cpu)) 0))
         (result (add-words cpu (reg cpu n) op (logbitp 0 opcode) carry)))
    (setf (reg cpu n) result)
    (if (condition-holds-p (ldb +aux-field+ word) (signed result)) :skip :next)))

(define-executor #o20 (cpu word entry) (add-or-subtract cpu word))
(define-executor #o21 (cpu word entry) (add-or-subtract cpu word))
(define-executor #o22 (cpu word entry) (add-or-subtract cpu word))
(define-executor #o23 (cpu word entry) (add-or-subtract cpu word))

;;; 24 MUL R, op. The table says reg is a register, not a pair, because
;;; IMUL writes only R; MUL and MULU refuse reg 6 here, before the operand.
;;; No flags: a 36-bit product cannot overflow, and IMUL wraps by design.
(define-executor #o24 (cpu word entry)
  (let ((n (ldb +reg-field+ word))
        (aux (ldb +aux-field+ word)))
    (when (and (/= aux 1) (= n 6)) (trap cpu :illegal))
    (let ((op (operand-value (evaluate-operand cpu word :word))))
      (ecase aux
        (0 (setf (pair cpu n) (* (signed (reg cpu n)) (signed op))))   ; MUL
        (1 (setf (reg cpu n) (& (* (reg cpu n) op) +word-mask+)))      ; IMUL: low 18 bits, the same either signedness
        (2 (setf (pair cpu n) (* (reg cpu n) op)))))                   ; MULU
    :next))

;;; 25 DIV R, op. aux bit 0 is the single-word dividend, bit 1 unsigned.
;;; TRUNCATE gives the quotient toward zero and the remainder with the
;;; dividend's sign, C's / and %. A zero divisor or a quotient that does
;;; not fit sets ND and leaves the pair alone.
(define-executor #o25 (cpu word entry)
  (let* ((n (ldb +reg-field+ word))
         (aux (ldb +aux-field+ word))
         (op (operand-value (evaluate-operand cpu word :word)))
         (unsigned (logbitp 1 aux))
         (dividend (cond ((and (logbitp 0 aux) unsigned) (reg cpu n))              ; IDIVU
                         ((logbitp 0 aux)                (signed (reg cpu n)))     ; IDIV
                         (unsigned                       (pair cpu n))             ; DIVU
                         (t                              (signed (pair cpu n) 36)))) ; DIV
         (divisor (if unsigned op (signed op))))
    (flet ((fits (q) (if unsigned (<= 0 q +word-mask+) (<= #o-400000 q #o377777))))
      (if (zerop divisor)
          (setf (ldb +st-nd+ (st cpu)) 1)
          (multiple-value-bind (q r) (truncate dividend divisor)
            (if (fits q)
                (setf (reg cpu n)      (& q +word-mask+)
                      (reg cpu (1+ n)) (& r +word-mask+))
                (setf (ldb +st-nd+ (st cpu)) 1)))))
    :next))

;;; The Boolean table, shared by 26 and 52: f(A, B) with the complement
;;; always on B, the side that is not the destination. For 26 B is the
;;; operand (the CM forms); for 52 B is the register (the CA forms).
(defun boolean-combine (aux a b)
  (& (ecase aux
       (0 (logand a b))      ; AND    ANDM
       (1 (logior a b))      ; IOR    IORM
       (2 (logxor a b))      ; XOR    XORM
       (3 (logeqv a b))      ; EQV    EQVM
       (4 (logandc2 a b))    ; ANDCM  ANDCAM: C's &= ~m
       (5 (logorc2 a b))     ; ORCM   ORCAM
       (6 (lognot b)))       ; SETCM  SETCAM
     +word-mask+))

;;; 26 Boolean R, op: R <- f(R, op).
(define-executor #o26 (cpu word entry)
  (let* ((n (ldb +reg-field+ word))
         (op (operand-value (evaluate-operand cpu word :word))))
    (setf (reg cpu n) (boolean-combine (ldb +aux-field+ word) (reg cpu n) op))
    :next))

;;; 27 Shifts R, op: the count is the operand as a signed number, left
;;; when positive. Rotates take the count modulo the width. No flags.
(defun shift (value count width kind)
  (ecase kind
    ;; LSH: a count at or beyond the width leaves zeros, with no special case.
    (:logical    (ldb (byte width 0) (ash value count)))
    ;; ASH keeps the sign bit where it is, as on the PDP-10: the magnitude
    ;; below it shifts, a left shift loses bits silently (the PDP-10 sets
    ;; Overflow; the J18 writes no flag), a right shift fills with the sign.
    ;; A right count at or beyond the width leaves all sign bits; a left
    ;; one leaves the sign over zeros.
    (:arithmetic (if (minusp count)
                     (ldb (byte width 0) (ash (signed value width) count))
                     (dpb (ash value count) (byte (1- width) 0) value)))
    (:rotate     (let ((c (mod count width)))
                   (ldb (byte width 0) (logior (ash value c) (ash value (- c width))))))))

(define-executor #o27 (cpu word entry)
  (let ((n (ldb +reg-field+ word))
        (aux (ldb +aux-field+ word)))
    (when (and (>= aux 3) (= n 6)) (trap cpu :illegal))   ; the C forms need Rn+1
    (let ((count (signed (operand-value (evaluate-operand cpu word :word))))
          (kind (aref #(:logical :arithmetic :rotate) (mod aux 3))))
      (if (< aux 3)
          (setf (reg cpu n) (shift (reg cpu n) count 18 kind))
          (setf (pair cpu n) (shift (pair cpu n) count 36 kind))))
    :next))

;;; 50 ADDM, 51 SUBM: memory <- memory +/- R, R unchanged, flags as ADD
;;; and SUB write them, skip on the new memory value. SUBM is memory
;;; minus R, the sane meaning, not the PDP-10's. An immediate traps in
;;; the operand's writer.
(defun add-or-subtract-to-memory (cpu word)
  (let* ((n (ldb +reg-field+ word))
         (operand (evaluate-operand cpu word :word))
         (result (add-words cpu (operand-value operand) (reg cpu n)
                            (logbitp 0 (ldb +opcode-field+ word)) 0)))
    (setf (operand-value operand) result)
    (if (condition-holds-p (ldb +aux-field+ word) (signed result)) :skip :next)))

(define-executor #o50 (cpu word entry) (add-or-subtract-to-memory cpu word))
(define-executor #o51 (cpu word entry) (add-or-subtract-to-memory cpu word))

;;; 52 Boolean to memory: memory <- f(memory, R). No flags, no skip.
(define-executor #o52 (cpu word entry)
  (let* ((n (ldb +reg-field+ word))
         (operand (evaluate-operand cpu word :word)))
    (setf (operand-value operand)
          (boolean-combine (ldb +aux-field+ word) (operand-value operand) (reg cpu n)))
    :next))
