;;;; asm/expression.lisp -- assembler expressions: a shunting-yard parser
;;;; to a small AST, and the evaluator pass two runs over it.
;;;; Cribbed in shape from cl-compiler's parse-arithmetic-expression and
;;;; eval-constant-expr, pruned to what an assembler needs: six binary
;;;; operators at two priorities, unary minus, parentheses, numbers,
;;;; symbols, the location counter, one-character strings and .LENGTH of
;;;; a string. Brackets
;;;; group exactly as parentheses do, each closer matching its own opener;
;;;; they exist because ( means a register in operand position, so #[A+B]
;;;; cannot be misread where #(A+B) can.
;;;;
;;;; Precedence, settled for the assembler: * / & bind tighter than + - !,
;;;; all left-associative, as a C programmer expects and as the pcc back
;;;; end will emit; MACRO-11's strict left-to-right was declined.

(in-package #:j18/asm)

(defparameter *binary-operators*
  '((:multiply 2) (:divide 2) (:and 2)
    (:plus 1) (:minus 1) (:or 1))
  "Operator token type and priority; every one is left-associative.")

(defconstant +unary-priority+ 3)

(defun binary-priority (type)
  (second (assoc type *binary-operators*)))

;;; The AST: (:constant n), (:symbol "NAME" token), (:here token),
;;; (:unary :minus x), (:binary op l r). Symbol and here nodes keep their
;;; token so pass two can blame an undefined name at its own position.

(defun parse-length (parser operator)
  "MIDAS's .LENGTH: the character count of the string that follows."
  (let ((token (peek-token parser)))
    (unless (and token (eq (token-type token) :string))
      (signal-syntax-error (or token operator) ".LENGTH takes a string" "string"))
    (consume-token parser)
    (length (token-value token))))

(defun parse-expression (parser)
  "An expression from the next tokens, as an AST. Stops at the first
token that cannot continue it: a comma, a newline, an unmatched ) or a
( after a complete operand, which is how X(Rn) hands the index part back
to the operand parser."
  (let ((operators '())
        (values '())
        (expecting-operand t)
        (last nil))
    (labels ((reduce-top ()
               (let ((op (pop operators)))
                 (case op
                   (:lparen (signal-syntax-error last "mismatched parentheses" ")"))
                   (:lbracket (signal-syntax-error last "mismatched brackets" "]"))
                   (:negate (let ((x (pop values)))
                              (unless x (signal-syntax-error last "missing operand"))
                              (push `(:unary :minus ,x) values)))
                   (t (let ((right (pop values)) (left (pop values)))
                        (unless (and left right) (signal-syntax-error last "missing operand"))
                        (push `(:binary ,op ,left ,right) values))))))
             (top-priority ()
               (case (first operators)
                 ((nil :lparen :lbracket) 0)
                 (:negate +unary-priority+)
                 (t (binary-priority (first operators)))))
             (finish ()
               (when expecting-operand
                 (signal-syntax-error (position-token parser)
                                      (cond (last "incomplete expression")
                                            ((peek-token parser)
                                             (format nil "unexpected ~A" (describe-type (peek-type parser))))
                                            (t "unexpected end of input"))
                                      "operand"))
               (loop while operators do (reduce-top))
               (first values)))
      (loop
        (let ((token (peek-token parser)))
          (cond
            ((null token) (return (finish)))
            (expecting-operand
             (case (token-type token)
               (:number (consume-token parser)
                        (push `(:constant ,(token-value token)) values)
                        (setf expecting-operand nil))
               (:string (consume-token parser)
                        (unless (= 1 (length (token-value token)))
                          (signal-semantic-error token "a string in an expression is one character; ~S is ~D"
                                                 (token-value token) (length (token-value token))))
                        (push `(:constant ,(char-code (char (token-value token) 0))) values)
                        (setf expecting-operand nil))
               (:identifier (consume-token parser)
                            (push (cond ((string= (token-value token) ".")
                                         `(:here ,token))
                                        ((string-equal (token-value token) ".LENGTH")
                                         `(:constant ,(parse-length parser token)))
                                        (t `(:symbol ,(token-value token) ,token)))
                                  values)
                            (setf expecting-operand nil))
               (:minus (consume-token parser) (push :negate operators))
               (:plus (consume-token parser))                     ; unary plus: nothing
               ((:lparen :lbracket) (push (token-type (consume-token parser)) operators))
               (t (return (finish)))))
            (t
             (case (token-type token)
               ((:multiply :divide :and :plus :minus :or)
                (consume-token parser)
                (loop while (>= (top-priority) (binary-priority (token-type token)))
                      do (reduce-top))
                (push (token-type token) operators)
                (setf expecting-operand t))
               ((:rparen :rbracket)
                (let ((opener (if (eq (token-type token) :rparen) :lparen :lbracket)))
                  (if (member opener operators)
                      (progn (consume-token parser)
                             (loop until (eq (first operators) opener) do (reduce-top))
                             (pop operators))
                      (return (finish)))))
               (t (return (finish))))))
          (setf last (or (last-token parser) last)))))))

(defun evaluate-expression (node environment)
  "The value of NODE. ENVIRONMENT is a function of a name, \".\" for the
location counter, returning its value or signalling."
  (ecase (first node)
    (:constant (second node))
    (:here (funcall environment "." (second node)))
    (:symbol (funcall environment (second node) (third node)))
    (:unary (- (evaluate-expression (third node) environment)))
    (:binary
     (destructuring-bind (op left right) (rest node)
       (let ((l (evaluate-expression left environment))
             (r (evaluate-expression right environment)))
         (ecase op
           (:plus (+ l r)) (:minus (- l r)) (:multiply (* l r))
           (:divide (if (zerop r)
                        (error 'semantic-error :line 0 :column 0 :message "division by zero")
                        (truncate l r)))
           (:and (logand l r)) (:or (logior l r))))))))
