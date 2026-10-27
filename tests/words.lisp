;;;; tests/words.lisp -- instruction words by hand, for every suite:
;;;; the six octal digits of the word as arguments, no assembler involved.

(in-package #:j18/tests)

(defun w (opcode &optional (reg 0) (mode 0) (idx 0) (aux 0))
  (logior (ash opcode 12) (ash reg 9) (ash mode 6) (ash idx 3) aux))
(defun imm12 (opcode n) (logior (ash opcode 12) (& n #o7777)))
(defun maskw (opcode reg mask) (logior (ash opcode 12) (ash reg 9) mask))

(defparameter +nop+ (w #o07 0 1 0 0))          ; JUMP never, (R0)
(defparameter +rti+ (maskw #o16 7 #o600))      ; POP ISP, {ST, PC}
(defun halt (n) (imm12 #o01 n))

(defun string-words (string)
  "STRING as 9-bit bytes two to a word, high byte first, NUL-terminated."
  (let* ((codes (append (map 'list #'char-code string) '(0)))
         (padded (if (oddp (length codes)) (append codes '(0)) codes)))
    (loop for (high low) on padded by #'cddr
          collect (logior (ash high 9) low))))

