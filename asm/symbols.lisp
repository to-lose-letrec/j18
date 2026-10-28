;;;; asm/symbols.lisp -- the symbol table: one flat namespace, names
;;;; folded to upper case at lookup, forward references as placeholders
;;;; that remember where they were first used.
;;;; Source of truth: doc/instruction-set.md "Assembler symbols".
;;;; In cl-compiler's shape (add-label / resolve-label), minus its scopes.

(in-package #:j18/asm)

(defstruct (symbol-entry (:conc-name sym-))
  name                  ; as first written
  value                 ; nil until defined
  token                 ; the defining token; nil for a placeholder
  first-reference       ; the token of the first use, for "undefined" reports
  assigned)             ; defined by =, so = may redefine it; a label may not

(defparameter +register-names+
  '(("R0" . 0) ("R1" . 1) ("R2" . 2) ("R3" . 3) ("R4" . 4) ("R5" . 5) ("R6" . 6)
    ("R7" . 7) ("ISP" . 7) ("PC" . :pc) ("ST" . :st))
  "Reserved: never symbols. R7 spells reg code 7 where it means no register,
ISP where it names the interrupt stack pointer; PC and ST are mask names.")

(defun fold (name) (string-upcase name))

(defvar *register-aliases* nil
  "Names assigned a register, TOS=R3, bound to the assembly's table while
it is read. An alias is a register everywhere the register's own name is:
operands, (Rn) modes, masks. It is never a symbol with a value, since a
value in an operand would mean an address.")

(defun register-name (name)
  "The register NAME denotes, 0-7, :pc or :st, or nil; an alias answers
for the register it was assigned."
  (or (cdr (assoc (fold name) +register-names+ :test #'string=))
      (and *register-aliases* (gethash (fold name) *register-aliases*))))

(defun define-register-alias (table name register token)
  "NAME denotes REGISTER from here on, as MACRO-11's R0=%0 did. A name
already in use as a symbol is refused; an alias may be reassigned, like
any = symbol."
  (when (lookup table name)
    (signal-semantic-error token "~A is already defined as a symbol" name))
  (unless (integerp register)
    (signal-semantic-error token "~A is not a register that can be renamed" name))
  (setf (gethash (fold name) *register-aliases*) register))

(defun make-symbol-table () (make-hash-table :test 'equal))

(defun lookup (table name)
  (gethash (fold name) table))

(defun define-symbol (table name value token &key assigned)
  "Define NAME. Reserved names and a second definition of a label are
errors, citing the first definition; a name set by = may be set again by =."
  (when (register-name name)
    (signal-semantic-error token "~A is a register name" name))
  (let ((entry (lookup table name)))
    (cond ((null entry)
           (setf (gethash (fold name) table)
                 (make-symbol-entry :name name :value value :token token :assigned assigned)))
          ((null (sym-token entry))              ; a placeholder from a forward reference
           (setf (sym-value entry) value (sym-token entry) token (sym-assigned entry) assigned)
           entry)
          ((and assigned (sym-assigned entry))
           (setf (sym-value entry) value (sym-token entry) token)
           entry)
          (t (signal-semantic-error token "~A is already defined at line ~D"
                                    name (token-line (sym-token entry)))))))

(defun resolve-symbol (table name token)
  "The entry for NAME, created as a placeholder on first reference."
  (or (lookup table name)
      (setf (gethash (fold name) table)
            (make-symbol-entry :name name :first-reference token))))

(defun symbol-value* (table name token)
  "NAME's value, or a semantic error at TOKEN if it has none yet."
  (let ((entry (resolve-symbol table name token)))
    (or (sym-value entry)
        (signal-semantic-error token "~A is undefined" name))))

(defun undefined-symbols (table)
  (loop for entry being the hash-values of table
        when (null (sym-token entry)) collect entry))

;;; Strict mode: the ROM build's rule, at most six characters from the
;;; SIXBIT set, an error rather than a truncation. Every character the
;;; lexer admits in an identifier folds into SIXBIT (040-137), so length
;;; is the whole check.

(defun check-strict (name token)
  (when (> (length name) 6)
    (signal-semantic-error token "~A is ~D characters; strict mode allows six" name (length name))))
