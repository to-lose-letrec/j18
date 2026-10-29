;;;; asm/lexer.lisp -- tokens for the cross-assembler.
;;;; Cribbed from cl-compiler's lexer (~/src/cl-compiler/lexer/lexer.lisp)
;;;; with the C parts removed: radix prefixes, keyword tables, C comments,
;;;; multi-character operators, trivia. What stays is the shape: one
;;;; dispatcher on the peeked character, a reader per class, and a token
;;;; that knows where it came from.
;;;;
;;;; Dialect, settled 2026-10-27: ; opens a comment, digits are octal
;;;; unless dotted, pseudo-ops carry MACRO-11's dot names, and a string
;;;; is delimited by a pair of " or a pair of |. There is no ^D or ^O
;;;; and no separate character constant: a one-character string is a
;;;; value in an expression, by the parser's rule.

(in-package #:j18/asm)

(defstruct token
  (type   nil :type keyword)
  (value  nil)                          ; string for :identifier, integer for :number
  (line   1   :type integer)
  (column 0   :type integer)
  (origin nil)                          ; nil from the source; a macro expansion's depth otherwise
  (file   nil))                         ; the file the token came from; nil for the main source

(defstruct (lexer (:constructor make-lexer (&key file)))
  (line   1   :type integer)
  (column 0   :type integer)
  (file   nil :type (or null string)))

;;; Character classes. Newline is not whitespace: it is the statement
;;; terminator and comes back as a token.

(defun whitespace-char-p (char)
  (find char '(#\Space #\Tab #\Return #\Page)))

(defun identifier-start-char-p (char)
  (or (alpha-char-p char) (find char "_.$")))

(defun identifier-char-p (char)
  (or (identifier-start-char-p char) (digit-char-p char)))

;;; Every operator and delimiter is one character, so one table serves
;;; and there is no longest match to run. Bring it back from cl-compiler
;;; if a two-character operator ever appears.

(defparameter *punctuation*
  '((#\( . :lparen)   (#\) . :rparen)
    (#\, . :comma)    (#\: . :colon)
    (#\@ . :deferred) (#\# . :immediate)
    (#\+ . :plus)     (#\- . :minus)
    (#\* . :multiply) (#\/ . :divide)
    (#\& . :and)      (#\! . :or)
    (#\= . :assign)
    (#\' . :join)                       ; in a macro body, I'NAME joins the text on either side
    (#\{ . :lbrace)   (#\} . :rbrace)     ; register lists: PUSH R6, {R0, R3}
    (#\[ . :lbracket) (#\] . :rbracket))) ; grouping in expressions: #[A+B], unmistakable beside (Rn)

(defun tok (lexer type &optional value (column (lexer-column lexer)))
  (make-token :type type :value value :line (lexer-line lexer) :column column :file (lexer-file lexer)))

(defun advance (lexer n)
  (incf (lexer-column lexer) n))

(defun lex-error (lexer control &rest args)
  (error "~? at line ~D, column ~D"
         control args (lexer-line lexer) (lexer-column lexer)))

(defun next-token (lexer stream)
  "The next token from STREAM, or NIL at end of input. Newline is a
token; a comment runs from ; to the end of the line and vanishes."
  (let ((peeked (peek-char nil stream nil)))
    (cond
      ((null peeked) nil)

      ((char= peeked #\Newline)
       (read-char stream)
       (prog1 (tok lexer :newline)
         (incf (lexer-line lexer))
         (setf (lexer-column lexer) 0)))

      ((char= peeked #\;)
       (loop for char = (peek-char nil stream nil)
             while (and char (char/= char #\Newline))
             do (read-char stream) (advance lexer 1))
       (next-token lexer stream))

      ((whitespace-char-p peeked)
       (read-char stream)
       ;; Tab width of 8. Fight me.
       (advance lexer (if (char= peeked #\Tab) 8 1))
       (next-token lexer stream))

      ((digit-char-p peeked) (read-number lexer stream))

      ((identifier-start-char-p peeked) (read-identifier lexer stream))

      ((find peeked "\"|") (read-string lexer stream))

      (t (read-punctuation lexer stream)))))

(defun read-number (lexer stream)
  "Digits are octal; a trailing dot makes them decimal. 17 is fifteen,
17. is seventeen."
  (let ((start (lexer-column lexer))
        (digits (with-output-to-string (out)
                  (loop for char = (peek-char nil stream nil)
                        while (and char (digit-char-p char))
                        do (write-char (read-char stream) out)))))
    (advance lexer (length digits))
    (let* ((dotted (eql (peek-char nil stream nil) #\.))
           (radix (if dotted 10 8)))
      (when dotted
        (read-char stream)
        (advance lexer 1))
      (let ((next (peek-char nil stream nil)))
        (when (and next (identifier-char-p next))
          (lex-error lexer "~A after the number ~A" next digits)))
      (unless (every (lambda (char) (digit-char-p char radix)) digits)
        (lex-error lexer "~A is not octal; write ~A. for decimal" digits digits))
      (tok lexer :number (parse-integer digits :radix radix) start))))

(defun read-identifier (lexer stream)
  "A run of identifier characters, returned as written. Which identifiers
are mnemonics, directives or registers is the parser's business."
  (let ((start (lexer-column lexer))
        (name (with-output-to-string (out)
                (loop for char = (peek-char nil stream nil)
                      while (and char (identifier-char-p char))
                      do (write-char (read-char stream) out)))))
    (advance lexer (length name))
    (tok lexer :identifier name start)))

(defun read-string (lexer stream)
  "The text between a pair of \" or a pair of |, each literal inside the
other, with backslash escapes: \\n, \\t, \\\\, the delimiter, and \\nnn
octal up to \\777. A newline inside is an error."
  (let* ((start (lexer-column lexer))
         (delimiter (read-char stream))
         (text (with-output-to-string (out)
                 (advance lexer 1)
                 (loop
                   (let ((char (read-char stream nil)))
                     (advance lexer 1)
                     (cond ((or (null char) (char= char #\Newline))
                            (lex-error lexer "Unterminated string"))
                           ((char= char delimiter) (return))
                           ((char= char #\\) (write-char (read-escape lexer stream) out))
                           (t (write-char char out))))))))
    (tok lexer :string text start)))

(defun read-escape (lexer stream)
  (let ((char (read-char stream nil)))
    (advance lexer 1)
    (case char
      (#\n #\Newline)
      (#\t #\Tab)
      ((#\\ #\" #\|) char)
      ((#\0 #\1 #\2 #\3 #\4 #\5 #\6 #\7)
       (let ((code (digit-char-p char 8)))
         (loop for i below 2
               for next = (peek-char nil stream nil)
               while (and next (digit-char-p next 8))
               do (read-char stream)
                  (advance lexer 1)
                  (setf code (+ (* code 8) (digit-char-p next 8))))
         (code-char code)))
      (t (lex-error lexer "Unknown escape \\~A" char)))))

(defun read-punctuation (lexer stream)
  (let* ((char (read-char stream))
         (match (assoc char *punctuation*)))
    (unless match
      (lex-error lexer "Unexpected character ~S" char))
    (prog1 (tok lexer (cdr match))
      (advance lexer 1))))

(defun tokenize (string &key file)
  "Every token of STRING, for the parser and for tests."
  (with-input-from-string (stream string)
    (loop with lexer = (make-lexer :file file)
          for token = (next-token lexer stream)
          while token collect token)))
