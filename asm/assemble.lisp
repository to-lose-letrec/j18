;;;; asm/assemble.lisp -- statements, operands and the two passes.
;;;; Source of truth: doc/instruction-set.md "Conventions" (assembler
;;;; syntax, symbols, dialect, register masks) and every class entry;
;;;; isa/table.lisp supplies each mnemonic's shape.
;;;;
;;;; Pass one parses every line into a statement, sizes it, assigns its
;;;; address and defines its label; a statement's size depends only on
;;;; its syntax. Pass two evaluates the expressions, every symbol now
;;;; known, and emits the words. Errors are collected per line.

(in-package #:j18/asm)

;;; The result.

(defstruct assembly
  (origin 0) (words #()) (symbols (make-symbol-table)) (statements '()) (errors '()) strict
  (macros (make-hash-table :test 'equal)) (expansions 0)
  (register-aliases (make-hash-table :test 'equal))
  (entry nil)                   ; from .END; the origin when nil
  symtab                        ; the .SYMTAB statement, if there is one
  (symtab-entries '())          ; its entries in order: (name6 . name), labels first
  program)                      ; a program image's layout, or nil: see PROGRAM below

(defun assembly-error-strings (assembly)
  (mapcar #'princ-to-string (assembly-errors assembly)))

;;; Statements.

(defstruct stmt
  line file source address (size 0) (words '())
  kind                          ; :instruction :assign :origin :data :strict :symtab :empty
  data)                         ; kind-specific: see below

(defstruct insn
  entry opcode aux immediate    ; from the mnemonic
  reg                           ; the reg field, 0-7
  operand                       ; an operand struct, or nil
  mask                          ; mask form: the nine bits
  imm                           ; imm12 form: an expression (HALT, TRAP) ...
  target                        ; ... or a target expression (JRST)
  level)                        ; SPL: an expression for aux

(defstruct operand
  mode idx                      ; the two digits
  expr                          ; the extension word's expression, or the index displacement
  relative)                     ; mode 67 and 77: expr is an address, emitted as a displacement

(defun operand-extension-p (operand)
  (and operand
       (or (>= (operand-mode operand) 6)
           (and (= (operand-idx operand) 7) (member (operand-mode operand) '(2 3))))))

;;; Registers in operand position.

(defun register-token-p (token)
  (and token (eq (token-type token) :identifier) (integerp (register-name (token-value token)))))

(defun parse-register (parser)
  "A register name, 0-7, consumed."
  (let ((token (expect parser :identifier "a register")))
    (let ((n (register-name (token-value token))))
      (unless (integerp n)
        (signal-syntax-error token (format nil "~A is not a register" (token-value token)) "a register"))
      n)))

;;; Operands: the PDP-11 notation under the PDP-10 names. Each spelling
;;; is one branch, and the two ambiguities are settled by lookahead: a (
;;; followed by a register and ) is a register mode, otherwise it opens a
;;; parenthesized expression; a - followed by ( is autodecrement,
;;; otherwise unary minus.

(defun register-in-parens-p (parser &optional (distance 0))
  (and (eq (peek-type parser distance) :lparen)
       (register-token-p (peek-token parser (1+ distance)))
       (eq (peek-type parser (+ distance 2)) :rparen)))

(defun operand-register (token)
  "TOKEN's register as an operand's idx, R0-R6. Code 7 there is the PC,
so neither ISP nor R7 can be written in an operand: ISP is read and
written through PI."
  (let ((n (register-name (token-value token))))
    (when (eql n 7)
      (signal-semantic-error token "~A cannot be an operand: idx 7 is the PC, and ISP is reached through PI"
                             (token-value token)))
    n))

(defun parse-parenthesized-register (parser)
  (expect parser :lparen)
  (prog1 (operand-register (peek-token parser 0))
    (parse-register parser)
    (expect parser :rparen)))

(defun parse-operand (parser)
  (token-case (token parser)
    (:immediate                                              ; #X
     (consume-token parser)
     (make-operand :mode 2 :idx 7 :expr (parse-expression parser)))
    (:deferred
     (consume-token parser)
     (cond ((eq (peek-type parser) :immediate)                ; @#X
            (consume-token parser)
            (make-operand :mode 3 :idx 7 :expr (parse-expression parser)))
           ((register-in-parens-p parser)                     ; @(Rn)+
            (let ((n (parse-parenthesized-register parser)))
              (expect parser :plus "+ after @(Rn)")
              (make-operand :mode 3 :idx n)))
           ((and (eq (peek-type parser) :minus) (register-in-parens-p parser 1))   ; @-(Rn)
            (consume-token parser)
            (make-operand :mode 5 :idx (parse-parenthesized-register parser)))
           (t (let ((expr (parse-expression parser)))
                (if (register-in-parens-p parser)             ; @X(Rn)
                    (make-operand :mode 7 :idx (parse-parenthesized-register parser) :expr expr)
                    (make-operand :mode 7 :idx 7 :expr expr :relative t))))))   ; @X
    (:lparen
     (if (register-in-parens-p parser)
         (let ((n (parse-parenthesized-register parser)))
           (cond ((eq (peek-type parser) :plus)               ; (Rn)+
                  (consume-token parser)
                  (make-operand :mode 2 :idx n))
                 (t (make-operand :mode 1 :idx n))))          ; (Rn)
         (parse-expression-operand parser)))
    (:minus
     (if (register-in-parens-p parser 1)
         (progn (consume-token parser)
                (make-operand :mode 4 :idx (parse-parenthesized-register parser)))   ; -(Rn)
         (parse-expression-operand parser)))
    (:identifier
     (if (and (register-token-p token) (not (eq (peek-type parser 1) :lparen)))
         (progn (consume-token parser)
                (make-operand :mode 0 :idx (operand-register token)))                ; Rn
         (parse-expression-operand parser)))
    (t (parse-expression-operand parser))))

(defun parse-expression-operand (parser)
  "X(Rn) or a bare X, PC-relative."
  (let ((expr (parse-expression parser)))
    (if (register-in-parens-p parser)
        (make-operand :mode 6 :idx (parse-parenthesized-register parser) :expr expr)
        (make-operand :mode 6 :idx 7 :expr expr :relative t))))

(defun parse-immediate-operand (parser entry aux)
  "An I-form takes a bare expression, optionally with @, and nothing else;
the error names the non-I form. A # after the @ is accepted and says
nothing the I did not, so CAIE R0, #5 and CAIE R0, 5 are one word."
  (let ((deferred (eq (peek-type parser) :deferred)))
    (when deferred (consume-token parser))
    (when (eq (peek-type parser) :immediate) (consume-token parser))
    (let ((expr (parse-expression parser)))
      (forbid-ahead parser '(:lparen)
                    (format nil "an I-form takes a bare expression; write ~A for a register mode"
                            (compose-mnemonic entry aux nil)))
      (make-operand :mode (if deferred 3 2) :idx 7 :expr expr))))

;;; Register masks: {R0, R3}, {R0..R6, PC, ST}, or a single register.

(defun mask-bit (name token)
  (let ((r (register-name name)))
    (cond ((eq r :pc) #o200)
          ((eq r :st) #o400)
          ((and (integerp r) (< r 7)) (ash 1 r))
          (t (signal-semantic-error token "~A cannot be in a register list" name)))))

(defun parse-mask (parser)
  (if (eq (peek-type parser) :lbrace)
      (let ((mask 0))
        (consume-token parser)
        (loop
          (let* ((token (expect parser :identifier "a register, PC or ST"))
                 (name (token-value token))
                 (dots (search ".." name)))
            (if dots
                (let ((from (register-name (subseq name 0 dots)))
                      (to (register-name (subseq name (+ dots 2)))))
                  (unless (and (integerp from) (integerp to) (<= from to 6))
                    (signal-semantic-error token "~A is not a range of registers" name))
                  (loop for r from from to to do (setf mask (logior mask (ash 1 r)))))
                (setf mask (logior mask (mask-bit name token)))))
          (when (eq (peek-type parser) :rbrace)
            (consume-token parser)
            (return mask))
          (expect parser :comma "a comma or }")))
      (let ((token (expect parser :identifier "a register list")))
        (mask-bit (token-value token) token))))

;;; Per-aux exceptions to the argument shape: the variants in the table's
;;; +reg-omitted+ ignore reg and are written with the operand alone.

(defun parse-instruction (parser token)
  "The statement after a mnemonic TOKEN, by the table entry's shape."
  (multiple-value-bind (opcode aux immediate) (parse-mnemonic (token-value token))
    (let* ((entry (instruction opcode))
           (insn (make-insn :entry entry :opcode opcode :aux aux :immediate immediate :reg 0)))
      ;; PXCT bits, target: the context bits are written first, as SPL's level is.
      (when (and (= opcode #o70) (string-equal (token-value token) "PXCT"))
        (setf (insn-aux insn) (parse-small-number parser 3 "PXCT's context bits"))
        (when (zerop (insn-aux insn))
          (signal-semantic-error (last-token parser) "PXCT takes context bits 1 to 3; 0 is XCT"))
        (expect parser :comma))
      (ecase (instruction-format entry)
        (:operand
         (let ((reg-rule (instruction-reg entry)))
           (cond ((member (cons opcode aux) +reg-omitted+ :test #'equal))
                 ((eq reg-rule :ignored))
                 ((eq reg-rule :mask)                          ; JFCL mask, target
                  (setf (insn-reg insn) (parse-small-number parser 7 "a flag mask"))
                  (expect parser :comma))
                 ((eq reg-rule :optional)                      ; SKIP, AOS, SOS, MOVNS: reg or none
                  (if (and (register-token-p (peek-token parser)) (eq (peek-type parser 1) :comma))
                      (progn (setf (insn-reg insn) (parse-register parser)) (expect parser :comma))
                      (setf (insn-reg insn) 7)))
                 (t
                  (let ((n (parse-register parser)))
                    (when (and (= n 7) (not (eq reg-rule :stack)))
                      (signal-semantic-error (last-token parser) "~A takes R0-R6" (token-value token)))
                    (when (and (= n 6) (eq reg-rule :pair))
                      (signal-semantic-error (last-token parser) "~A takes a pair; there is no R7 to pair R6 with" (token-value token)))
                    (setf (insn-reg insn) n))
                  (expect parser :comma)))
           (setf (insn-operand insn)
                 (if immediate
                     (parse-immediate-operand parser entry aux)
                     (parse-operand parser)))
           (when (and (instruction-target entry) (member (operand-mode (insn-operand insn)) '(0)))
             (signal-semantic-error token "~A takes an address; a register is not one" (token-value token)))
           (when (and (instruction-target entry)
                      (= (operand-mode (insn-operand insn)) 2) (= (operand-idx (insn-operand insn)) 7))
             (signal-semantic-error token "~A takes an address; an immediate is not one" (token-value token)))
           (when (and (eq (instruction-width entry) :pair)
                      (= (operand-mode (insn-operand insn)) 2) (= (operand-idx (insn-operand insn)) 7))
             (signal-semantic-error token "~A takes a pair; a pair has no immediate" (token-value token)))))
        (:mask
         (setf (insn-reg insn) (parse-register parser))
         (expect parser :comma)
         (setf (insn-mask insn) (parse-mask parser)))
        (:imm12
         (if (= opcode #o03)
             (setf (insn-target insn) (parse-expression parser))   ; JRST: an address
             (setf (insn-imm insn) (parse-expression parser))))    ; HALT n, TRAP n
        (:none
         (when (eq (instruction-aux entry) :level)                 ; SPL n
           (setf (insn-level insn) (parse-expression parser)))))
      insn)))

(defun parse-small-number (parser limit what)
  (let* ((token (position-token parser))
         (value (evaluate-expression (parse-expression parser)
                                     (lambda (name tok) (declare (ignore name))
                                       (signal-semantic-error tok "~A must be a number" what)))))
    (unless (<= 0 value limit)
      (signal-semantic-error token "~A is 0 to ~O" what limit))
    value))

;;; Aliases and macros, in front of the mnemonic lookup. Each is a fixed
;;; rewriting the doc names: POPJ and RTI are POPs, NOP is one word, SETZ
;;; and SETO are the memory forms in mode 0, and the four PDP-10 I/O verbs
;;; are MOVE and MOVEM on the device's block, CON on word 0 and DATA on
;;; word 1.

(defun alias-insn (opcode aux &key (reg 0) operand mask)
  (make-insn :entry (instruction opcode) :opcode opcode :aux aux :reg reg
             :operand operand :mask mask))

(defun parse-io-macro (parser opcode word)
  "CONI R, dev and kin: MOVE or MOVEM R, @#dev+WORD."
  (let ((reg (parse-register parser)))
    (expect parser :comma)
    (let ((device (parse-expression parser)))
      (alias-insn opcode 0 :reg reg
                  :operand (make-operand :mode 3 :idx 7
                                         :expr (if (zerop word)
                                                   device
                                                   `(:binary :plus ,device (:constant ,word))))))))

(defparameter +aliases+
  `(("POPJ"  . ,(lambda (parser) (alias-insn #o16 0 :reg (parse-register parser) :mask #o200)))
    ("RTI"   . ,(lambda (parser) (declare (ignore parser)) (alias-insn #o16 0 :reg 7 :mask #o600)))
    ("NOP"   . ,(lambda (parser) (declare (ignore parser))
                  (alias-insn #o07 0 :operand (make-operand :mode 1 :idx 0))))
    ("SETZ"  . ,(lambda (parser) (alias-insn #o11 1 :operand (make-operand :mode 0 :idx (parse-register parser)))))
    ("SETO"  . ,(lambda (parser) (alias-insn #o11 2 :operand (make-operand :mode 0 :idx (parse-register parser)))))
    ("CONI"  . ,(lambda (parser) (parse-io-macro parser #o10 0)))
    ("DATAI" . ,(lambda (parser) (parse-io-macro parser #o10 1)))
    ("CONO"  . ,(lambda (parser) (parse-io-macro parser #o11 0)))
    ("DATAO" . ,(lambda (parser) (parse-io-macro parser #o11 1)))))

(defun alias-p (token)
  (and (eq (token-type token) :identifier)
       (cdr (assoc (fold (token-value token)) +aliases+ :test #'string=))))

(defparameter +predefined-symbols+ '(("APR" . #o17760) ("PI" . #o17740))
  "The processor devices' blocks, for the I/O macros.")

;;; Pseudo-ops.

(defparameter +pseudo-ops+ '(".WORD" ".BYTE" ".BLKW" ".ASCII" ".ASCIZ" ".ASCIC" ".SIXBIT" ".NAME" ".STRICT"
                             ".SYMTAB" ".DEFINE" ".TERMIN" ".ORG" ".END" ".INCLUDE"))

(defun parse-expression-list (parser)
  (loop collect (parse-expression parser)
        while (eq (peek-type parser) :comma)
        do (consume-token parser)))

(defun parse-pseudo-op (parser token)
  "A data statement: kind :data with (op . items), sized here."
  (let ((op (fold (token-value token))))
    (cond
      ((member op '(".WORD" ".BYTE") :test #'string=)
       (let ((items (parse-expression-list parser)))
         (values (list op items)
                 (if (string= op ".WORD") (length items) (ceiling (length items) 2)))))
      ((string= op ".BLKW")
       (values (list op (parse-expression parser)) :evaluate))
      ((member op '(".ASCII" ".ASCIZ" ".ASCIC" ".SIXBIT" ".NAME") :test #'string=)
       (let* ((string-token (expect parser :string "a string"))
              (text (token-value string-token)))
         ;; .ASCIC's count is its first byte, 9 bits, as COUNT reads it.
         (when (and (string= op ".ASCIC") (> (length text) #o777))
           (signal-semantic-error string-token ".ASCIC takes at most 511 characters; the count is one byte"))
         ;; .NAME keeps the first six characters: a Forth header matches on
         ;; the length word and these two words, so 0BRANCH and 0BRANCX
         ;; differ only by what follows, as in FOURTH.
         (values (list op (if (string= op ".NAME") (subseq text 0 (min 6 (length text))) text))
                 (cond ((string= op ".ASCII") (ceiling (length text) 2))
                       ((string= op ".ASCIZ") (ceiling (1+ (length text)) 2))
                       ((string= op ".ASCIC") (ceiling (1+ (length text)) 2))
                       ((string= op ".NAME") 2)
                       (t (ceiling (length text) 3))))))
      ((string= op ".STRICT") (values (list op) 0))
      ;; .SYMTAB HK,END: the two names become labels at the start of the
      ;; equates and at the end of the table; the size is known only once
      ;; pass one has seen every symbol, so it starts at 0.
      ((string= op ".SYMTAB")
       (let ((half-killed (expect parser :identifier "a name for the equates' start")))
         (expect parser :comma)
         (values (list op half-killed (expect parser :identifier "a name for the table's end")) 0))))))

;;; Pass one: a line to a statement.

(defvar *assembly* nil "The assembly being built, for the bare-line guard.")

(defun pseudo-op-p (token)
  (and (eq (token-type token) :identifier)
       (member (fold (token-value token)) +pseudo-ops+ :test #'string=)))

(defun mnemonic-p (token)
  (and (eq (token-type token) :identifier)
       (parse-mnemonic (token-value token))))

(defun parse-statement (parser stmt)
  "Fill STMT's kind and data from the tokens of one line, up to but not
consuming the newline."
  ;; ' joins only inside a macro body; by the time a line is parsed, the
  ;; expansion has consumed every one that belonged there.
  (loop for i from 0
        for token = (peek-token parser i)
        while (and token (not (eq (token-type token) :newline)))
        when (eq (token-type token) :join)
          do (signal-syntax-error token "' joins names only inside a macro body"))
  (when (and (eq (peek-type parser) :identifier) (eq (peek-type parser 1) :colon))
    (setf (getf (stmt-data stmt) :label) (consume-token parser))
    (consume-token parser))
  (let ((token (peek-token parser)))
    (cond
      ((or (null token) (eq (token-type token) :newline))
       (setf (stmt-kind stmt) :empty))
      ;; NAME=Rn, a register name alone on the right, makes NAME a register
      ;; alias rather than a symbol: TOS=R3 and then PUSH DSP, TOS.
      ((and (eq (token-type token) :identifier) (eq (peek-type parser 1) :assign)
            (register-token-p (peek-token parser 2))
            (member (peek-type parser 3) '(:newline nil)))
       (consume-token parser) (consume-token parser)
       (let ((register (consume-token parser)))
         (when (assembly-strict *assembly*) (check-strict (token-value token) token))
         (define-register-alias (assembly-symbols *assembly*) (token-value token)
                                (register-name (token-value register)) token)
         (setf (stmt-kind stmt) :empty)))
      ((and (eq (token-type token) :identifier) (eq (peek-type parser 1) :assign))
       (consume-token parser) (consume-token parser)
       (setf (stmt-kind stmt) (if (string= (token-value token) ".") :origin :assign)
             (getf (stmt-data stmt) :name) token
             (getf (stmt-data stmt) :expr) (parse-expression parser)))
      ((directive-p token ".ORG")                          ; .ORG expr, the readable .=expr
       (consume-token parser)
       (setf (stmt-kind stmt) :origin
             (getf (stmt-data stmt) :expr) (parse-expression parser)))
      ((directive-p token ".END")                          ; .END [entry]: assembly stops here
       (consume-token parser)
       (setf (stmt-kind stmt) :end
             (getf (stmt-data stmt) :expr) (unless (member (peek-type parser) '(:newline nil))
                                             (parse-expression parser))))
      ((pseudo-op-p token)
       (consume-token parser)
       (multiple-value-bind (data size) (parse-pseudo-op parser token)
         (setf (stmt-kind stmt) (cond ((string= (first data) ".STRICT") :strict)
                                      ((string= (first data) ".SYMTAB") :symtab)
                                      (t :data))
               (getf (stmt-data stmt) :op) data
               (stmt-size stmt) size)))
      ((or (alias-p token) (mnemonic-p token))
       (consume-token parser)
       (let ((insn (if (alias-p token)
                       (funcall (alias-p token) parser)
                       (parse-instruction parser token))))
         (setf (stmt-kind stmt) :instruction
               (getf (stmt-data stmt) :insn) insn
               (stmt-size stmt) (case (instruction-format (insn-entry insn))
                                  (:operand (if (operand-extension-p (insn-operand insn)) 2 1))
                                  (t 1)))))
      ;; A bare line is a row of cells, MIDAS's rule: expressions separated
      ;; by whitespace or commas, each assembling a word, so a thread reads
      ;; one cell per line or several across. An operator always joins, so
      ;; XLIT -5 is one expression; write XLIT, -5 for two cells. The guard
      ;; keeps a mistyped mnemonic a mnemonic error: an unknown name
      ;; followed by a register, # or @ was meant as one.
      ((and (eq (token-type token) :identifier)
            (not (lookup (assembly-symbols *assembly*) (token-value token)))
            (let ((next (peek-token parser 1)))
              (and next (or (register-token-p next)
                            (member (token-type next) '(:immediate :deferred))))))
       (signal-syntax-error token (format nil "~A is not a mnemonic or directive" (token-value token))))
      ((member (token-type token) '(:identifier :number :string :lparen :lbracket :minus :plus))
       (let ((cells (loop collect (parse-expression parser)
                          when (eq (peek-type parser) :comma)   ; cells may be set off by commas
                            do (consume-token parser)
                          until (member (peek-type parser) '(:newline nil)))))
         (setf (stmt-kind stmt) :data
               (getf (stmt-data stmt) :op) (list ".WORD" cells)
               (stmt-size stmt) (length cells))))
      (t (signal-syntax-error token (format nil "unexpected ~A" (describe-type (token-type token)))
                              "a label, a mnemonic, a directive or a cell"))))
  (require-ahead parser '(:newline nil) "end of line")
  stmt)

;;; The passes.

(defun source-lines (source)
  "SOURCE's lines, as a vector."
  (with-input-from-string (in source)
    (coerce (loop for line = (read-line in nil) while line collect line) 'simple-vector)))

(defun source-line (lines file number)
  "Line NUMBER, from 1, of FILE in the table LINES, or nil."
  (let ((text (gethash file lines)))
    (and text (<= 1 number (length text)) (svref text (1- number)))))

(defun environment (assembly address)
  "The expression environment at ADDRESS: symbols and the location counter."
  (lambda (name token)
    (if (string= name ".")
        address
        (symbol-value* (assembly-symbols assembly) name token))))

(defun note-error (assembly condition)
  (push condition (assembly-errors assembly)))

(defmacro with-line-errors ((assembly stmt) &body body)
  "Run BODY; an assembly error is recorded against STMT's line and BODY abandoned."
  `(handler-case (progn ,@body)
     (assembly-error (e)
       (if (plusp (error-line e))
           (unless (error-file e)                      ; pass two's tokens carry no file
             (setf (slot-value e 'file) (stmt-file ,stmt)))
           (setf (slot-value e 'line) (stmt-line ,stmt)
                 (slot-value e 'file) (stmt-file ,stmt)))
       (note-error ,assembly e))))

(defun pass-one (assembly tokens lines)
  "Statements with sizes, addresses and labels, read from the token
stream a line at a time. A .DEFINE collects its body; a macro invocation
is spliced into the stream and read like any other lines. Assignments
whose expressions are already defined take their values now, so that .=
and .BLKW may use them."
  (let ((parser (make-parser tokens))
        (address 0)
        (statements '())
        (spliced nil)
        (*assembly* assembly)
        (*register-aliases* (assembly-register-aliases assembly)))
    (loop while (peek-token parser)
          do (let* ((first (peek-token parser))
                    (end (line-end parser))
                    (stmt (make-stmt :line (token-line first)
                                     :file (token-file first)
                                     :source (if (token-origin first)
                                                 (render-tokens (subseq (parser-tokens parser) (parser-index parser) end))
                                                 (or (source-line lines (token-file first) (token-line first)) ""))
                                     :address address)))
               (with-line-errors (assembly stmt)
                 (cond
                   ((definition-line-p parser)
                    (collect-definition assembly parser)
                    (setf (stmt-kind stmt) :empty))
                   ((invocation-line-p assembly parser)
                    (let ((label (and (eq (peek-type parser 1) :colon) (consume-token parser))))
                      (when label
                        (consume-token parser)
                        (when (assembly-strict assembly) (check-strict (token-value label) label))
                        (check-after-symtab assembly label)
                        (define-symbol (assembly-symbols assembly) (token-value label) address label))
                      (expand-invocation assembly parser)
                      (setf (stmt-kind stmt) :empty spliced t)))
                   (t
                    (parse-statement parser stmt)
                    (let ((label (getf (stmt-data stmt) :label)))
                      (when label
                        (when (assembly-strict assembly) (check-strict (token-value label) label))
                        (check-after-symtab assembly label)
                        (define-symbol (assembly-symbols assembly) (token-value label) address label)))
                    (case (stmt-kind stmt)
                      (:strict (setf (assembly-strict assembly) t))
                      (:symtab (begin-symtab assembly stmt address))
                      (:end (setf (parser-index parser) (length (parser-tokens parser))))   ; the rest is not read
                      (:origin (setf address (evaluate-expression (getf (stmt-data stmt) :expr)
                                                                  (environment assembly address))
                                     (stmt-address stmt) address))
                      (:assign (handler-case
                                   (define-assignment assembly stmt address)
                                 (semantic-error () nil)))                ; forward reference: pass two
                      (:data (when (eq (stmt-size stmt) :evaluate)
                               (setf (stmt-size stmt)
                                     (evaluate-expression (second (getf (stmt-data stmt) :op))
                                                          (environment assembly address)))))))))
               (when (eq (stmt-size stmt) :evaluate) (setf (stmt-size stmt) 0))
               (when (and (plusp (stmt-size stmt)) (assembly-symtab assembly))
                 (with-line-errors (assembly stmt)
                   (check-after-symtab assembly nil)))
               (incf address (stmt-size stmt))
               (push stmt statements)
               ;; Resync: skip to the end of the line whatever happened,
               ;; unless an expansion was just spliced in at the index, whose
               ;; first line is the next thing to read.
               (if spliced
                   (setf spliced nil)
                   (progn
                     (loop until (member (peek-type parser) '(:newline nil)) do (consume-token parser))
                     (when (eq (peek-type parser) :newline) (consume-token parser))))))
    (nreverse statements)))

(defun define-assignment (assembly stmt address)
  (let ((name (getf (stmt-data stmt) :name)))
    (when (assembly-strict assembly) (check-strict (token-value name) name))
    (define-symbol (assembly-symbols assembly) (token-value name)
                   (evaluate-expression (getf (stmt-data stmt) :expr) (environment assembly address))
                   name :assigned t)))

;;; .SYMTAB: DDT's symbol table, three words an entry, two SIXBIT words
;;; of the name then the value. Labels come first, sorted by value, so
;;; typeout can look for the nearest one below an address; equates, the
;;; symbols set by =, follow from the first name's address, sorted by
;;; name: DDT reads them on input and never prints them, which is ITS's
;;; half-killing done by place rather than by a flag. Left out: register
;;; aliases, which are not symbols, and the private names of macro
;;; expansions. Sized at the end of pass one, when every symbol exists;
;;; filled at the end of pass two, when every value is final. It must
;;; be the last thing in the image, since nothing placed after it could
;;; know its size.

(defun check-after-symtab (assembly label)
  "Refuse a word or a label after .SYMTAB; LABEL is the label's token, or
nil for a statement that places words."
  (when (assembly-symtab assembly)
    (signal-semantic-error label "nothing may follow .SYMTAB but assignments: it must end the image")))

(defun begin-symtab (assembly stmt address)
  (when (assembly-symtab assembly)
    (signal-semantic-error nil ".SYMTAB may appear once; the first is at line ~D"
                           (stmt-line (assembly-symtab assembly))))
  (destructuring-bind (half-killed end) (rest (getf (stmt-data stmt) :op))
    (dolist (token (list half-killed end))
      (when (assembly-strict assembly) (check-strict (token-value token) token))
      (define-symbol (assembly-symbols assembly) (token-value token) address token)))
  (setf (assembly-symtab assembly) stmt))

(defun symtab-name (name)
  "NAME as the table holds it: upper case, the first six characters."
  (subseq (fold name) 0 (min 6 (length name))))

(defun size-symtab (assembly)
  "Choose and order the table's entries, size the statement, and place
its two boundary labels. Labels are known now; an equate may still be
waiting on a forward reference, so equates are found by their = lines."
  (let* ((stmt (assembly-symtab assembly))
         (table (assembly-symbols assembly))
         (start (stmt-address stmt))
         ;; An equate set from a later symbol has no entry until pass two,
         ;; so equates are named here and looked up when the table is filled.
         (equate-names (remove-duplicates
                        (append (mapcar (lambda (pair) (fold (car pair))) +predefined-symbols+)
                                (loop for s in (assembly-statements assembly)
                                      when (eq (stmt-kind s) :assign)
                                        collect (fold (token-value (getf (stmt-data s) :name)))))
                        :test #'string= :from-end t))
         (private (lambda (name) (or (find #\$ name) (private-name-p name))))
         (label-entries (loop for entry being the hash-values of table
                              when (and (sym-token entry) (not (sym-assigned entry))
                                        (not (member (fold (sym-name entry)) equate-names :test #'string=))
                                        (not (funcall private (sym-name entry))))
                                collect entry))
         (equate-entries (remove-if private equate-names)))
    (destructuring-bind (half-killed end) (rest (getf (stmt-data stmt) :op))
      (setf (sym-value (lookup table (token-value half-killed))) (+ start (* 3 (length label-entries)))
            (sym-value (lookup table (token-value end))) (+ start (* 3 (+ (length label-entries) (length equate-entries))))))
    (setf label-entries (sort label-entries (lambda (a b) (or (< (sym-value a) (sym-value b))
                                                              (and (= (sym-value a) (sym-value b))
                                                                   (string< (fold (sym-name a)) (fold (sym-name b))))))))
    (setf equate-entries (sort equate-entries #'string<))
    (setf (stmt-size stmt) (* 3 (+ (length label-entries) (length equate-entries)))
          (assembly-symtab-entries assembly)
          (mapcar (lambda (name) (cons (symtab-name name) name))
                  (append (mapcar (lambda (entry) (fold (sym-name entry))) label-entries) equate-entries)))
    ;; Two names that agree in their first six characters cannot both be
    ;; found by DDT; say which, before the session rather than during it.
    (let ((seen (make-hash-table :test 'equal)))
      (loop for (name6 . name) in (assembly-symtab-entries assembly)
            for other = (gethash name6 seen)
            do (if other
                   (with-line-errors (assembly stmt)
                     (signal-semantic-error nil "~A and ~A are both ~A in DDT's six characters"
                                            other name name6))
                   (setf (gethash name6 seen) name))))))

(defun emit-symtab (assembly)
  (loop for (name6 . name) in (assembly-symtab-entries assembly)
        for entry = (lookup (assembly-symbols assembly) name)
        append (append (sixbit-words (format nil "~6A" name6))
                       (list (word-value (or (and entry (sym-value entry)) 0))))))

(defun pass-two (assembly)
  (dolist (stmt (assembly-statements assembly))
    (with-line-errors (assembly stmt)
      (case (stmt-kind stmt)
        (:assign (define-assignment assembly stmt (stmt-address stmt)))
        (:end (when (getf (stmt-data stmt) :expr)
                (setf (assembly-entry assembly)
                      (evaluate-expression (getf (stmt-data stmt) :expr)
                                           (environment assembly (stmt-address stmt))))))
        (:instruction (setf (stmt-words stmt) (emit-instruction assembly stmt)))
        (:data (setf (stmt-words stmt) (emit-data assembly stmt))))))
  (when (assembly-symtab assembly)
    (setf (stmt-words (assembly-symtab assembly)) (emit-symtab assembly)))
  (dolist (entry (undefined-symbols (assembly-symbols assembly)))
    (note-error assembly (make-condition 'semantic-error
                                         :line (token-line (sym-first-reference entry))
                                         :file (token-file (sym-first-reference entry))
                                         :column (token-column (sym-first-reference entry))
                                         :message (format nil "~A is undefined" (sym-name entry))))))

(defun word-value (value)
  (& value +word-mask+))

(defun emit-instruction (assembly stmt)
  (let* ((insn (getf (stmt-data stmt) :insn))
         (env (environment assembly (stmt-address stmt)))
         (next (+ (stmt-address stmt) (stmt-size stmt)))
         (word (logior (ash (insn-opcode insn) 12) (ash (insn-reg insn) 9))))
    (ecase (instruction-format (insn-entry insn))
      (:operand
       (let ((operand (insn-operand insn)))
         (setf word (logior word (ash (operand-mode operand) 6) (ash (operand-idx operand) 3) (insn-aux insn)))
         (if (operand-extension-p operand)
             (let ((value (evaluate-expression (operand-expr operand) env)))
               (list word (word-value (if (operand-relative operand) (- value next) value))))
             (list word))))
      (:mask (list (logior word (insn-mask insn))))
      (:imm12
       (if (insn-target insn)
           (let ((displacement (- (evaluate-expression (insn-target insn) env) next)))
             (unless (<= -2048 displacement 2047)
               (signal-semantic-error nil "JRST reaches 2048 back and 2047 forward; this is ~D" displacement))
             (list (logior word (logand displacement #o7777))))
           (let ((n (evaluate-expression (insn-imm insn) env)))
             (unless (<= 0 n #o7777)
               (signal-semantic-error nil "~A takes 0 to 7777" (instruction-name (insn-entry insn))))
             (list (logior word n)))))
      (:none
       (list (logior word (if (insn-level insn)
                              (let ((n (evaluate-expression (insn-level insn) env)))
                                (unless (<= 0 n 7) (signal-semantic-error nil "SPL takes a level 0 to 7"))
                                n)
                              0)))))))

(defun pack-bytes (bytes)
  "9-bit BYTES two to a word, high byte first, a short last word padded."
  (loop for (high low) on bytes by #'cddr
        collect (logior (ash high 9) (or low 0))))

(defun sixbit-words (text)
  "Three SIXBIT characters per word at 12, 6 and 0, space-padded."
  (let ((codes (map 'list (lambda (c) (- (char-code (char-upcase c)) #o40)) text)))
    (loop while codes
          collect (let ((a (or (pop codes) 0)) (b (or (pop codes) 0)) (c (or (pop codes) 0)))
                    (logior (ash a 12) (ash b 6) c)))))

(defun emit-data (assembly stmt)
  (destructuring-bind (op &rest args) (getf (stmt-data stmt) :op)
    (let ((env (environment assembly (stmt-address stmt))))
      (cond
        ((string= op ".WORD")
         (mapcar (lambda (e) (word-value (evaluate-expression e env))) (first args)))
        ((string= op ".BYTE")
         (pack-bytes (mapcar (lambda (e) (ldb (byte 9 0) (evaluate-expression e env))) (first args))))
        ((string= op ".BLKW")
         (make-list (stmt-size stmt) :initial-element 0))
        ((string= op ".ASCII")
         (pack-bytes (map 'list #'char-code (first args))))
        ((string= op ".ASCIZ")
         (pack-bytes (append (map 'list #'char-code (first args)) '(0))))
        ((string= op ".ASCIC")                                  ; the count byte, then the text
         (pack-bytes (cons (length (first args)) (map 'list #'char-code (first args)))))
        ((string= op ".SIXBIT")
         (sixbit-words (first args)))
        ((string= op ".NAME")                                   ; exactly two words, space-padded
         (sixbit-words (format nil "~6A" (first args))))))))

;;; .INCLUDE "file": the file's text in place of the line, as C's #include
;;; splices text. It is done on the token stream before pass one, so an
;;; included file's tokens keep their own file name and line numbers and
;;; an error inside it is reported against it. Macros, symbols and the
;;; location counter flow across the boundary as if the text were one.

(defconstant +include-depth+ 32)

(defun read-source (path)
  (with-open-file (in path)
    (let ((text (make-string (file-length in))))
      (subseq text 0 (read-sequence text in)))))

(defun with-final-newline (source)
  (if (and (plusp (length source)) (char/= (char source (1- (length source))) #\Newline))
      (concatenate 'string source (string #\Newline))
      source))

(defun include-line-p (tokens i)
  "Do the tokens at I begin a line .INCLUDE ...? A line begins at the
start or after a newline."
  (and (eq (token-type (svref tokens i)) :identifier)
       (string-equal (token-value (svref tokens i)) ".INCLUDE")
       (or (zerop i) (eq (token-type (svref tokens (1- i))) :newline))))

(defun splice-includes (assembly tokens lines &key file (depth 0))
  "TOKENS with every .INCLUDE line replaced by the named file's tokens,
recursively. LINES, a table from file name to its lines, gains each
file read, for the listing. A file that cannot be read, an operand that
is not a string, or nesting past the cap is an error at the directive
and the line is dropped."
  (loop with tokens = (coerce tokens 'simple-vector)   ; indexed below; a list would make this quadratic
        with count = (length tokens)
        with out = '()
        with i = 0
        while (< i count)
        do (let ((token (svref tokens i)))
             (if (not (include-line-p tokens i))
                 (progn (push token out) (incf i))
                 (let* ((name (and (< (1+ i) count) (svref tokens (1+ i))))
                        (end (or (position :newline tokens :key #'token-type :start i) count)))
                   (handler-case
                       (cond ((or (null name) (not (eq (token-type name) :string)))
                              (signal-syntax-error token ".INCLUDE takes a quoted file name" "a string"))
                             ((>= depth +include-depth+)
                              (signal-semantic-error token "includes nested deeper than ~D" +include-depth+))
                             (t
                              (let* ((path (namestring (merge-pathnames (token-value name)
                                                                        (if file (directory-namestring file) ""))))
                                     (source (handler-case (with-final-newline (read-source path))
                                               (file-error ()
                                                 (signal-semantic-error token "cannot open ~A" path))))
                                     (inner (splice-includes assembly (tokenize source :file path) lines
                                                             :file path :depth (1+ depth))))
                                (setf (gethash path lines) (source-lines source))
                                (dolist (tk inner) (push tk out)))))
                     (assembly-error (e) (note-error assembly e)))
                   (setf i end))))
        finally (return (nreverse out))))

(defun check-collisions (assembly)
  "A word placed where an earlier statement already placed one is an
error naming both lines. .ORG may move backward to fill a gap left on
purpose, as the slot block fills 40-77 below a ROM assembled from 100;
only landing on an occupied word is a mistake, and without this rule a
stray .ORG would overwrite a slot in silence."
  (let ((owner (make-hash-table)))
    (dolist (stmt (assembly-statements assembly))
      (loop for i from 0 below (length (stmt-words stmt))
            for address = (+ (stmt-address stmt) i)
            for earlier = (gethash address owner)
            do (if earlier
                   (progn
                     (note-error assembly
                                 (make-condition 'semantic-error :line (stmt-line stmt) :column 0
                                                 :file (stmt-file stmt)
                                                 :message (format nil "address ~O already holds a word placed at line ~D~@[ of ~A~]"
                                                                  address (stmt-line earlier)
                                                                  (and (not (equal (stmt-file earlier) (stmt-file stmt)))
                                                                       (or (stmt-file earlier) "the main file")))))
                     (return))                       ; one report per statement
                   (setf (gethash address owner) stmt))))))

(defun collect-words (assembly)
  "The image: from the lowest address to the highest, zero where nothing was placed."
  (check-collisions assembly)
  (let ((placed (loop for stmt in (assembly-statements assembly)
                      when (stmt-words stmt)
                        collect (cons (stmt-address stmt) (stmt-words stmt)))))
    (if (null placed)
        (setf (assembly-origin assembly) 0 (assembly-words assembly) #())
        (let* ((low (reduce #'min placed :key #'car))
               (high (reduce #'max placed :key (lambda (p) (+ (car p) (length (cdr p))))))
               (words (make-array (- high low) :initial-element 0)))
          (loop for (address . ws) in placed
                do (replace words ws :start1 (- address low)))
          (setf (assembly-origin assembly) low (assembly-words assembly) words))))
  (unless (assembly-entry assembly)
    (setf (assembly-entry assembly) (assembly-origin assembly))))

;;; A program image: a header, the text, the data. What a loader needs
;;; to place a program it has never seen, and what exec needs later.

(defparameter +program-magic+ "MAGICK" "Six characters, two words of SIXBIT, that begin every program image.")
(defconstant +program-header-words+ 11)
(defconstant +program-split+ 1 "Flag: text for the high segment, data for the low.")
(defconstant +program-absolute+ 2 "Flag: runs unrelocated and must be loaded at its load address.")

(defstruct program
  split absolute (stack 0)
  (text-origin 0) (text #()) (data-origin 0) (data #()) (bss 0))

(defun program-total (program)
  "Words of the low segment up to the top of the stack; in a single
image the text is in it."
  (+ (if (program-split program) 0 (length (program-text program)))
     (length (program-data program)) (program-bss program) (program-stack program)))

(defun program-header (assembly)
  (let ((program (assembly-program assembly)))
    (append (sixbit-words +program-magic+)
            (list (logior (if (program-split program) +program-split+ 0)
                          (if (program-absolute program) +program-absolute+ 0))
                  +program-header-words+
                  (length (program-text program))
                  (length (program-data program))
                  (program-bss program)
                  (program-total program)
                  (assembly-entry assembly)
                  (if (program-absolute program) (program-text-origin program) 0)
                  0))))                                ; words of symbol table: none yet

(defun words-between (assembly low high)
  "The words placed from LOW up to HIGH, zero where nothing was."
  (let ((words (make-array (- high low) :initial-element 0)))
    (dolist (stmt (assembly-statements assembly) words)
      (loop for word in (stmt-words stmt)
            for address from (stmt-address stmt)
            do (when (< (1- low) address high)
                 (setf (aref words (- address low)) word))))))

(defun lay-out-program (assembly explicit-entry)
  "Fill in the program's layout from the section marks; an error for a
word outside the three sections, a word in .BSS that is not zero, a
placeable image not at 0, or a size no segment holds."
  (let* ((program (assembly-program assembly))
         (table (assembly-symbols assembly))
         (text-end (sym-value (lookup table +text-end+)))
         (data-end (sym-value (lookup table +data-end+)))
         (bss-end (sym-value (lookup table +bss-end+)))
         (text-origin (if (program-split program) +split-text-origin+ (assembly-origin assembly)))
         (data-origin (if (program-split program) 0 text-end)))
    (flet ((complain (stmt control &rest arguments)
             (note-error assembly (make-condition 'semantic-error
                                                  :line (if stmt (stmt-line stmt) 0) :column 0
                                                  :file (and stmt (stmt-file stmt))
                                                  :message (apply #'format nil control arguments)))))
      (dolist (stmt (assembly-statements assembly))
        (when (stmt-words stmt)
          (let ((low (stmt-address stmt))
                (high (+ (stmt-address stmt) (length (stmt-words stmt)))))
            (cond ((or (<= text-origin low high text-end) (<= data-origin low high data-end)))
                  ((not (<= data-end low high bss-end))
                   (return (complain stmt "a program image holds .TEXT, .DATA and .BSS; ~O is in none of them" low)))
                  ((notevery #'zerop (stmt-words stmt))
                   (return (complain stmt ".BSS is not stored in a program image, so it holds only zeros")))))))
      (when (and (not (program-split program)) (not (program-absolute program)) (/= text-origin 0)
                 (< text-origin text-end))
        (complain nil "a placeable program begins at 0, not ~O" text-origin))
      (setf (program-text-origin program) text-origin
            (program-data-origin program) data-origin
            (program-text program) (words-between assembly text-origin (max text-origin text-end))
            (program-data program) (words-between assembly data-origin (max data-origin data-end))
            (program-bss program) (max 0 (- bss-end data-end)))
      (when (> (program-total program) #o400000)
        (complain nil "the low segment would be ~O words; a segment holds 400000" (program-total program)))
      (when (and (program-split program) (> (length (program-text program)) #o377777))
        (complain nil "the text is ~O words; the high segment holds 377777" (length (program-text program))))
      (unless explicit-entry
        (setf (assembly-entry assembly) text-origin)))))

(defun assemble-sources (sources &key strict program)
  "Assemble SOURCES, a list of (text . file), as one image; each is a
unit. PROGRAM, a plist of :split, :absolute and :stack, asks for a program
image. The result's errors list is empty on success."
  (let* ((assembly (make-assembly :strict strict))
         (lines (make-hash-table :test 'equal))
         (predefined (loop for (name . value) in +predefined-symbols+
                           do (define-symbol (assembly-symbols assembly) name value
                                             (make-token :type :identifier :value name :line 0)
                                             :assigned t)))
         (units (handler-case
                    (loop for (source . file) in sources
                          do (setf (gethash file lines) (source-lines source))
                          collect (splice-includes assembly (tokenize (with-final-newline source) :file file)
                                                   lines :file file))
                  (error (e)
                    (note-error assembly (make-condition 'syntax-error :line 0 :column 0
                                                                       :message (princ-to-string e)))
                    nil)))
         (tokens (and units (arrange-units units :program (and program (if (getf program :split) :split :single))))))
    (declare (ignore predefined))
    (when tokens
      (setf (assembly-statements assembly) (pass-one assembly tokens lines))
      (when (assembly-symtab assembly) (size-symtab assembly))
      (pass-two assembly)
      (let ((explicit-entry (assembly-entry assembly)))
        (collect-words assembly)
        (when program
          (setf (assembly-program assembly)
                (make-program :split (getf program :split) :absolute (getf program :absolute)
                              :stack (or (getf program :stack) 0)))
          (lay-out-program assembly explicit-entry))))
    (setf (assembly-errors assembly) (nreverse (assembly-errors assembly)))
    assembly))

(defun assemble-string (source &key strict file program)
  "Assemble SOURCE; the result's errors list is empty on success."
  (assemble-sources (list (cons source file)) :strict strict :program program))

(defun assemble-file (path &key strict program)
  (assemble-string (read-source path) :strict strict :file (namestring path) :program program))

(defun assemble-files (paths &key strict program)
  "Each of PATHS is a unit of one image."
  (if (rest paths)
      (assemble-sources (loop for path in paths collect (cons (read-source path) (namestring path)))
                        :strict strict :program program)
      (assemble-file (first paths) :strict strict :program program)))

;;; Output.

(defun image-words (assembly)
  "What the image file holds: the words from the origin up, or for a
program its header, text and data."
  (let ((program (assembly-program assembly)))
    (if program
        (concatenate 'vector (program-header assembly) (program-text program) (program-data program))
        (assembly-words assembly))))

(defun write-image (assembly path)
  "The assembled words in the dense layout, to PATH. The image begins at
the assembly's origin; the loader is told where. A program image says
where itself."
  (with-open-file (out path :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
    (write-sequence (pack-words (image-words assembly)) out))
  (assembly-origin assembly))

(defun write-listing (assembly &optional (stream *standard-output*))
  "Address, words and source for every statement, then the origin and
entry, enough to load and start the image by hand, then the errors."
  (dolist (stmt (assembly-statements assembly))
    (cond ((and (eq (stmt-kind stmt) :symtab) (stmt-words stmt))     ; one entry a line, named
           (format stream "~32T~A~%" (stmt-source stmt))
           (loop for entry in (assembly-symtab-entries assembly)
                 for address from (stmt-address stmt) by 3
                 for words on (stmt-words stmt) by #'cdddr
                 do (format stream "~6,'0O  ~{~6,'0O~^ ~}~32T~A~%" address (subseq words 0 3) (car entry))))
          ((stmt-words stmt)
           (format stream "~6,'0O  ~{~6,'0O~^ ~}~32T~A~%" (stmt-address stmt) (stmt-words stmt) (stmt-source stmt)))
          (t (format stream "~32T~A~%" (stmt-source stmt)))))
  (format stream "~%origin ~6,'0O  entry ~6,'0O  ~D words~%"
          (assembly-origin assembly) (assembly-entry assembly) (length (assembly-words assembly)))
  (dolist (error (assembly-errors assembly))
    (format stream "~A~%" error)))

;;; Sizes. The image's length spans any gap between origins, so it says
;;; little about how much code there is. These count the words placed.

(defconstant +size-block+ #o10000 "The block the size report counts against: 4K words.")

(defun assembly-file-sizes (assembly)
  "A list of (file words low high), one for each source file that placed
words, in the order the assembler reached them; low and high are the
lowest and highest addresses it placed, with any gaps between."
  (let ((sizes '()))
    (dolist (stmt (assembly-statements assembly) (nreverse sizes))
      (let ((count (length (stmt-words stmt))))
        (when (plusp count)
          (let ((low (stmt-address stmt))
                (high (+ (stmt-address stmt) count -1))
                (size (assoc (stmt-file stmt) sizes :test #'equal)))
            (if size
                (setf (second size) (+ (second size) count)
                      (third size) (min (third size) low)
                      (fourth size) (max (fourth size) high))
                (push (list (stmt-file stmt) count low high) sizes))))))))

(defun assembly-block-sizes (assembly)
  "A list of (start words), one for each 4K block holding placed words,
lowest first. A statement that crosses a boundary counts in both blocks."
  (let ((counts (make-hash-table)))
    (dolist (stmt (assembly-statements assembly))
      (loop for address from (stmt-address stmt)
            repeat (length (stmt-words stmt))
            do (let ((start (* +size-block+ (floor address +size-block+))))
                 (incf (gethash start counts 0)))))
    (sort (loop for start being the hash-keys of counts using (hash-value words)
                collect (list start words))
          #'< :key #'first)))

(defun write-sizes (assembly &optional (stream *standard-output*))
  "Words placed by each source file and in each 4K block. An assembly of
one file in one block has nothing to add to its total, so it prints nothing."
  (let ((files (assembly-file-sizes assembly))
        (blocks (assembly-block-sizes assembly)))
    (when (or (rest files) (rest blocks))
      (loop for (file words low high) in files
            do (format stream "  ~24A ~5D words  ~6,'0O-~6,'0O~%" (or file "(main)") words low high))
      (loop for (start words) in blocks
            do (format stream "  block ~6,'0O-~6,'0O     ~5D words  ~D free~%"
                       start (+ start +size-block+ -1) words (- +size-block+ words))))))
