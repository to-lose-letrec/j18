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
