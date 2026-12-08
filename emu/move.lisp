;;;; emu/move.lisp -- move: opcodes 10-15. Even toward registers, odd toward
;;;; memory. PUSH and POP, 16 and 17, are in control.lisp with the frame
;;;; they share with interrupt entry.
;;;; Source of truth: doc/instruction-set.md "Move".
;;;;
;;;; A store to an immediate traps in the operand's writer, so no executor
;;;; here checks for it. Reserved aux codes and reg 6 on the pair
;;;; instructions never arrive: the table names them and check-word traps.

(in-package #:j18/emu)

(defun swab (word)
  "WORD with its two 9-bit bytes exchanged."
  (dpb (ldb +low-byte+ word) +high-byte+ (ldb +high-byte+ word)))

;;; 10 MOVE R, op by variant. None writes a flag.
(define-executor #o10 (cpu word entry)
  (let ((n (ldb +reg-field+ word))
        (aux (ldb +aux-field+ word)))
    (if (= aux 5)
        ;; MOVEA wants an address, exactly as a jump does: mode 0 and
        ;; immediate trap for having none. Under PXCT it is the KL10's
        ;; MAP: the physical address for a segment and the map entry for a
        ;; paged half, checked as a write if the write bit is on and as a
        ;; read otherwise.
        (let ((address (target cpu word)))
          (setf (reg cpu n) (cond (*pxct-writes* (map-operand cpu address :write))
                                  (*pxct-reads*  (map-operand cpu address :read))
                                  (t address))))
        (let* ((operand (evaluate-operand cpu word :word))
               (op (operand-value operand)))
          (setf (reg cpu n)
                (ecase aux
                  (0 op)                                  ; MOVE
                  (1 (word+ (- op)))                      ; MOVN: 400000 wraps silently
                  (2 (word+ (abs (signed op))))           ; MOVM
                  (3 (swab op))                           ; SWAB: the two 9-bit bytes
                  ;; EXCH stores the old R first, so an immediate traps
                  ;; before R has changed.
                  (4 (prog1 op (setf (operand-value operand) (reg cpu n))))))))
    :next))

;;; 11 MOVEM R, addr by variant. Mode 0 is a reversed register copy. The
;;; table says reg is optional because MOVNS follows the AOS/SOS rule and
;;; SETZM/SETOM ignore reg; plain MOVEM still refuses reg 7, before the
;;; operand is touched.
(define-executor #o11 (cpu word entry)
  (let ((n (ldb +reg-field+ word))
        (aux (ldb +aux-field+ word)))
    (when (and (= aux 0) (= n 7)) (trap cpu :illegal))
    (let ((operand (evaluate-operand cpu word :word)))
      (ecase aux
        (0 (setf (operand-value operand) (reg cpu n)))              ; MOVEM
        (1 (setf (operand-value operand) 0))                        ; SETZM, reg ignored
        (2 (setf (operand-value operand) +word-mask+))              ; SETOM, reg ignored
        (3 (let ((v (word+ (- (operand-value operand)))))           ; MOVNS
             (setf (operand-value operand) v)
             (when (< n 7) (setf (reg cpu n) v))))))
    :next))

;;; 12 LDB R, op: aux bit 0 width, bit 1 sign, bit 2 N. The skip tests the
;;; byte as loaded, after the width mask, so LDB8N of 400 does not skip.
(define-executor #o12 (cpu word entry)
  (let* ((aux (ldb +aux-field+ word))
         (byte (operand-value (evaluate-operand cpu word :byte)))
         (bits (if (logbitp 0 aux) 8 9))
         (field (ldb (byte bits 0) byte)))
    (setf (reg cpu (ldb +reg-field+ word))
          (if (logbitp 1 aux) (word+ (signed field bits)) field))
    (if (and (logbitp 2 aux) (/= field 0)) :skip :next)))

;;; 13 STB R, addr: R's low 9 bits, or its low 8 with bit 8 clear for STB8.
;;; Mode 0 keeps the register's high byte: the byte writer does that.
(define-executor #o13 (cpu word entry)
  (let ((operand (evaluate-operand cpu word :byte))
        (bits (if (= 1 (ldb +aux-field+ word)) 8 9)))
    (setf (operand-value operand) (ldb (byte bits 0) (reg cpu (ldb +reg-field+ word))))
    :next))

;;; EXT and DEP share the descriptor: p in bits 11-6, s in bits 5-0.
(defun descriptor (cpu word)
  "The field (p, s) the operand names, as a byte specifier. Bits 17-12 set
or p + s over 18 trap, after the operand is formed, so a stepped register
stays stepped, as under a bounds trap."
  (let* ((d (operand-value (evaluate-operand cpu word :word)))
         (p (ldb (byte 6 6) d))
         (s (ldb (byte 6 0) d)))
    (when (or (/= 0 (ldb (byte 6 12) d)) (> (+ p s) 18)) (trap cpu :illegal))
    (byte s p)))

;;; 14 EXT R, desc: R+1 <- R's field. aux bit 0 S, bit 1 N. s = 0 yields 0.
(define-executor #o14 (cpu word entry)
  (let* ((n (ldb +reg-field+ word))
         (aux (ldb +aux-field+ word))
         (spec (descriptor cpu word))
         (field (ldb spec (reg cpu n))))
    (setf (reg cpu (1+ n))
          (if (and (logbitp 0 aux) (plusp (byte-size spec)))
              (word+ (signed field (byte-size spec)))
              field))
    (if (and (logbitp 1 aux) (/= field 0)) :skip :next)))

;;; 15 DEP R, desc: R's field <- the low s bits of R+1. R+1 unchanged.
(define-executor #o15 (cpu word entry)
  (let ((n (ldb +reg-field+ word))
        (spec (descriptor cpu word)))
    (setf (reg cpu n) (dpb (reg cpu (1+ n)) spec (reg cpu n)))
    :next))
