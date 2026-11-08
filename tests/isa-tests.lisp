(in-package #:j18/tests)

(def-suite isa-tests :in all-tests)
(in-suite isa-tests)

(test fields-read-as-octal-digits
  ;; PUSH R6, {R0, R3, R4} with opcode 17: digits 17 6 0 3 1 -> 176031.
  (let ((w #o176031))
    (is (= #o17 (ldb +opcode-field+ w)))
    (is (= 6 (ldb +reg-field+ w)))
    (is (= #o031 (ldb +mask-field+ w)))))

(test conditions-negate-with-bit-2
  (loop for code from 0 below 4
        do (is (member (aref +conditions+ (logior code 4))
                       '(:always :n :ge :g)))))

(test instruction-length-by-format
  ;; Operand forms: mode 6/7 always extend; the PC extends only in 2/3.
  (is (= 1 (instruction-length #o100200)))   ; MOVE R0, (R2)
  (is (= 2 (instruction-length #o100620)))   ; MOVE R0, X(R2)
  (is (= 2 (instruction-length #o100270)))   ; MOVE R0, #X
  (is (= 1 (instruction-length #o100070)))   ; idx 7 mode 0: a trap, still one word
  ;; Mask and 12-bit forms never extend, whatever the low digits say.
  (is (= 1 (instruction-length #o176770)))   ; PUSH R6, {everything}
  (is (= 1 (instruction-length #o037770)))   ; JRST with a displacement that looks like mode 7
  (is (= 1 (instruction-length #o720007))))  ; SPL 7

(test mnemonics-compose-per-the-naming-rule
  ;; The condition after the name, U last; an immediate is never spelled
  ;; as an I-form, and one the assembler refuses is nil.
  (is (equal "ADDL"   (word-mnemonic #o200272)))
  (is (equal "CAMLU"  (word-mnemonic #o310272)))
  (is (equal "TDNE"   (word-mnemonic #o330271)))
  (is (equal "MOVEM"  (word-mnemonic #o111270)) "a store to an immediate assembles, and traps")
  (is (null (word-mnemonic #o070274)) "JUMPA takes an address")
  (is (null (word-mnemonic #o400270)) "DMOVE takes a pair")
  (is (equal "SETCAM" (word-mnemonic #o520006)))
  (is (equal "JUMPA"  (word-mnemonic #o070104)))
  (is (equal "PXCT"   (word-mnemonic #o700103)))
  (is (equal "SPL"    (word-mnemonic #o720007)))
  (is (null (word-mnemonic #o100006)) "MOVE aux 6 is reserved"))

(test every-spelling-parses-back-to-its-word
  ;; The assembler's parser and the disassembler's composer are inverses:
  ;; the one rule the shared table exists to guarantee. A spelling fixes
  ;; the opcode and the immediate form, and the aux where the name spells
  ;; it (function groups and conditions); JFCL, SPL and PXCT carry theirs
  ;; in an operand instead.
  (loop for entry across *instructions*
        when entry
          do (dotimes (aux 8)
               (dolist (immediate '(nil t))
                 (let ((spelling (compose-mnemonic entry aux immediate))
                       (spelled (member (instruction-aux entry) '(:variant :condition))))
                   (when spelling
                     (multiple-value-bind (opcode aux* immediate*) (parse-mnemonic spelling)
                       (is (and (eq immediate immediate*)
                                (or (not spelled) (eql aux aux*))
                                (= opcode (instruction-opcode entry)))
                           "~A" spelling))))))))

;;; The dense layout.

(test dense-packing-puts-the-first-words-ninth-bits-at-the-top
  ;; 400000 has bit 17; 000400 has bit 8; 123456 is 123 and 456, whose
  ;; right half has bit 8 and the octet 056.
  (is (equalp #(0 0 0 0 #o123 #o056 0 0 #b10010100)
              (pack-words '(#o400000 #o000400 #o123456 0)))))

(test dense-packing-round-trips-with-a-short-final-group
  (let* ((words '(#o777777 #o400001 #o000400 #o377377 #o123456 #o654321 #o000001))
         (octets (pack-words words))
         (back (unpack-octets octets)))
    (is (= 18 (length octets)))
    (is (equalp (coerce (append words '(0)) 'vector) back))))

(defparameter +every-form+
  "        MOVE    R1, R2
        MOVE    R1, (R2)
        MOVE    R1, (R2)+
        MOVE    R1, @(R2)+
        MOVE    R1, -(R2)
        MOVE    R1, @-(R2)
        MOVE    R1, 3(R2)
        MOVE    R1, @-3(R2)
        MOVE    R1, #30
        MOVE    R1, @#10060
        MOVE    R1, HERE
        MOVE    R1, @HERE
HERE:   PUSH    R6, {R0,R1,R2,PC}
        POP     ISP, {PC,ST}
        PUSHJ   ISP, HERE
        JUMPA   HERE
        SETZM   (R1)
        SKIP    (R1)
        SKIPE   R1, (R1)
        CAME    R1, #5
        MOVEM   R1, #5
        ADDM    R1, (R2)
        JFCL    3, HERE
        PXCT    2, (R1)
        XCT     (R1)
        SPL     5
        WAIT
        HALT    3
        JRST    HERE
        .WORD   777777
        .WORD   100070
        .WORD   70274
"
  "Every operand mode, both PC-relative forms, the immediate as #, never an
I-form, every instruction format, the reg rules (stack, optional,
omitted, flags), PXCT's bits, SPL's level; then an unassigned opcode, a
reserved specifier and an immediate target, which are data.")

(test disassembly-is-the-inverse-of-assembly
  "Each statement of +every-form+ disassembles to its own text, labels and
spacing aside, and the lengths walk the words exactly."
  (let* ((assembly (j18/asm:assemble-string +every-form+))
         (words (coerce (j18/asm:assembly-words assembly) 'vector))
         (table (j18/asm:assembly-symbols assembly))
         (symbolizer (lambda (address)
                       (loop for entry being the hash-values of table
                             when (eql (j18/asm:sym-value entry) address)
                               return (j18/asm:sym-name entry))))
         (address 0))
    (is (null (j18/asm:assembly-errors assembly)))
    (dolist (line (remove "" (uiop:split-string +every-form+ :separator '(#\Newline)) :test #'string=))
      (let ((expected (string-trim " " (subseq line (1+ (or (position #\: line) -1))))))
        (multiple-value-bind (text length)
            (disassemble-word (lambda (a) (aref words a)) address symbolizer)
          (is (string= (uiop:frob-substrings (format nil "~{~A~^ ~}" (remove "" (uiop:split-string expected :separator '(#\Space #\Tab)) :test #'string=))
                                             '(" ," ", ") ",")
                       text)
              "at ~O: ~S disassembled as ~S" address expected text)
          (incf address length))))
    (is (= address (length words)))))
