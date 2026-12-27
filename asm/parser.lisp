;;;; asm/parser.lisp -- the parser object: lookahead over a token vector,
;;;; expect / require / forbid, and the error conditions. There is no
;;;; "consume it if it is there": where a token is optional the caller
;;;; looks at PEEK-TYPE and says so, and everything else is EXPECT.
;;;; Cribbed in shape from cl-compiler's parser (~/src/cl-compiler/parser),
;;;; without its scopes, contexts and linkage: an assembler has one flat
;;;; namespace and parses one line at a time.

(in-package #:j18/asm)

(defstruct (parser (:constructor %make-parser (tokens)))
  (tokens #() :type simple-vector)
  (index 0 :type fixnum))

(defun make-parser (tokens)
  (%make-parser (coerce tokens 'simple-vector)))

(defun peek-token (parser &optional (distance 0))
  "The token DISTANCE ahead, or nil past the end."
  (let ((i (+ (parser-index parser) distance)))
    (when (< -1 i (length (parser-tokens parser)))
      (svref (parser-tokens parser) i))))

(defun peek-type (parser &optional (distance 0))
  (let ((token (peek-token parser distance)))
    (and token (token-type token))))

(defun consume-token (parser)
  (let ((token (peek-token parser)))
    (when token (incf (parser-index parser)))
    token))

(defun last-token (parser)
  "The token most recently consumed, for errors at end of input."
  (peek-token parser -1))

;;; Errors. Every one carries a line and column; a syntax error also says
;;; what was expected, as a bare list after a colon: "unexpected comma,
;;; expected: name". No article goes into a description, since none
;;; reads right in every sentence a description ends up in. The assembler catches them per line, records them
;;; and resyncs at the next newline, so one run reports every error.

(define-condition assembly-error (error)
  ((line    :initarg :line    :reader error-line)
   (column  :initarg :column  :reader error-column)
   (message :initarg :message :reader error-message)
   (file    :initarg :file    :initform nil :reader error-file))   ; an included file; nil = the main source
  (:report (lambda (c s)
             (format s "~@[~A: ~]line ~D, column ~D: ~A"
                     (error-file c) (error-line c) (error-column c) (error-message c)))))

(define-condition syntax-error (assembly-error)
  ((expected :initarg :expected :initform nil :reader error-expected))
  (:report (lambda (c s)
             (format s "~@[~A: ~]line ~D, column ~D: ~A~@[, expected: ~A~]"
                     (error-file c) (error-line c) (error-column c) (error-message c) (error-expected c)))))

(define-condition semantic-error (assembly-error) ())

(defun signal-syntax-error (token message &optional expected)
  (error 'syntax-error :line (if token (token-line token) 0)
                       :column (if token (token-column token) 0)
                       :file (and token (token-file token))
                       :message message :expected expected))

(defun signal-semantic-error (token message &rest args)
  (error 'semantic-error :line (if token (token-line token) 0)
                         :column (if token (token-column token) 0)
                         :file (and token (token-file token))
                         :message (apply #'format nil message
                                         (mapcar (lambda (arg)   ; a private name prints as written
                                                   (if (stringp arg)
                                                       (subseq arg 0 (or (position (code-char 1) arg) (length arg)))
                                                       arg))
                                                 args))))

(defun position-token (parser)
  "The token to blame: the next one, or the last one at end of input."
  (or (peek-token parser) (last-token parser)))

(defun describe-type (type)
  (case type
    (:newline "end of line") (:comma "comma") (:lparen "(") (:rparen ")")
    (:lbrace "{") (:rbrace "}") (:lbracket "[") (:rbracket "]") (:colon ":") (:assign "=") (:join "'")
    (:identifier "name") (:number "number") (:string "string")
    (t (string-downcase (string type)))))

(defun expect (parser type &optional (what (describe-type type)))
  "Consume the next token, which must be of TYPE."
  (let ((token (peek-token parser)))
    (if (and token (eq (token-type token) type))
        (consume-token parser)
        (signal-syntax-error (position-token parser)
                             (if token
                                 (format nil "unexpected ~A" (describe-type (token-type token)))
                                 "unexpected end of input")
                             what))))

(defun require-ahead (parser types &optional what)
  "The next token must be one of TYPES; it is not consumed."
  (unless (member (peek-type parser) types)
    (signal-syntax-error (position-token parser)
                         (if (peek-token parser)
                             (format nil "unexpected ~A" (describe-type (peek-type parser)))
                             "unexpected end of input")
                         (or what (format nil "~{~A~^, ~}" (mapcar #'describe-type types))))))

(defun forbid-ahead (parser types message)
  "The next token must not be one of TYPES; it is not consumed."
  (when (member (peek-type parser) types)
    (signal-syntax-error (peek-token parser) message)))

(defmacro token-case ((var parser) &body clauses)
  "CASE on the next token's type, with VAR bound to the token. The type is
nil at end of input, so a (nil ...) clause catches it."
  `(let ((,var (peek-token ,parser)))
     (case (and ,var (token-type ,var))
       ,@clauses)))
