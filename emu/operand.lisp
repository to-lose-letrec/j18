;;;; emu/operand.lisp -- the operand specifier: mode and idx to an operand.
;;;; Source of truth: doc/instruction-set.md "Conventions" (idx code 7, byte
;;;; operands, assembler syntax) and doc/design.md "Byte addressing".

(in-package #:j18/emu)

(defstruct (operand (:constructor %make-operand (kind address reader writer)))
  "What an instruction gets back from its operand specifier. KIND is
:register, :immediate or :memory. ADDRESS is the virtual word address or
byte index of a memory operand, the register number of a register one and
nil for an immediate. READER and WRITER are closures over the machine, so
the instruction body never sees a mode."
  kind address reader writer)

(defun operand-value (operand)
  (funcall (operand-reader operand)))

(defun (setf operand-value) (value operand)
  (funcall (operand-writer operand) value))

;;; The three constructors. WIDTH is :word, :byte or :pair and decides
;;; what a value is, how a register is read and what an address means.

(defun register-operand (cpu n width)
  (ecase width
    (:word (%make-operand :register n
                          (lambda () (reg cpu n))
                          (lambda (v) (setf (reg cpu n) v))))
    ;; A word operand to a byte instruction is its low byte: LDB R0, R1.
    (:byte (%make-operand :register n
                          (lambda () (ldb +low-byte+ (reg cpu n)))
                          (lambda (v) (setf (reg cpu n) (dpb v +low-byte+ (reg cpu n))))))
    ;; Rn:Rn+1, high in Rn. There is no R7 to pair R6 with.
    (:pair (when (= n 6) (trap cpu :illegal))
           (%make-operand :register n
                          (lambda () (dpb (reg cpu n) +pair-high+ (reg cpu (1+ n))))
                          (lambda (v) (setf (reg cpu n)      (ldb +pair-high+ v)
                                            (reg cpu (1+ n)) (ldb +pair-low+ v)))))))

(defun immediate-operand (cpu value width)
  "The extension word as a value. A store to it traps, in the one place the
rule belongs. A pair immediate traps: a two-word immediate would make a
three-word instruction, so the pair class has none."
  (%make-operand :immediate nil
                 (ecase width
                   (:word (lambda () value))
                   (:byte (lambda () (ldb +low-byte+ value)))
                   (:pair (trap cpu :illegal)))
                 (lambda (v) (declare (ignore v)) (trap cpu :illegal))))

(defun memory-operand (cpu address width)
  "ADDRESS is a word address, or for :byte a byte index: word = index >> 1,
half = index & 1, and byte 0 is the high byte (big-endian). Every access
goes through TRANSLATE at the moment it happens, so PXCT's context and the
segment check apply to the read or the write, not to the forming of the
operand. A byte store is one store: the word it merges with is read as a
write, in the write's context and under the write's checks, so under
PXCT's write bit alone it is the user's word and never the kernel's."
  (ecase width
    (:word (%make-operand :memory address
                          (lambda () (read-word cpu address))
                          (lambda (v) (write-word cpu address v))))
    (:byte (let ((word (ash address -1))
                 (half (if (logbitp 0 address) +low-byte+ +high-byte+)))
             (%make-operand :memory address
                            (lambda () (ldb half (read-word cpu word)))
                            (lambda (v) (write-word cpu word (dpb v half (read-word cpu word :write)))))))
    (:pair (let ((second (word+ address 1)))
             (%make-operand :memory address
                            (lambda () (dpb (read-word cpu address) +pair-high+ (read-word cpu second)))
                            (lambda (v)
                              (write-word cpu address (ldb +pair-high+ v))
                              (write-word cpu second  (ldb +pair-low+ v))))))))

;;; The evaluator: one clause per mode, PC cases first because idx 7 changes
;;; what the mode means rather than refining it. Each clause is headed by
;;; its two octal digits as they sit in the word, mode then idx, and an
;;; assembly example.

(defun evaluate-operand (cpu word width &key target)
  "Form the operand named by WORD's mode and idx fields, performing any
autoincrement, autodecrement or extension-word fetch as a side effect.
Called with PC already past the instruction word, as the fetch leaves it;
afterwards PC is at the next instruction and the registers are stepped.
WIDTH is :word, :byte or :pair. TARGET means a jump target: an address is
wanted, not a value, so register and immediate forms trap."
  (let ((mode (ldb +mode-field+ word))
        (idx  (ldb +idx-field+ word))
        (step (ecase width ((:word :byte) 1) (:pair 2))))
    (cond
      ;; 27  Immediate: the extension word is the operand.
      ;;     MOVEI R1, 7        (the same word as MOVE R1, #7)
      ((and (= idx 7) (= mode 2))
       (if target
           (trap cpu :illegal)
           (immediate-operand cpu (fetch-extension cpu) width)))

      ;; 37  Absolute: the extension word is the address.
      ;;     MOVE R1, @#1000    (also spelled MOVEI R1, @1000)
      ((and (= idx 7) (= mode 3))
       (memory-operand cpu (fetch-extension cpu) width))

      ;; 67  PC-relative: next PC plus the extension word is the address.
      ;;     MOVE R1, TABLE
      ((and (= idx 7) (= mode 6))
       (let ((offset (fetch-extension cpu)))
         (memory-operand cpu (word+ (pc cpu) offset) width)))

      ;; 77  PC-relative deferred: the word at that address holds the address.
      ;;     MOVE R1, @PTR
      ((and (= idx 7) (= mode 7))
       (let ((offset (fetch-extension cpu)))
         (memory-operand cpu (read-word cpu (word+ (pc cpu) offset)) width)))

      ;; 07 17 47 57  PC with no extension word: reserved, traps to 60.
      ;;     MOVE R1, (PC)+     (no legal spelling; the assembler rejects it)
      ((= idx 7)
       (trap cpu :illegal))

      ;; 0n  Register: Rn is the operand.  No address, so no jump target.
      ;;     MOVE R1, R2
      ((= mode 0)
       (if target
           (trap cpu :illegal)
           (register-operand cpu idx width)))

      ;; 1n  Register deferred: Rn holds the address.
      ;;     MOVE R1, (R2)
      ((= mode 1)
       (memory-operand cpu (reg cpu idx) width))

      ;; 2n  Autoincrement: Rn holds the address, then steps past the operand.
      ;;     MOVE R1, (R2)+
      ((= mode 2)
       (prog1 (memory-operand cpu (reg cpu idx) width)
         (incf (reg cpu idx) step)))

      ;; 3n  Autoincrement deferred: Rn points at a word holding the address,
      ;;     then steps one word (it is a pointer to a pointer, whatever WIDTH).
      ;;     MOVE R1, @(R2)+
      ((= mode 3)
       (prog1 (memory-operand cpu (read-word cpu (reg cpu idx)) width)
         (incf (reg cpu idx))))

      ;; 4n  Autodecrement: Rn steps back over the operand, then holds the address.
      ;;     MOVE R1, -(R2)
      ((= mode 4)
       (memory-operand cpu (decf (reg cpu idx) step) width))

      ;; 5n  Autodecrement deferred: Rn steps back one word, then points at a
      ;;     word holding the address.
      ;;     MOVE R1, @-(R2)
      ((= mode 5)
       (memory-operand cpu (read-word cpu (decf (reg cpu idx))) width))

      ;; 6n  Index: Rn plus the extension word is the address.
      ;;     MOVE R1, 4(R2)
      ((= mode 6)
       (memory-operand cpu (word+ (reg cpu idx) (fetch-extension cpu)) width))

      ;; 7n  Index deferred: the word at that address holds the address.
      ;;     MOVE R1, @4(R2)
      (t
       (memory-operand cpu (read-word cpu (word+ (reg cpu idx) (fetch-extension cpu))) width)))))
