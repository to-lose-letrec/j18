;;;; isa/ddt-tables.lisp -- DDT's instruction tables, written as assembler
;;;; source from the instruction table, so the ROM's typeout cannot drift
;;;; from the assembler and the Lisp disassembler.
;;;; Source of truth: isa/table.lisp; the layout is documented in the
;;;; header this file writes, and in doc/design.md under DDT.

(in-package #:j18/isa)

;;; One descriptor word per opcode:
;;;
;;;   17-15  format    0 operand, 1 mask, 2 12-bit number (HALT, TRAP),
;;;                    3 12-bit target (JRST), 4 none
;;;   14-12  aux kind  0 variant, 1 condition, 2 condition then U,
;;;                    3 context (XCT/PXCT), 4 level (SPL), 5 plain,
;;;                    7 not an instruction
;;;   11-10  reg rule  0 print it, 1 omit it when 7, 2 never, 3 as a number
;;;    9-8   imm rule  0 no I form, 1 name then I, 2 the stem in the next slot
;;;    7-0   slot      the first name, at OPNAME + 2*slot
;;;
;;; Each field is an index, so DDT dispatches on it through a small table
;;; rather than comparing. A name slot is two SIXBIT words, space-padded;
;;; a reserved variant is a slot of zeros. Slots 0-7 are the condition
;;; letters, indexed by aux. Opcode 0 is not an instruction here: a word
;;; below 10000 is far likelier data than ILLEGAL, and prints as a number.
;;; Only the operand format has an aux field; elsewhere the low bits are a
;;; mask or a number, so aux counts as 0 except as SPL's level.

(defparameter +ddt-formats+ '(:operand 0 :mask 1 :number 2 :target 3 :none 4))
(defparameter +ddt-aux-kinds+ '(:variant 0 :condition 1 :condition-u 2 :context 3 :level 4 :plain 5 :none 7))
(defparameter +ddt-reg-rules+ '(:register 0 :pair 0 :stack 0 :optional 1 :ignored 2 :mask 3))

(defun ddt-format (entry)
  (let ((format (instruction-format entry)))
    (cond ((not (eq format :imm12)) format)
          ((= (instruction-opcode entry) #o03) :target)
          (t :number))))

(defun ddt-aux-kind (entry)
  (case (instruction-aux entry)
    (:variant :variant)
    (:condition (if (instruction-suffix entry) :condition-u :condition))
    (:context :context)
    (:level :level)
    (t :plain)))

(defun ddt-imm-rule (entry)
  (let ((rule (instruction-immediate entry)))
    (cond ((null rule) 0) ((stringp rule) 2) (t 1))))

(defun ddt-names (entry)
  "The run of names ENTRY's slot begins: eight for a variant group, the
name and its stem for a stemmed condition, XCT then PXCT, else the name."
  (ecase (ddt-aux-kind entry)
    (:variant (coerce (instruction-names entry) 'list))
    ((:condition :condition-u)
     (if (stringp (instruction-immediate entry))
         (list (instruction-name entry) (instruction-immediate entry))
         (list (instruction-name entry))))
    (:context (list (instruction-name entry) "PXCT"))
    ((:level :plain) (list (instruction-name entry)))))

(defun ddt-opcode-entry (opcode)
  "OPCODE's entry as DDT sees it: nil for opcode 0 and the unassigned."
  (and (plusp opcode) (instruction opcode)))

(defun ddt-name-pool ()
  "The name slots, condition letters first, and each opcode's first slot.
A run already in the pool is shared, as CAM's and CAMU's are."
  (let ((pool (coerce +condition-letters+ 'list))
        (slots (make-array 64 :initial-element 0)))
    (dotimes (opcode 64)
      (let ((entry (ddt-opcode-entry opcode)))
        (when entry
          (let* ((run (ddt-names entry))
                 (at (search run pool :test #'equal)))
            (unless at
              (setf at (length pool) pool (append pool run)))
            (setf (aref slots opcode) at)))))
    (when (> (length pool) 256)
      (error "~D name slots; the descriptor's slot field holds 256" (length pool)))
    (dolist (name pool)
      (when (and name (> (length name) 6))
        (error "~A has more than six characters, which a slot cannot hold" name)))
    (values pool slots)))

(defun ddt-descriptor (opcode slot)
  (let ((entry (ddt-opcode-entry opcode)))
    (if (null entry)
        (ash (getf +ddt-aux-kinds+ :none) 12)
        (logior (ash (getf +ddt-formats+ (ddt-format entry)) 15)
                (ash (getf +ddt-aux-kinds+ (ddt-aux-kind entry)) 12)
                (ash (getf +ddt-reg-rules+ (instruction-reg entry)) 10)
                (ash (ddt-imm-rule entry) 8)
                slot))))

(defun ddt-rejected-immediates ()
  "Opcode*8+aux of each I-form the naming rule spells but the ISA refuses."
  (loop for entry across *instructions*
        when entry
          append (loop for aux below 8
                       when (member (spell-mnemonic entry aux t) +rejected-spellings+ :test #'equal)
                         collect (+ (* 8 (instruction-opcode entry)) aux))))

(defun write-ddt-tables (&optional (stream *standard-output*))
  "rom/ddtops.s: the descriptors, the name slots and the two exception
lists, as assembler source for DDT to include."
  (multiple-value-bind (pool slots) (ddt-name-pool)
    (format stream "; rom/ddtops.s -- DDT's instruction tables, generated from isa/table.lisp
; by isa/ddt-tables.lisp. Do not edit: change the instruction table and
; regenerate with bin/j18ops, and the test suite checks that this file
; is current.
;
; OPDESC, one word per opcode, each field an index:
;   17-15  format    0 operand, 1 mask, 2 12-bit number (HALT, TRAP),
;                    3 12-bit target (JRST), 4 none
;   14-12  aux kind  0 variant, 1 condition, 2 condition then U,
;                    3 context (XCT/PXCT), 4 level (SPL), 5 plain,
;                    7 not an instruction
;   11-10  reg rule  0 print it, 1 omit it when 7, 2 never, 3 as a number
;    9-8   imm rule  0 no I form, 1 name then I, 2 the stem in the next slot
;    7-0   slot      the first name, at OPNAME + 2*slot
;
; A variant's name is slot + aux; a reserved variant is a slot of zeros.
; Slots 0-7 are the condition letters, by aux, at OPCOND. Opcode 0 is
; not an instruction here: a word below 10000 prints as a number. Only
; the operand format has an aux field: in the others the low bits are a
; mask or a number, so aux counts as 0 there, except as SPL's level, and
; nothing outside the operand format is an immediate.
; Each OPDESC word is a recipe for spelling its opcode's instructions,
; not an instruction: the instruction word supplies aux, mode, index and
; register, and the descriptor says how to spell them. ADD's, 010472,
; splits as format 0 (operand), aux kind 1 (condition), reg rule 0
; (print), imm rule 1 (name then I) and slot 072 (ADD). So the words
; 201270 000005, ADD with aux 0 and the immediate specifier, spell ADD,
; then I, then the letters in condition slot 0 (none), the register,
; and the immediate bare, since the name carries its I: ADDI R1, 5.
; OPNORG lists opcode*8+aux where the register is not written (JUMPA,
; SETZM, SETOM); OPNOIM where the immediate form is refused (EXCHI,
; MOVEAI). Each ends in a zero word.

OPDESC:~%")
    (dotimes (opcode 64)
      (let ((entry (ddt-opcode-entry opcode)))
        (format stream "	~6,'0O	; ~2,'0O ~A~%"
                (ddt-descriptor opcode (aref slots opcode))
                opcode (if entry (instruction-name entry) "-"))))
    (format stream "~%OPCOND=OPNAME~%OPNAME:~%")
    (loop for name in pool
          for slot from 0
          do (format stream "	.NAME ~S	; ~3,'0O~%" (or name "") slot))
    (format stream "~%OPNORG:~%")
    (dolist (pair +reg-omitted+)
      (format stream "	~O~%" (+ (* 8 (car pair)) (cdr pair))))
    (format stream "	0~%~%OPNOIM:~%")
    (dolist (code (ddt-rejected-immediates))
      (format stream "	~O~%" code))
    (format stream "	0~%")))

(defun write-ddt-tables-file (path)
  (with-open-file (out path :direction :output :if-exists :supersede)
    (write-ddt-tables out))
  path)
