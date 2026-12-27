;;;; asm/macro.lisp -- macros: .DEFINE name params ... .TERMIN, expanded by
;;;; splicing tokens into the stream in pass one.
;;;; Settled 2026-10-27: MIDAS's facility under dot names. A body is kept
;;;; as raw tokens and parsed only when expanded; arguments are positional
;;;; with defaults; a symbol ending in $ is private to one expansion; a
;;;; definition precedes its use; expansion depth is capped.

(in-package #:j18/asm)

(defconstant +expansion-limit+ 32
  "How deep expansions may nest before a macro is presumed to call itself.")

(defstruct macro
  name
  parameters                    ; list of (NAME . default-tokens-or-nil)
  body                          ; the tokens between the .DEFINE line and .TERMIN, newlines included
  token)                        ; the defining token, for errors

(defun directive-p (token name)
  (and token (eq (token-type token) :identifier) (string-equal (token-value token) name)))

(defun line-end (parser)
  "The index of the newline ending the current line, or of the end."
  (loop for i from (parser-index parser)
        for token = (peek-token parser (- i (parser-index parser)))
        while (and token (not (eq (token-type token) :newline)))
        finally (return i)))

(defun render-tokens (tokens)
  "The text of TOKENS, for the listing of an expanded line."
  (with-output-to-string (out)
    (loop for token across (coerce tokens 'vector)
          for first = t then nil
          do (unless (or first (member (token-type token) '(:comma :colon :rparen :rbrace)))
               (write-char #\Space out))
             (case (token-type token)
               (:identifier (write-string (token-value token) out))
               (:number (format out "~O" (token-value token)))
               (:string (format out "~S" (token-value token)))
               (t (write-char (car (rassoc (token-type token) *punctuation*)) out))))))

;;; Definitions.

(defun definition-line-p (parser)
  (directive-p (peek-token parser) ".DEFINE"))

(defun collect-definition (assembly parser)
  "From .DEFINE to its matching .TERMIN: the name, the parameters with
their defaults, and the body as tokens. Nested definitions are kept
inside the body for the expansion to define."
  (let* ((define (consume-token parser))
         (name-token (expect parser :identifier "a macro name"))
         (name (fold (token-value name-token)))
         (parameters '()))
    (loop until (member (peek-type parser) '(:newline nil))
          do (let ((parameter (expect parser :identifier "a parameter name")))
               (push (cons (fold (token-value parameter))
                           (when (eq (peek-type parser) :assign)
                             (consume-token parser)
                             (loop until (member (peek-type parser) '(:comma :newline nil))
                                   collect (consume-token parser))))
                     parameters)
               (if (eq (peek-type parser) :comma)
                   (consume-token parser)
                   (require-ahead parser '(:newline nil) "end of line"))))
    (expect parser :newline)
    (let ((body '()) (depth 0))
      (loop
        (let ((token (peek-token parser)))
          (cond ((null token)
                 (signal-syntax-error define (format nil ".DEFINE ~A has no .TERMIN" (token-value name-token))))
                ((directive-p token ".DEFINE") (incf depth))
                ((directive-p token ".TERMIN")
                 (if (zerop depth)
                     (progn (consume-token parser) (return))
                     (decf depth))))
          (push (consume-token parser) body)))
      (when (gethash name (assembly-macros assembly))
        (signal-semantic-error name-token "~A is already a macro" (token-value name-token)))
      (setf (gethash name (assembly-macros assembly))
            (make-macro :name name :parameters (nreverse parameters)
                        :body (nreverse body) :token name-token)))))

;;; Joining. MACRO-10's apostrophe: inside a body, ' is deleted and the
;;; text on either side becomes one token, so a parameter may be joined
;;; to a prefix or suffix. The joined text is read again by the lexer and
;;; must come out as exactly one name or number.

(defun join-text (token)
  (case (token-type token)
    (:identifier (token-value token))
    (:number (format nil "~O" (token-value token)))
    (t (signal-syntax-error token "' must join two names"))))

(defun join-tokens (tokens)
  "TOKENS with every ' and its two neighbours replaced by the one token
their text spells."
  (let ((out '()))
    (loop while tokens
          do (let ((token (pop tokens)))
               (if (eq (token-type token) :join)
                   (let ((left (or (pop out) (signal-syntax-error token "' must join two names")))
                         (right (or (pop tokens) (signal-syntax-error token "' must join two names"))))
                     (let ((joined (tokenize (concatenate 'string (join-text left) (join-text right)))))
                       (unless (and (= (length joined) 1)
                                    (member (token-type (first joined)) '(:identifier :number)))
                         (signal-syntax-error token (format nil "~A'~A does not join into one name"
                                                            (join-text left) (join-text right))))
                       (let ((copy (copy-token left)))
                         (setf (token-type copy) (token-type (first joined))
                               (token-value copy) (token-value (first joined)))
                         (push copy out))))
                   (push token out))))
    (nreverse out)))

;;; Invocations.

(defun invocation-line-p (assembly parser)
  (let ((first (peek-token parser)))
    (and first (eq (token-type first) :identifier)
         (or (gethash (fold (token-value first)) (assembly-macros assembly))
             (and (eq (peek-type parser 1) :colon)
                  (let ((second (peek-token parser 2)))
                    (and second (eq (token-type second) :identifier)
                         (gethash (fold (token-value second)) (assembly-macros assembly)))))))))

(defun collect-arguments (parser)
  "Each argument is the tokens to the next comma at bracket depth zero."
  (let ((arguments '()) (current '()) (depth 0))
    (loop until (member (peek-type parser) '(:newline nil))
          do (let ((token (consume-token parser)))
               (case (token-type token)
                 ((:lparen :lbrace) (incf depth))
                 ((:rparen :rbrace) (decf depth)))
               (if (and (eq (token-type token) :comma) (zerop depth))
                   (progn (push (nreverse current) arguments) (setf current '()))
                   (push token current))))
    (when (or current arguments) (push (nreverse current) arguments))
    (nreverse arguments)))

(defun expand-invocation (assembly parser)
  "Replace the invocation line, from the macro name to its newline, with
the body: parameters substituted, $ symbols made private, every token
stamped with the invocation's line and the expansion's depth."
  (let* ((name-token (consume-token parser))
         (macro (gethash (fold (token-value name-token)) (assembly-macros assembly)))
         (depth (1+ (or (token-origin name-token) 0)))
         (serial (incf (assembly-expansions assembly)))
         (arguments (collect-arguments parser)))
    (when (> depth +expansion-limit+)
      (signal-semantic-error name-token "~A is nested ~D deep; is it calling itself?"
                             (token-value name-token) depth))
    (when (> (length arguments) (length (macro-parameters macro)))
      (signal-semantic-error name-token "~A takes ~D argument~:P; ~D given"
                             (token-value name-token) (length (macro-parameters macro)) (length arguments)))
    (let ((bindings (loop for (parameter . default) in (macro-parameters macro)
                          for i from 0
                          collect (cons parameter (or (nth i arguments) default
                                                      (signal-semantic-error name-token "~A: no argument for ~A"
                                                                             (token-value name-token) parameter)))))
          (expansion '()))
      (flet ((stamp (token)
               (let ((copy (copy-token token)))
                 (setf (token-line copy) (token-line name-token)
                       (token-origin copy) depth)
                 copy)))
        ;; Substitute the parameters, then join across each ', then make
        ;; the $ symbols private: so I'CELL with CELL=TOIN is ITOIN, and
        ;; a joined name ending in $ is private like any other.
        (dolist (token (macro-body macro))
          (let ((binding (and (eq (token-type token) :identifier)
                              (assoc (fold (token-value token)) bindings :test #'string=))))
            (if binding
                (dolist (argument-token (cdr binding)) (push (stamp argument-token) expansion))
                (push (stamp token) expansion))))
        (setf expansion (join-tokens (nreverse expansion)))
        (dolist (token expansion)
          (when (and (eq (token-type token) :identifier)
                     (> (length (token-value token)) 1)
                     (char= #\$ (char (token-value token) (1- (length (token-value token))))))
            (setf (token-value token) (format nil "~A~D" (token-value token) serial)))))
      ;; Splice: the tokens before the invocation, the expansion, then the
      ;; rest after the invocation's own newline, which the body's last
      ;; newline replaces.
      (let* ((tokens (parser-tokens parser))
             (at (if (eq (peek-type parser) :newline) (1+ (parser-index parser)) (parser-index parser)))
             (start (- at 1 (loop for i from 1 for tok = (peek-token parser (- i)) while (and tok (not (eq (token-type tok) :newline))) count t)))
             (new (concatenate 'simple-vector
                               (subseq tokens 0 (max 0 (1+ start)))
                               (coerce expansion 'simple-vector)
                               (subseq tokens at))))
        (setf (parser-tokens parser) new
              (parser-index parser) (max 0 (1+ start)))))))
