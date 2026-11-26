(in-package #:j18/tests)

(def-suite asm-tests :in all-tests)
(in-suite asm-tests)

(test assembler-line-splits-into-tokens
  "Label, mnemonic, PDP-11 operands, comment, newline; a directive on the
next line carries its line and column."
  (let* ((tokens (tokenize (format nil "LOOP:~CMOVE R1,@-(R2) ; copy~%~C.WORD 19.~%"
                                   #\Tab #\Tab)))
         (word (nth 11 tokens)))
    (is (equal '(:identifier :colon :identifier :identifier :comma
                 :deferred :minus :lparen :identifier :rparen :newline
                 :identifier :number :newline)
               (mapcar #'token-type tokens)))
    (is (equal "LOOP" (token-value (first tokens))))
    (is (equal ".WORD" (token-value word)))
    (is (= 2 (token-line word)))
    (is (= 8 (token-column word)))))

(test numbers-are-octal-unless-dotted
  (is (= 15 (token-value (first (tokenize "17")))))
  (is (= 17 (token-value (first (tokenize "17.")))))
  (is (= 19 (token-value (first (tokenize "19.")))))
  (signals error (tokenize "19")))

(test strings-take-either-delimiter
  "A string sits between a pair of \" or a pair of |, each literal inside
the other, with backslash escapes; a newline inside is an error."
  (let ((tokens (tokenize "\"say \\\"hi\\\"\\n\" |a \"quoted\" word| \"\\101\\7\"")))
    (is (equal '(:string :string :string) (mapcar #'token-type tokens)))
    (is (equal (format nil "say \"hi\"~%") (token-value (first tokens))))
    (is (equal "a \"quoted\" word" (token-value (second tokens))))
    (is (equal '(65 7) (map 'list #'char-code (token-value (third tokens)))))
    (signals error (tokenize (format nil "\"open~%")))))

(test brace-lists-lex-with-the-range-as-one-identifier
  "Braces are tokens; R0..R6 is one identifier, since . is an identifier
character, and the parser splits the range."
  (let ((tokens (tokenize "PUSH ISP, {R0..R6, PC, ST}")))
    (is (equal '(:identifier :identifier :comma :lbrace :identifier :comma
                 :identifier :comma :identifier :rbrace)
               (mapcar #'token-type tokens)))
    (is (equal "R0..R6" (token-value (fifth tokens))))))

;;; Expressions.

(defun evaluate-string (source &optional bindings)
  "Parse SOURCE as one expression and evaluate it with BINDINGS, an alist
of name to value; \".\" may be bound too."
  (evaluate-expression (parse-expression (make-parser (tokenize source)))
                       (lambda (name token)
                         (declare (ignore token))
                         (or (cdr (assoc name bindings :test #'string-equal))
                             (error "undefined ~A" name)))))

(test expressions-bind-multiply-tighter-than-add-and-evaluate
  (is (= 7 (evaluate-string "1+2*3")))
  (is (= 9 (evaluate-string "(1+2)*3")))
  (is (= 2 (evaluate-string "-3+5")))
  (is (= 8 (evaluate-string "17./2")))
  (is (= #o13 (evaluate-string "7&3!10")))                  ; (7&3)!10
  (is (= #o102 (evaluate-string "\"A\"+1")))                 ; a one-character string is its code
  (is (= #o102 (evaluate-string ".+2" '(("." . #o100)))))
  (is (= #o30 (evaluate-string "str*2" '(("STR" . #o14))))))

(test a-malformed-expression-says-where-and-what
  (flet ((failure (source)
           (handler-case (progn (parse-expression (make-parser (tokenize source))) nil)
             (assembly-error (e) e))))
    (let ((e (failure "1+")))
      (is (typep e 'syntax-error))
      (is (= 1 (error-line e)))
      (is (equal "an operand" (error-expected e))))
    (is (typep (failure "(1+2") 'syntax-error))
    (is (typep (failure "\"AB\"") 'semantic-error))))

;;; Assembling.

(defun words-of (source &key strict)
  "SOURCE assembled; the words as a list, or the error strings when it failed."
  (let ((assembly (assemble-string source :strict strict)))
    (if (assembly-errors assembly)
        (assembly-error-strings assembly)
        (coerce (assembly-words assembly) 'list))))

(defun one-word (source)
  "A single instruction's first word, as six octal digits in a string."
  (let ((words (words-of source)))
    (if (and (listp words) (integerp (first words)))
        (format nil "~6,'0O" (first words))
        words)))

;;; The hand-assembled hello, the assembler's oracle: these words were
;;; packed by hand and ran before the assembler existed.

(defparameter +hello+
  (append
   (list (w #o10 1 2 7 0) #o30                ;  0 MOVE R1, #STR      byte index of STR, 14 * 2
         (w #o12 0 2 1 0)                     ;  2 LOOP: LDB R0, (R1)+
         (w #o07 0 3 7 1) #o13                ;  3 JUMPE R0, @#DONE
         (w #o32 7 3 7 2) #o10060             ;  5 POLL: SKIPL @#UXCSR  transmitter ready?
         (imm12 #o03 -3)                      ;  7 JRST POLL
         (w #o11 0 3 7 0) #o10061             ; 10 MOVEM R0, @#UXBUF
         (imm12 #o03 #o-11)                   ; 12 JRST LOOP
         (halt 0))                            ; 13 DONE: HALT 0
   (string-words (format nil "Hello, world!~%"))))   ; 14 STR

(defparameter +hello-source+
  "UXCSR=10060
UXBUF=10061
        MOVEI   R1, STR*2       ; byte index of the string
LOOP:   LDB     R0, (R1)+
        JUMPE   R0, @#DONE
POLL:   SKIPL   @#UXCSR         ; transmitter ready?
        JRST    POLL
        MOVEM   R0, @#UXBUF
        JRST    LOOP
DONE:   HALT    0
STR:    .ASCIZ  \"Hello, world!\\n\"
")

(test the-hello-source-assembles-to-the-hand-packed-words
  (is (equal +hello+ (words-of +hello-source+))))

(test every-addressing-mode-spells-its-two-digits
  (loop for (source digits) in '(("MOVE R1, R2"       "101020")
                                 ("MOVE R1, (R2)"     "101120")
                                 ("MOVE R1, (R2)+"    "101220")
                                 ("MOVE R1, @(R2)+"   "101320")
                                 ("MOVE R1, -(R2)"    "101420")
                                 ("MOVE R1, @-(R2)"   "101520")
                                 ("MOVE R1, 4(R2)"    "101620")
                                 ("MOVE R1, @4(R2)"   "101720")
                                 ("MOVE R1, #4"       "101270")
                                 ("MOVE R1, @#4"      "101370")
                                 ("MOVE R1, 4"        "101670")
                                 ("MOVE R1, @4"       "101770"))
        do (is (equal digits (one-word source)) "~A" source))
  ;; The two ambiguities: a parenthesized expression, and a negative index.
  (is (equal '(#o101670 #o1) (words-of "MOVE R1, (1+2)")))
  (is (equal '(#o101620 #o777773) (words-of "MOVE R1, -5(R2)"))))

(test i-forms-take-a-bare-expression-with-a-redundant-hash-allowed-and-the-rejected-spellings-are-refused
  (is (equal '(#o101270 7) (words-of "MOVEI R1, 7")))
  (is (equal '(#o101370 #o1000) (words-of "MOVEI R1, @1000")))
  ;; A redundant # is accepted: the I already said it.
  (is (equal (words-of "CAIE R0, 5") (words-of "CAIE R0, #5")))
  (is (equal (words-of "MOVEI R1, @1000") (words-of "MOVEI R1, @#1000")))
  (let ((errors (words-of "MOVEI R1, 4(R2)")))
    (is (search "write MOVE" (first errors))))
  (is (search "not a mnemonic" (first (words-of "EXCHI R1, 5"))))
  (is (search "not a mnemonic" (first (words-of "MOVEAI R1, 5")))))

(test brace-lists-assemble-to-masks
  (is (equal '(#o176031) (words-of "PUSH R6, {R0, R3, R4}")))
  (is (equal '(#o176031) (words-of "PUSH R6, {R4, R0, R3}")))
  (is (equal '(#o166777) (words-of "POP R6, {R0..R6, PC, ST}")))
  (is (equal '(#o176001) (words-of "PUSH R6, R0")))
  (is (equal '(#o177600) (words-of "PUSH ISP, {ST, PC}")))
  (is (search "cannot be in" (first (words-of "PUSH R6, {ISP}")))))

(test jrst-and-bare-x-measure-from-the-next-word
  (is (equal '(#o037775) (words-of "JRST .-2")))
  (is (equal '(#o101670 #o777776) (words-of "MOVE R1, .")))          ; two words: . is the instruction, next is .+2
  (is (equal '(#o030000 #o037776) (words-of (format nil "A: JRST B~%B: JRST A"))))
  (let ((errors (words-of "JRST .+10001")))
    (is (search "JRST reaches" (first errors)))))

(test jrst-reaches-twelve-signed-bits
  ;; The field is 12 bits, signed, as the emulator decodes it: 2047 words
  ;; forward and 2048 back from the next word, and no further.
  (is (equal '(#o033777) (words-of "JRST .+4000")))
  (is (equal '(#o034000) (words-of "JRST .-3777")))
  (is (search "JRST reaches" (first (words-of "JRST .+4001"))))
  (is (search "JRST reaches" (first (words-of "JRST .-4000")))))

(test the-pseudo-ops-lay-out-data
  (is (equal '(1 #o777777 3) (words-of ".WORD 1, -1, 3")))
  (is (equal '(#o001002 #o003000) (words-of ".BYTE 1, 2, 3")))         ; high byte first, odd count padded
  (is (equal '(0 0 0) (words-of ".BLKW 3")))
  (is (equal '(#o101102 #o103000) (words-of ".ASCII \"ABC\"")))
  (is (equal '(#o101102 #o000000) (words-of ".ASCIZ \"AB\"")))         ; the NUL, then padding
  (is (equal '(#o002101 #o102000) (words-of ".ASCIC \"AB\"")))         ; the count byte, then the text, padded
  (is (equal '(#o003101 #o102103) (words-of ".ASCIC \"ABC\"")))        ; odd length fills the last word
  (is (equal '(#o000000) (words-of ".ASCIC \"\"")))                    ; empty: the count alone
  (is (= 256 (length (words-of (format nil ".ASCIC \"~A\"" (make-string 511 :initial-element #\A)))))) ; 511 fits the 9-bit count
  (is (search "at most 511" (first (words-of (format nil ".ASCIC \"~A\"" (make-string 512 :initial-element #\A))))))
  (is (equal '(#o414243 #o440000) (words-of ".SIXBIT \"ABCD\"")))     ; ASCII - 40, three per word, space padded
  (let ((assembly (assemble-string (format nil ".=1000~%A: .WORD 5~%"))))
    (is (= #o1000 (assembly-origin assembly)))
    (is (= #o1000 (sym-value (lookup (assembly-symbols assembly) "a"))))))

(test symbols-fold-case-resolve-forward-and-refuse-redefinition
  (is (equal '(#o101670 #o0 #o5) (words-of (format nil "MOVE R1, target~%Target: .WORD 5"))))   ; forward, folded; next word is TARGET
  (is (equal '(#o7 #o7) (words-of (format nil "n=3~%.WORD n*2+1~%N=7~%.WORD n"))))              ; = may reassign
  (is (search "already defined at line 1" (first (words-of (format nil "A: .WORD 1~%A: .WORD 2")))))
  (is (search "is undefined" (first (words-of "MOVE R1, nowhere"))))
  (is (search "register name" (first (words-of "R1=5"))))
  (is (equal '(#o1) (words-of (format nil ".STRICT~%SIXCHR: .WORD 1"))))
  (is (search "strict mode allows six" (first (words-of (format nil ".STRICT~%SEVENCH: .WORD 1")))))
  (is (equal '(#o1) (words-of "longname: .WORD 1"))))                                              ; default mode: any length

(test the-io-macros-expand-to-absolute-moves-on-the-block
  (is (equal '(#o100370 #o17740) (words-of "CONI R0, PI")))
  (is (equal '(#o100370 #o17741) (words-of "DATAI R0, PI")))
  (is (equal '(#o111370 #o17760) (words-of "CONO R1, APR")))
  (is (equal '(#o111370 #o10041) (words-of (format nil "UART=10040~%DATAO R1, UART")))))

(test aliases-and-system-forms-encode-their-fields
  (is (equal '(#o166200) (words-of "POPJ R6")))
  (is (equal '(#o167600) (words-of "RTI")))
  (is (equal '(#o070100) (words-of "NOP")))
  (is (equal '(#o110031) (words-of "SETZ R3")))
  (is (equal '(#o110032) (words-of "SETO R3")))
  (is (equal '(#o070114) (words-of "JUMPA (R1)")))
  (is (equal '(#o720007) (words-of "SPL 7")))
  (is (equal '(#o710000) (words-of "WAIT")))
  (is (equal '(#o700110) (words-of "XCT (R1)")))
  (is (equal '(#o700113) (words-of "PXCT 3, (R1)")))
  (is (search "0 is XCT" (first (words-of "PXCT 0, (R1)"))))
  (is (search "takes an address" (first (words-of "XCT R1")))))

;;; Macros.

(test macros-expand-with-positional-arguments-and-defaults
  "FOURTH's header idiom: the link chain threads by reassigning LINK."
  (is (equal '(0 #o446560 0 #o400000 #o636741 #o600000 3 #o576645 #o620000)
             (words-of (format nil "LINK=0~%.DEFINE HEADER NAME, FLAGS=0~%        .WORD FLAGS!LINK~%LINK=.-1~%        .NAME NAME~%.TERMIN~%        HEADER \"DUP\"~%        HEADER \"SWAP\", 400000~%        HEADER \"OVER\"~%"))))
  (is (equal (words-of ".NAME \"0BRANCH\"") (words-of ".NAME \"0BRANC\""))
      ".NAME keeps the first six characters, as a Forth header matches on them"))

(defun symtab-of (source)
  "SOURCE assembled: its words as a list, and a function from a symbol's
name to its value."
  (let ((assembly (assemble-string source)))
    (is (null (assembly-errors assembly)) "~{~A~^; ~}" (assembly-error-strings assembly))
    (values (coerce (assembly-words assembly) 'list)
            (lambda (name) (sym-value (lookup (assembly-symbols assembly) name))))))

(test symtab-lays-labels-by-value-then-equates-by-name
  "Three words an entry: the name in two SIXBIT words, then the value.
Labels first, by value, so typeout finds the nearest below an address;
the equates after HK, by name, the predefined APR and PI among them."
  (multiple-value-bind (words value)
      (symtab-of (format nil "A:      .WORD 1~%B=5~%C:      .WORD 2~%T:      .SYMTAB HK,E~%"))
    ;; Labels A C T HK E, equates APR B PI: eight entries from 2.
    (is (= (+ 2 (* 3 8)) (length words)))
    (is (= (+ 2 (* 3 5)) (funcall value "HK")))
    (is (= (+ 2 (* 3 8)) (funcall value "E")))
    (is (equal '(#o410000 0 0) (subseq words 2 5)))                ; A, at 0
    (is (equal '(#o430000 0 1) (subseq words 5 8)))                ; C, at 1
    (is (equal '(#o640000 0 2) (subseq words 8 11)))               ; T, at 2
    (let ((hk (funcall value "HK")))
      (is (equal '(#o416062 0 #o17760) (subseq words hk (+ hk 3))))        ; APR
      (is (equal '(#o420000 0 5) (subseq words (+ hk 3) (+ hk 6))))        ; B
      (is (equal '(#o605100 0 #o17740) (subseq words (+ hk 6) (+ hk 9))))))) ; PI

(test symtab-leaves-out-aliases-and-privates-and-waits-for-equates
  "A register alias is not a symbol and a macro's $ label is private to
its expansion, so neither has an entry; an equate set from a later one
is counted in pass one and holds its final value."
  (multiple-value-bind (words value)
      (symtab-of (format nil "X=R3~%.DEFINE D~%L$:     .WORD L$~%.TERMIN~%        D~%F=G+1~%G=4~%        .SYMTAB HK,E~%"))
    ;; One word from D, then labels HK E and equates APR F G PI.
    (is (= (+ 1 (* 3 6)) (length words)))
    (is (= (+ 1 (* 3 2)) (funcall value "HK")))
    (is (equal '(#o460000 0 5) (subseq words (+ (funcall value "HK") 3) (+ (funcall value "HK") 6))))))

(test symtab-keeps-six-characters-and-names-collisions
  (multiple-value-bind (words)
      (symtab-of (format nil "LONGNAME: .WORD 0~%.SYMTAB HK,E~%"))
    (is (equal '(#o545756 #o475641 0) (subseq words 1 4))))
  (is (search "LONGNAME1 and LONGNAME2 are both LONGNA"
              (first (words-of (format nil "LONGNAME1: .WORD 0~%LONGNAME2: .WORD 0~%.SYMTAB HK,E~%"))))))

(test symtab-must-end-the-image
  (is (search "nothing may follow .SYMTAB" (first (words-of (format nil ".SYMTAB HK,E~%.WORD 1~%")))))
  (is (search "nothing may follow .SYMTAB" (first (words-of (format nil ".SYMTAB HK,E~%L:~%")))))
  (is (search "may appear once" (first (words-of (format nil ".SYMTAB A,B~%.SYMTAB C,D~%")))))
  (is (every #'integerp (words-of (format nil ".SYMTAB HK,E~%Q=3~%")))))

(test string-arguments-pass-whole-and-a-label-names-the-first-word
  (is (equal '(#o110151 0 0 #o050170 #o051000)
             (words-of (format nil ".DEFINE MSG TEXT~%        .ASCIZ TEXT~%.TERMIN~%HELLO:  MSG \"Hi\"~%        .WORD HELLO~%        MSG |(x)|~%")))))

(test dollar-labels-are-private-to-each-expansion
  (let ((source (format nil ".DEFINE DELAY N~%        MOVEI R0, N~%LOOP$:  SOJG R0, LOOP$~%.TERMIN~%        DELAY 5~%        DELAY 6~%")))
    (is (equal '(#o100270 5 #o370677 #o777776 #o100270 6 #o370677 #o777776) (words-of source)))
    (is (search "LOOP$ is undefined" (first (words-of (concatenate 'string source (format nil "        JRST LOOP$~%"))))))))

(test an-apostrophe-in-a-body-joins-a-parameter-to-its-neighbour
  "The kernel's VAR derives the init-table label from the cell name:
I'CELL with CELL=TOIN is the one symbol ITOIN. Outside a body ' means nothing."
  (is (equal '(1 2 #o20101 #o20100)
             (words-of (format nil "RAMVARS=20100~%.DEFINE CELL NAME~%NAME=RAMVARS+[I'NAME-INITS]~%        NAME~%.TERMIN~%INITS:~%ITIB:   .WORD 1~%ITOIN:  .WORD 2~%        CELL TOIN~%        CELL TIB~%"))))
  (is (search "only inside a macro body" (first (words-of "MOVE R1, A'B")))))

(test macros-nest-and-recursion-stops-at-the-cap
  (is (equal '(#o11 #o12)
             (words-of (format nil ".DEFINE INNER X~%        .WORD X~%.TERMIN~%.DEFINE OUTER X~%        INNER X+1~%        INNER X+2~%.TERMIN~%        OUTER 10~%"))))
  (is (search "calling itself" (first (words-of (format nil ".DEFINE LOOPY~%        LOOPY~%.TERMIN~%        LOOPY~%"))))))

(test brackets-group-like-parentheses-and-match-their-own-kind
  (is (= 9 (evaluate-string "[1+2]*3")))
  (is (= 9 (evaluate-string "([1+2])*3")))
  (is (equal '(#o101270 #o11) (words-of (format nil "A=1~%B=2~%MOVE R1, #[A+B]*3"))))
  (is (typep (handler-case (progn (parse-expression (make-parser (tokenize "[1+2)"))) nil)
               (assembly-error (e) e))
             'syntax-error)))

(test org-places-and-end-names-the-entry-and-stops-the-assembly
  (let ((assembly (assemble-string (format nil ".ORG 1000~%A: .WORD 5~%START: .WORD 6~%.END START~%.WORD 7~%"))))
    (is (null (assembly-errors assembly)))
    (is (= #o1000 (assembly-origin assembly)))
    (is (= #o1001 (assembly-entry assembly)))
    (is (equalp #(5 6) (assembly-words assembly)))                  ; the word after .END was never read
    (is (search "origin 001000  entry 001001  2 words"
                (with-output-to-string (s) (write-listing assembly s)))))
  (let ((assembly (assemble-string (format nil ".=2000~%.WORD 1~%.END~%"))))
    (is (= #o2000 (assembly-entry assembly)))))                      ; bare .END: the origin

(test a-bare-line-is-a-row-of-cells
  "MIDAS's rule: expressions alone on a line assemble as words, one or
several, separated by whitespace or commas. An operator always joins."
  (is (equal '(1 2 3) (words-of (format nil "A=1~%B=2~%C=3~%A B C"))))
  (is (equal '(1 #o177) (words-of (format nil "A=1~%A 177"))))
  (is (equal '(1 #o777773) (words-of (format nil "A=1~%A, -5"))))
  (is (equal '(#o777774) (words-of (format nil "A=1~%A -5"))))                    ; one expression
  (is (equal '(2 1 0) (words-of (format nil "A=1~%B=2~%L: B~%A, L"))))           ; L labels the first cell, at 0
  (is (search "not a mnemonic" (first (words-of "MOVME R1, 5"))))
  (is (search "not a mnemonic" (first (words-of "MOVIE R1, #5")))))

(test include-splices-a-file-in-place-under-its-own-name-and-lines
  ;; .INCLUDE is C's #include: the file's text stands where the line was,
  ;; so its words land at the location counter, its symbols are the
  ;; includer's, and a macro defined in it expands outside it. What the
  ;; splice keeps is provenance: an error inside the file names that file
  ;; and its own line, not the includer's.
  (let ((dir (uiop:temporary-directory)))
    (with-open-file (out (merge-pathnames "inc.s" dir) :direction :output :if-exists :supersede)
      (format out ".DEFINE TWO~%~T2~%.TERMIN~%INSIDE:~T1~%~TMOVE R1,~%"))
    (with-open-file (out (merge-pathnames "main.s" dir) :direction :output :if-exists :supersede)
      (format out "~T.ORG 100~%~T.INCLUDE \"inc.s\"~%~TTWO~%~TINSIDE~%"))
    (let* ((assembly (assemble-file (merge-pathnames "main.s" dir)))
           (errors (assembly-errors assembly)))
      (is (= 1 (length errors)))
      (is (= 5 (error-line (first errors))) "the included file's own line")
      (is (search "inc.s" (error-file (first errors))))
      (is (equal '(1 2 #o100) (coerce (assembly-words assembly) 'list))
          "its word, the macro's word, its symbol's value"))
    (let ((errors (words-of (format nil "~T.INCLUDE \"no-such-file.s\"~%"))))
      (is (search "cannot open" (first errors))))))

(test sizes-count-the-words-each-file-and-block-placed
  ;; The gap between origins counts for neither, and a statement that
  ;; crosses a block boundary counts on both sides of it.
  (let ((dir (uiop:temporary-directory)))
    (with-open-file (out (merge-pathnames "sizeinc.s" dir) :direction :output :if-exists :supersede)
      (format out "~T1~%~T2~%~T3~%"))
    (with-open-file (out (merge-pathnames "sizemain.s" dir) :direction :output :if-exists :supersede)
      (format out "~T.ORG 7776~%~T.WORD 1,2,3,4~%~T.ORG 20000~%~T.INCLUDE \"sizeinc.s\"~%~T5~%"))
    (let ((assembly (assemble-file (merge-pathnames "sizemain.s" dir))))
      (is (null (assembly-errors assembly)))
      (is (equal '((5 #o7776 #o20003) (3 #o20000 #o20002))
                 (mapcar #'rest (assembly-file-sizes assembly))))
      (is (equal '((0 2) (#o10000 2) (#o20000 4)) (assembly-block-sizes assembly)))
      (let ((report (with-output-to-string (s) (write-sizes assembly s))))
        (is (search "sizeinc.s" report))
        (is (search "block 020000-027777         4 words  4092 free" report))))))

(test a-single-file-in-a-single-block-has-no-size-report
  (is (string= "" (with-output-to-string (s)
                    (write-sizes (assemble-string (format nil "~T.ORG 100~%~T1~%")) s)))))

(test placing-a-word-on-an-occupied-address-is-an-error
  ;; A backward .ORG into a gap is how the slots are laid below a ROM
  ;; assembled from 100, so it is legal; landing on a word already placed
  ;; is the mistake, and the error names both lines.
  (is (equal '(4 0 0 0 0 0 0 0 1 2)
             (words-of (format nil "~T.ORG 110~%A:~T1~%~T2~%~T.ORG 100~%C:~T4~%"))))
  (let ((errors (words-of (format nil "~T.ORG 100~%A:~T1~%~T2~%~T.ORG 101~%B:~T3~%"))))
    (is (= 1 (length errors)))
    (is (search "line 5" (first errors)))
    (is (search "address 101 already holds a word placed at line 3" (first errors)))))

(test a-name-assigned-a-register-is-that-register-everywhere
  ;; TOS=R3 is MACRO-11's R0=%0: the name is a register in every position
  ;; a register may stand, and never a symbol, since a symbol in an operand
  ;; would be an address. A name already a symbol cannot become one.
  (let ((aliased (words-of (format nil "TOS=R3~%IP=R4~%DSP=R5~%RSP=R6~%~
                                        PUSH RSP, IP~%MOVE TOS, (DSP)~%ADD TOS, 1(DSP)~%~
                                        JUMPA @(IP)+~%POP RSP, {TOS, IP}~%")))
        (plain (words-of (format nil "PUSH R6, R4~%MOVE R3, (R5)~%ADD R3, 1(R5)~%~
                                      JUMPA @(R4)+~%POP R6, {R3, R4}~%"))))
    (is (equal plain aliased)))
  (is (search "already defined as a symbol"
              (first (words-of (format nil "TOS=3~%TOS=R3~%"))))))

(test length-of-a-string-is-an-expression-primary
  "FOURTH's header idiom: .LENGTH NAME+FLAGS counts the characters, through
a macro parameter as well as inline; anything but a string after it is an
error that names the operator."
  (is (string= "400003" (one-word (format nil "        .LENGTH |DUP|+400000~%"))))
  (is (string= "000004" (one-word (format nil ".DEFINE H N~%        .LENGTH N~%.TERMIN~%        H |FIND|~%"))))
  (is (search ".LENGTH takes a string"
              (first (assembly-error-strings (assemble-string (format nil "        .LENGTH DUP~%")))))))

(test isp-and-r7-are-not-operand-registers
  "idx 7 in an operand is the PC, so ISP and R7 there would assemble the
reserved PC register modes: each spelling is an error naming the register.
ISP stays legal in reg, where code 7 is the interrupt stack pointer."
  (dolist (operand '("(ISP)" "ISP" "(ISP)+" "-(ISP)" "@(ISP)+" "@-(ISP)" "3(ISP)" "@3(ISP)" "(R7)" "R7"))
    (let ((errors (words-of (format nil "        MOVE R0,~A~%" operand))))
      (is (and (stringp (first errors)) (search "cannot be an operand" (first errors)))
          "MOVE R0,~A: ~S" operand errors)))
  (is (string= (one-word (format nil "        RTI~%")) (one-word (format nil "        POP ISP,{ST,PC}~%"))))
  (is (integerp (first (words-of (format nil "        PUSHJ ISP,0(R1)~%"))))))

;;; Units and sections.

(defun unit-assembly (&rest sources)
  (assemble-sources (loop for source in sources
                          for n from 1
                          collect (cons source (format nil "unit~D.s" n)))))

(test one-source-without-unit-directives-is-not-rearranged
  "The token list goes to pass one as it came, the same object."
  (let ((tokens (tokenize (format nil ".ORG 1000~%A: .WORD 5~%"))))
    (is (eq tokens (j18/asm::arrange-units (list tokens))))))

(test sections-are-laid-out-text-then-data-then-bss
  (let ((assembly (assemble-string (format nil ".ORG 1000~%.DATA~%D: .WORD 2~%.BSS~%B: .BLKW 2~%.TEXT~%T: .WORD 1~%.DATA~%.WORD 3~%"))))
    (is (null (assembly-errors assembly)))
    (is (equalp #(1 2 3 0 0) (assembly-words assembly)))
    (is (= #o1000 (sym-value (lookup (assembly-symbols assembly) "T"))))
    (is (= #o1001 (sym-value (lookup (assembly-symbols assembly) "D"))))
    (is (= #o1003 (sym-value (lookup (assembly-symbols assembly) "B"))))))

;;; Program images.

(defparameter +program-source+
  (format nil ".TEXT~%T: MOVE R0,D~%JRST T~%.DATA~%D: .WORD 7,10~%.BSS~%B: .BLKW 3~%"))

(defun program-of (source &rest program)
  (assemble-string source :program program))

(defun magic-then (&rest words)
  "The header's mark, whatever it is spelled, then WORDS, as a vector."
  (coerce (append (j18/asm::sixbit-words +program-magic+) words) 'vector))

(defun value-of (assembly name)
  (sym-value (lookup (assembly-symbols assembly) name)))

(test a-split-program-has-text-high-data-low-and-a-header-saying-so
  "Text from 400000, data and bss from 0; a PC-relative operand reaches
from one to the other. The header: the mark, flags, its own length, the
three sizes, the low segment's total with the stack, the entry, no load
address, no symbols; then the text and the data, and no bss."
  (let ((assembly (program-of +program-source+ :split t :stack #o100)))
    (is (null (assembly-errors assembly)))
    (is (= #o400000 (value-of assembly "T")))
    (is (= 0 (value-of assembly "D")))
    (is (= 2 (value-of assembly "B")))
    (let ((text (program-text (assembly-program assembly))))
      (is (= 3 (length text)))
      (is (= #o377776 (aref text 1)) "D from the word after the MOVE"))
    (is (equalp (magic-then 1 #o13 3 2 3 #o105 #o400000 0 0)
                (subseq (image-words assembly) 0 +program-header-words+)))
    (is (equalp #(7 #o10) (subseq (image-words assembly) (+ +program-header-words+ 3))))))

(test a-single-program-is-one-piece-from-0-and-its-total-counts-the-text
  (let ((assembly (program-of +program-source+ :stack #o100)))
    (is (null (assembly-errors assembly)))
    (is (= 0 (value-of assembly "T")))
    (is (= 3 (value-of assembly "D")))
    (is (= 5 (value-of assembly "B")))
    (is (equalp (magic-then 0 #o13 3 2 3 #o110 0 0 0)
                (subseq (image-words assembly) 0 +program-header-words+)))
    (is (= (+ +program-header-words+ 5) (length (image-words assembly))))))

(test an-absolute-program-names-where-it-must-load-and-end-names-its-entry
  (let ((assembly (program-of (format nil ".ORG 40000~%.WORD 1~%GO: .WORD 2~%.DATA~%.WORD 3~%.BSS~%.BLKW 4~%.END GO~%")
                              :absolute t)))
    (is (null (assembly-errors assembly)))
    (is (equalp (magic-then 2 #o13 2 1 4 7 #o40001 #o40000 0 1 2 3)
                (image-words assembly)))))

(test a-program-of-several-units-gathers-each-section
  (let ((assembly (assemble-sources (list (cons (format nil ".GLOBL A~%A: .WORD B~%.DATA~%.WORD 5~%") "one.s")
                                          (cons (format nil ".GLOBL B~%.DATA~%B: .WORD 6~%.TEXT~%.WORD A~%") "two.s"))
                                    :program '(:split t))))
    (is (null (assembly-errors assembly)))
    (is (equalp #(1 #o400000) (program-text (assembly-program assembly))))
    (is (equalp #(5 6) (program-data (assembly-program assembly))))))

(test a-program-refuses-what-its-image-cannot-hold
  (flet ((complaint (source &rest program)
           (first (assembly-error-strings (apply #'program-of source program)))))
    (is (search "only zeros" (complaint (format nil ".WORD 1~%.BSS~%.WORD 2~%") :split t)))
    (is (search "in none of them" (complaint (format nil ".ORG 1000~%.WORD 1~%") :split t)))
    (is (search "begins at 0" (complaint (format nil ".ORG 1000~%.WORD 1~%") :stack 0)))
    (is (search "a segment holds" (complaint (format nil ".WORD 1~%") :stack #o400000)))
    (is (null (complaint (format nil ".WORD 1~%") :stack #o377777)))))

(test without-the-asking-nothing-of-a-program-is-there
  "The same source with no program asked for: the image is the words from
the origin, no section mark is defined, and no symbol has an empty name."
  (let ((assembly (assemble-string +program-source+)))
    (is (null (assembly-program assembly)))
    (is (eq (assembly-words assembly) (image-words assembly)))
    (is (= 8 (length (assembly-words assembly))))
    (is (loop for entry being the hash-values of (assembly-symbols assembly)
              never (find (code-char 1) (sym-name entry))))))

(test a-name-is-private-to-its-unit-unless-it-is-globl
  "Both units have a COUNT and an ADD, a label spelled like a mnemonic;
each sees its own. SHARED is one symbol."
  (let ((assembly (unit-assembly
                   (format nil ".ORG 1000~%.GLOBL SHARED~%SHARED: .WORD COUNT~%COUNT: .WORD ADD~%ADD: ADD R0,R1~%")
                   (format nil "COUNT: .WORD SHARED~%.WORD COUNT~%ADD: .WORD ADD~%"))))
    (is (null (assembly-errors assembly)))
    (is (equalp (vector #o1001 #o1002 (aref (assembly-words assembly) 2) #o1000 #o1003 #o1005)
                (assembly-words assembly)))))

(test a-unit-directive-in-one-source-changes-no-word
  (is (equalp (assembly-words (assemble-string (format nil ".ORG 1000~%A: .WORD A~%")))
              (assembly-words (assemble-string (format nil ".ORG 1000~%.GLOBL A~%.TEXT~%A: .WORD A~%"))))))

(test a-global-defined-twice-and-a-private-name-defined-twice-are-errors-in-plain-names
  (let ((twice (unit-assembly (format nil ".GLOBL G~%G: .WORD 1~%") (format nil ".GLOBL G~%G: .WORD 2~%")))
        (private (unit-assembly (format nil "A: .WORD 1~%") (format nil "P: .WORD 1~%P: .WORD 2~%"))))
    (is (search "G is already defined" (first (assembly-error-strings twice))))
    (is (search "P is already defined" (first (assembly-error-strings private))))
    (is (not (find (code-char 1) (first (assembly-error-strings private)))))))

(test end-ends-its-own-unit-and-the-first-entry-stands
  (let ((assembly (unit-assembly (format nil ".ORG 1000~%.WORD 1~%GO: .WORD 2~%.END GO~%.WORD 7~%")
                                 (format nil ".WORD 3~%"))))
    (is (null (assembly-errors assembly)))
    (is (equalp #(1 2 3) (assembly-words assembly)))
    (is (= #o1001 (assembly-entry assembly)))))
