;;;; isa/fields.lisp -- the instruction word and its fields.
;;;; Source of truth: the "Instruction set" tab of the design doc (doc/).

(in-package #:j18/isa)

(defconstant +word-bits+ 18)
(defconstant +word-mask+ #o777777)
(defconstant +memory-words+ (expt 2 18))   ; 256K words, the whole address space: natural memory
(defconstant +page-words+ 512)
(defconstant +physical-words+ (expt 2 22)) ; 4M words, what a 13-bit page number reaches

(deftype word () '(unsigned-byte 18))

;;; opcode(6) | reg(3) | mode(3) | idx(3) | aux(3), bit 0 = LSB.
;;; A word reads as six octal digits: opcode, reg, mode, idx, aux.
(define-constant +opcode-field+ (byte 6 12))
(define-constant +reg-field+    (byte 3 9))
(define-constant +mode-field+   (byte 3 6))
(define-constant +idx-field+    (byte 3 3))
(define-constant +aux-field+    (byte 3 0))

;;; Mask form (PUSH, POP): the low nine bits, bit n = Rn, 7 = PC, 8 = ST.
(define-constant +mask-field+   (byte 9 0))

;;; 12-bit form (JRST, TRAP, HALT): displacement or number.
(define-constant +imm12-field+  (byte 12 0))

;;; The skip/jump condition in aux: index = aux code; bit 2 negates.
(defparameter +conditions+
  #(:never :e :l :le :always :n :ge :g))

;;; Bytes and pairs. Big-endian: byte 0 of a word is its high byte.
(define-constant +low-byte+  (byte 9 0))
(define-constant +high-byte+ (byte 9 9))
(define-constant +pair-high+ (byte 18 18))   ; a 36-bit pair value: high word in Rn or at addr
(define-constant +pair-low+  (byte 18 0))    ; low word in Rn+1 or at addr+1

(defun word+ (&rest addends)
  "Sum modulo 2^18: address arithmetic wraps, as it does on the PDP-11."
  (& (apply #'+ addends) +word-mask+))

(defun signed (value &optional (bits +word-bits+))
  "VALUE, a BITS-wide field, read as two's complement."
  (if (logbitp (1- bits) value) (- value (ash 1 bits)) value))

(defun condition-holds-p (aux n)
  "Does the integer N satisfy the condition AUX names? The caller says what
N is: a word read as signed, or the exact difference of a compare."
  (ecase (aref +conditions+ aux)
    (:never nil)      (:e (= n 0))   (:l (< n 0))   (:le (<= n 0))
    (:always t)       (:n (/= n 0))  (:ge (>= n 0)) (:g (> n 0))))
