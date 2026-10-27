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
