;;;; isa/table.lisp -- the instruction table: one entry per opcode, shared by
;;;; the emulator, the assembler and the disassembler.
;;;; Source of truth: doc/instruction-set.md, the map and every class entry.
;;;; Semantics are not here: the emulator attaches an executor per opcode.

(in-package #:j18/isa)

(defstruct (instruction (:constructor %make-instruction))
  "What the three consumers need to know about an opcode, short of what it does.
FORMAT: :operand (mode, idx, aux), :mask (PUSH, POP), :imm12 (HALT, TRAP,
JRST) or :none (WAIT, SPL).
WIDTH: :word, :byte or :pair, what the operand evaluator forms.
TARGET: the operand is an address (jump, call, BLT, XCT): mode 0 and
immediate trap.
REG: :register R0-R6; :stack 7 is ISP; :optional 7 is no register; :pair
Rn with Rn+1, 6 traps; :mask the flag mask (JFCL); :ignored.
AUX: how the three low bits are read. :variant selects a named variant
of the instruction, one of NAMES;
:condition is the skip/jump condition; :flags, :level and :context are
JFCL, SPL and XCT; :none means reserved, must be zero.
NAMES: for :variant, a vector of eight mnemonics, nil where reserved.
IMMEDIATE: how the mode 27 form is spelled. nil: no I form (stores,
targets, pairs). :append: NAME + I before the condition (ADDI, ADDIL,
SKIPIE; MOVEI, ANDI for variant groups). A string: the PDP-10 stem that
replaces NAME (CAI for CAM, TRN for TDN).
SUFFIX: letters after the condition (U for CAMU)."
  opcode name format width target reg aux names immediate suffix)

(defparameter *instructions* (make-array 64 :initial-element nil)
  "Indexed by opcode. Nil is unassigned and traps.")

(defmacro define-instruction (opcode name &key (format :operand) (width :word)
                                              target (reg :register) (aux :none)
                                              names immediate suffix)
  `(setf (aref *instructions* ,opcode)
         (%make-instruction :opcode ,opcode :name ,name :format ,format :width ,width
                            :target ,target :reg ,reg :aux ,aux
                            :names ,(when names `(vector ,@names))
                            :immediate ,immediate :suffix ,suffix)))

(defun instruction (opcode)
  "The entry for OPCODE, or nil for an unassigned one."
  (aref *instructions* opcode))

