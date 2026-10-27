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
