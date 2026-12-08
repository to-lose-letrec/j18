(defpackage #:j18/isa
  (:use #:cl)
  (:export #:word #:+word-bits+ #:+word-mask+ #:+memory-words+ #:+page-words+ #:+physical-words+ #:word+
           #:+opcode-field+ #:+reg-field+ #:+mode-field+ #:+idx-field+ #:+aux-field+
           #:+mask-field+ #:+imm12-field+
           #:+low-byte+ #:+high-byte+ #:+pair-high+ #:+pair-low+
           #:+conditions+
           #:instruction #:*instructions* #:define-instruction
           #:instruction-opcode #:instruction-name #:instruction-format #:instruction-width
           #:instruction-target #:instruction-reg #:instruction-aux #:instruction-names
           #:instruction-immediate #:instruction-suffix
           #:compose-mnemonic #:parse-mnemonic #:word-mnemonic #:write-mnemonic-table #:+condition-letters+ #:+rejected-spellings+
           #:opcode-format #:instruction-length #:signed #:condition-holds-p
           #:+reg-omitted+ #:disassemble-word
           #:write-ddt-tables #:write-ddt-tables-file
           #:& #:ior #:xor #:define-constant
           ;; dense
           #:pack-words #:unpack-octets))