;;; 0x: control.
(define-instruction #o00 "ILLEGAL" :format :none :reg :ignored)
(define-instruction #o01 "HALT"  :format :imm12 :reg :ignored)
(define-instruction #o02 "TRAP"  :format :imm12 :reg :ignored)
(define-instruction #o03 "JRST"  :format :imm12 :reg :ignored)
(define-instruction #o04 "JFCL"  :target t :reg :mask :aux :flags)
(define-instruction #o05 "JSP"   :target t)
(define-instruction #o06 "PUSHJ" :target t :reg :stack)
(define-instruction #o07 "JUMP"  :target t :aux :condition)

;;; 1x: move. Even toward registers, odd toward memory.
(define-instruction #o10 "MOVE"  :aux :variant :immediate :append
  :names ("MOVE" "MOVN" "MOVM" "SWAB" "EXCH" "MOVEA" nil nil))
(define-instruction #o11 "MOVEM" :reg :optional :aux :variant   ; MOVNS admits reg 7
  :names ("MOVEM" "SETZM" "SETOM" "MOVNS" nil nil nil nil))
(define-instruction #o12 "LDB"   :width :byte :aux :variant :immediate :append
  :names ("LDB" "LDB8" "LDBS" "LDB8S" "LDBN" "LDB8N" "LDBSN" "LDB8SN"))
(define-instruction #o13 "STB"   :width :byte :aux :variant
  :names ("STB" "STB8" nil nil nil nil nil nil))
(define-instruction #o14 "EXT"   :reg :pair :aux :variant :immediate :append
  :names ("EXT" "EXTS" "EXTN" "EXTSN" nil nil nil nil))
(define-instruction #o15 "DEP"   :reg :pair :immediate :append)
(define-instruction #o16 "POP"   :format :mask :reg :stack)
(define-instruction #o17 "PUSH"  :format :mask :reg :stack)

;;; 2x: arithmetic.
(define-instruction #o20 "ADD" :aux :condition :immediate :append)
(define-instruction #o21 "SUB" :aux :condition :immediate :append)
(define-instruction #o22 "ADC" :aux :condition :immediate :append)
(define-instruction #o23 "SBC" :aux :condition :immediate :append)
(define-instruction #o24 "MUL" :reg :register :aux :variant :immediate :append   ; IMUL admits reg 6
  :names ("MUL" "IMUL" "MULU" nil nil nil nil nil))
(define-instruction #o25 "DIV" :reg :pair :aux :variant :immediate :append
  :names ("DIV" "IDIV" "DIVU" "IDIVU" nil nil nil nil))
(define-instruction #o26 "AND" :aux :variant :immediate :append
  :names ("AND" "IOR" "XOR" "EQV" "ANDCM" "ORCM" "SETCM" nil))
(define-instruction #o27 "LSH" :aux :variant :immediate :append
  :names ("LSH" "ASH" "ROT" "LSHC" "ASHC" "ROTC" nil nil))

;;; 3x: test, skip and jump.
(define-instruction #o30 "CAM"  :aux :condition :immediate "CAI")
(define-instruction #o31 "CAM"  :aux :condition :immediate "CAI" :suffix "U")
(define-instruction #o32 "SKIP" :reg :optional :aux :condition :immediate :append)
(define-instruction #o33 "TDN"  :aux :condition :immediate "TRN")
(define-instruction #o34 "AOS"  :reg :optional :aux :condition)
(define-instruction #o35 "SOS"  :reg :optional :aux :condition)
(define-instruction #o36 "AOJ"  :target t :aux :condition)
(define-instruction #o37 "SOJ"  :target t :aux :condition)

;;; 4x: pairs and blocks. No immediates: a two-word immediate would be a
;;; three-word instruction.
(define-instruction #o40 "DMOVE"  :width :pair :reg :pair :aux :variant
  :names ("DMOVE" "DMOVN" nil nil nil nil nil nil))
(define-instruction #o41 "DMOVEM" :width :pair :reg :pair)
(define-instruction #o42 "BLT"    :target t :reg :pair :aux :variant
  :names ("BLT" "BLTB" nil nil nil nil nil nil))
(define-instruction #o43 "DADD"   :width :pair :reg :pair :aux :condition)
(define-instruction #o44 "DSUB"   :width :pair :reg :pair :aux :condition)
(define-instruction #o45 "DMUL"   :width :pair :reg :pair)
(define-instruction #o46 "DDIV"   :width :pair :reg :pair :aux :variant
  :names ("DDIV" "DMOD" "DDIVU" "DMODU" nil nil nil nil))
;; 47 held for CMPB.

;;; 5x: memory twins of 2x.
(define-instruction #o50 "ADDM" :aux :condition)
(define-instruction #o51 "SUBM" :aux :condition)
(define-instruction #o52 "ANDM" :aux :variant
  :names ("ANDM" "IORM" "XORM" "EQVM" "ANDCAM" "ORCAM" "SETCAM" nil))

;;; 6x: test and modify.
(define-instruction #o60 "TDZ" :aux :condition :immediate "TRZ")
(define-instruction #o61 "TDO" :aux :condition :immediate "TRO")
(define-instruction #o62 "TDC" :aux :condition :immediate "TRC")

;;; 7x: system.
(define-instruction #o70 "XCT"  :target t :reg :ignored :aux :context)
(define-instruction #o71 "WAIT" :format :none :reg :ignored)
(define-instruction #o72 "SPL"  :format :none :reg :ignored :aux :level)

;;; Mnemonics. One composer serves the disassembler, and the parser is its
;;; inverse, built by enumerating every spelling the composer can produce.

(defparameter +condition-letters+ #("" "E" "L" "LE" "A" "N" "GE" "G")
  "The suffix for each condition code; never is the bare name, always is A.")

(defparameter +rejected-spellings+ '("EXCHI" "MOVEAI")
  "I-forms the rule would spell for instructions that always trap: EXCH on
an immediate by the store rule, MOVEA because an immediate has no address.
The assembler rejects them by name and the disassembler never prints them.")

(defun compose-mnemonic (entry aux immediate)
  "The spelling of ENTRY with AUX, as an immediate form if IMMEDIATE.
Nil when AUX is reserved, when the immediate form does not exist, or when
the spelling is one of +rejected-spellings+."
  (let ((spelling (and (or (not immediate) (instruction-immediate entry))
                       (spell-mnemonic entry aux immediate))))
    (unless (member spelling +rejected-spellings+ :test #'equal)
      spelling)))

(defun spell-mnemonic (entry aux immediate)
  "The spelling the naming rule gives, before the reject list is consulted."
  (let ((name (instruction-name entry))
        (rule (instruction-immediate entry)))
    (ecase (instruction-aux entry)
      (:variant
       (let ((f (aref (instruction-names entry) aux)))
         (and f (if immediate (concatenate 'string f "I") f))))
      (:condition
       (let ((cond (aref +condition-letters+ aux))
             (suffix (or (instruction-suffix entry) "")))
         (cond ((not immediate) (concatenate 'string name cond suffix))
               ((stringp rule)   (concatenate 'string rule cond suffix))
               (t                (concatenate 'string name "I" cond suffix)))))
      ;; The rest carry aux in an operand, not in the name: JFCL's mask is
      ;; reg, SPL's level and PXCT's context bits are written after the name.
      (:context (if (zerop aux) name "PXCT"))
      (:level name)
      ((:flags :none)
       (and (zerop aux)
            (if immediate (concatenate 'string name "I") name))))))

(defparameter *mnemonics* (make-hash-table :test 'equal)
  "Spelling -> (opcode aux immediate-p). Built from the table at load time.")

(defun build-mnemonics ()
  (clrhash *mnemonics*)
  (loop for entry across *instructions*
        when entry
          do (dotimes (aux 8)
               (dolist (immediate '(nil t))
                 (let ((spelling (compose-mnemonic entry aux immediate)))
                   (when (and spelling (not (gethash spelling *mnemonics*)))
                     (setf (gethash spelling *mnemonics*)
                           (list (instruction-opcode entry) aux immediate)))))))
  ;; No two spellings collide: CAMU's forms all carry the U, so CAME and
  ;; CAMEU are different spellings of the same test, as the doc allows.
  *mnemonics*)

(defun parse-mnemonic (spelling)
  "Opcode, aux and immediate-p for a SPELLING, or nil. Aux is meaningful
only where the name spells it, :variant and :condition; SPL's level and
PXCT's bits come from the operand the assembler reads after the name."
  (values-list (or (gethash (string-upcase spelling) *mnemonics*) '(nil nil nil))))

(defun word-mnemonic (word)
  "The spelling of the instruction whose first word is WORD, as the
disassembler prints it: never an I-form, since the immediate is written
as # in the operand, the canonical form the I-forms abbreviate. Mask and
12-bit forms are their bare names; a reserved aux, an unassigned opcode,
and an immediate the assembler refuses, on a target or a pair, are nil."
  (let ((entry (instruction (ldb +opcode-field+ word))))
    (when entry
      (case (instruction-format entry)
        (:operand
         (unless (and (= 2 (ldb +mode-field+ word))
                      (= 7 (ldb +idx-field+ word))
                      (or (instruction-target entry) (eq (instruction-width entry) :pair)))
           (compose-mnemonic entry (ldb +aux-field+ word) nil)))
        (t (compose-mnemonic entry (if (eq (instruction-aux entry) :level)
                                       (ldb +aux-field+ word)
                                       0)
                             nil))))))

(build-mnemonics)

;;; A listing a person can check against the reference tab.

(defun write-mnemonic-table (&optional (stream *standard-output*))
  "Write every legal spelling as three Markdown tables: the opcodes with one
spelling, the variant groups by aux, and the condition families by
condition. Each cell is the plain form and, after a slash, the immediate
form where one exists."
  (flet ((cell (entry aux)
           (let ((plain (compose-mnemonic entry aux nil))
                 (imm   (compose-mnemonic entry aux t)))
             (cond ((null plain) "")
                   (imm (format nil "~A / ~A" plain imm))
                   (t plain))))
         (entries (kinds)
           (loop for e across *instructions*
                 when (and e (member (instruction-aux e) kinds)) collect e)))
    (format stream "# J18 mnemonics~%~%Generated from isa/table.lisp by ~
                    `write-mnemonic-table`; do not edit. A cell reads plain / immediate.~%~%")
    (format stream "## One spelling~%~%| Op | Spelling | Format | Reg | Aux |~%| --- | --- | --- | --- | --- |~%")
    (dolist (e (entries '(:none :flags :level :context)))
      (format stream "| ~2,'0O | ~A | ~(~A~) | ~(~A~) | ~A |~%"
              (instruction-opcode e)
              (if (eq (instruction-aux e) :context) "XCT, PXCT when aux is nonzero" (cell e 0))
              (instruction-format e) (instruction-reg e)
              (ecase (instruction-aux e)
                (:none "reserved, zero") (:flags "reserved, zero; reg is the flag mask")
                (:level "the level") (:context "context bits: 1 reads, 2 writes"))))
    (format stream "~%## Variant groups, by aux~%~%| Op | Reg | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |~%| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |~%")
    (dolist (e (entries '(:variant)))
      (format stream "| ~2,'0O | ~(~A~) |~{ ~A |~}~%"
              (instruction-opcode e) (instruction-reg e)
              (loop for aux below 8 collect (cell e aux))))
    (format stream "~%## Condition families, by condition~%~%| Op | Reg | never | E | L | LE | A | N | GE | G |~%| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |~%")
    (dolist (e (entries '(:condition)))
      (format stream "| ~2,'0O | ~(~A~) |~{ ~A |~}~%"
              (instruction-opcode e) (instruction-reg e)
              (loop for aux below 8 collect (cell e aux))))
    (format stream "~%~D spellings in all.~%" (hash-table-count *mnemonics*))))
