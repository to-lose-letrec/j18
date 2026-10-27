;;;; isa/format.lisp -- instruction formats and the length function.
;;;; Source of truth: doc/instruction-set.md "Conventions" and the map.

(in-package #:j18/isa)

(defun opcode-format (opcode)
  "How the twelve bits after reg are read, from the table: :operand (mode,
idx, aux), :mask (PUSH, POP), :imm12 (HALT, TRAP, JRST) or :none (WAIT,
SPL). An unassigned opcode counts as :operand; it traps before it matters."
  (let ((entry (instruction opcode)))
    (if entry (instruction-format entry) :operand)))

(defun instruction-length (word)
  "Words occupied by the instruction whose first word is WORD: two when it
has an operand specifier and the specifier needs an extension word (mode 6
or 7, or the PC's immediate and absolute forms, idx 7 with mode 2 or 3),
otherwise one. Pure: the sibling of the emulator's operand evaluator, and
what the disassembler and single-step use to find the next instruction."
  (if (eq (opcode-format (ldb +opcode-field+ word)) :operand)
      (let ((mode (ldb +mode-field+ word))
            (idx  (ldb +idx-field+ word)))
        (if (or (>= mode 6)
                (and (= idx 7) (<= 2 mode 3)))
            2
            1))
      1))
