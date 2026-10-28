;;;; isa/disassemble.lisp -- one instruction back to its assembler text.
;;;; The inverse of asm/assemble.lisp's parse-operand and emit-instruction;
;;;; the mnemonic itself comes from the table's word-mnemonic. What is
;;;; printed re-assembles to the same words, and the test says so.

(in-package #:j18/isa)

(defparameter +reg-omitted+ '((#o07 . 4) (#o11 . 1) (#o11 . 2))
  "JUMPA, SETZM, SETOM: reg is not written. Shared with the assembler.")

(defun address-text (address symbolizer)
  "SYMBOLIZER's name for ADDRESS when it has one, else octal."
  (or (and symbolizer (funcall symbolizer address))
      (format nil "~O" address)))

(defun register-text (n)
  (if (= n 7) "ISP" (format nil "R~D" n)))

(defun mask-text (mask)
  (format nil "{~{~A~^,~}}"
          (append (loop for r below 7 when (logbitp r mask) collect (register-text r))
                  (and (logbitp 7 mask) '("PC"))
                  (and (logbitp 8 mask) '("ST")))))

(defun operand-text (mode idx extension next immediate-spelling symbolizer)
  "The operand of a mode/idx pair; EXTENSION is the second word or nil,
NEXT the address after the instruction, for the PC-relative forms.
IMMEDIATE-SPELLING says the mnemonic already carries the I, so the
immediate is written bare, as the assembler reads an I-form."
  (flet ((relative () (address-text (word+ next (signed extension)) symbolizer)))
    (if (= idx 7)
        (ecase mode
          (2 (format nil (if immediate-spelling "~O" "#~O") extension))
          (3 (format nil "@#~A" (address-text extension symbolizer)))
          (6 (relative))
          (7 (format nil "@~A" (relative))))
        (let ((r (register-text idx)))
          (ecase mode
            (0 r)
            (1 (format nil "(~A)" r))
            (2 (format nil "(~A)+" r))
            (3 (format nil "@(~A)+" r))
            (4 (format nil "-(~A)" r))
            (5 (format nil "@-(~A)" r))
            (6 (format nil "~O(~A)" (signed extension) r))
            (7 (format nil "@~O(~A)" (signed extension) r)))))))

(defun reserved-specifier-p (entry word)
  "Idx 7 with mode 0, 1, 4 or 5: the PC without an extension word, which
has no spelling and traps."
  (and (eq (instruction-format entry) :operand)
       (= 7 (ldb +idx-field+ word))
       (member (ldb +mode-field+ word) '(0 1 4 5))))

(defun disassemble-word (read address &optional symbolizer)
  "The instruction at ADDRESS as text, and its length in words. READ maps
an address to its word; SYMBOLIZER, if given, maps an address to a name or
nil, used for targets and absolute addresses. A word that is no
instruction is .WORD and one long."
  (let* ((word (funcall read address))
         (mnemonic (word-mnemonic word))
         (entry (instruction (ldb +opcode-field+ word)))
         (length (instruction-length word))
         (next (word+ address length))
         (reg (ldb +reg-field+ word))
         (aux (ldb +aux-field+ word))
         (parts '()))
    (unless (and mnemonic (not (reserved-specifier-p entry word)))
      (return-from disassemble-word (values (format nil ".WORD ~O" word) 1)))
    (ecase (instruction-format entry)
      (:operand
       (let* ((opcode (instruction-opcode entry))
              (mode (ldb +mode-field+ word))
              (idx (ldb +idx-field+ word))
              (extension (and (= length 2) (funcall read (word+ address 1))))
              (immediate (and (= mode 2) (= idx 7) (compose-mnemonic entry aux t))))
         (when (and (= opcode #o70) (plusp aux))          ; PXCT bits, operand
           (push (format nil "~O" aux) parts))
         (cond ((member (cons opcode aux) +reg-omitted+ :test #'equal))
               ((eq (instruction-reg entry) :ignored))
               ((eq (instruction-reg entry) :mask)                    ; JFCL flags
                (push (format nil "~O" reg) parts))
               ((and (eq (instruction-reg entry) :optional) (= reg 7)))
               (t (push (register-text reg) parts)))
         (push (operand-text mode idx extension next immediate symbolizer) parts)))
      (:mask
       (push (register-text reg) parts)
       (push (mask-text (ldb +mask-field+ word)) parts))
      (:imm12
       (let ((field (ldb +imm12-field+ word)))
         (push (if (= (instruction-opcode entry) #o03)
                   (address-text (word+ next (signed field 12)) symbolizer)
                   (format nil "~O" field))
               parts)))
      (:none
       (when (eq (instruction-aux entry) :level)
         (push (format nil "~O" aux) parts))))
    (values (format nil "~A~@[ ~{~A~^, ~}~]" mnemonic (reverse parts)) length)))
