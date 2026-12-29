;;;; j18.asd -- the J18 CPU: ISA table, assembler, emulator, tests.

(asdf:defsystem #:j18
  :description "The J18: an 18-bit CPU with 9-bit bytes."
  :license "MIT"
  :depends-on (#:j18/isa #:j18/asm #:j18/emu)
  :in-order-to ((asdf:test-op (asdf:test-op #:j18/tests))))

(asdf:defsystem #:j18/isa
  :description "Field layout, condition table, opcode table, length function."
  :components ((:file "isa/package")
               (:file "isa/bits")
               (:file "isa/fields")
               (:file "isa/table")
               (:file "isa/format")
               (:file "isa/disassemble")
               (:file "isa/ddt-tables")
               (:file "isa/dense")))

(asdf:defsystem #:j18/asm
  :description "Cross-assembler over the ISA table."
  :depends-on (#:j18/isa)
  :components ((:file "asm/package")
               (:file "asm/lexer")
               (:file "asm/parser")
               (:file "asm/expression")
               (:file "asm/symbols")
               (:file "asm/macro")
               (:file "asm/units")
               (:file "asm/assemble")))

(asdf:defsystem #:j18/emu
  :description "Reference emulator."
  :depends-on (#:j18/isa)
  :components ((:file "emu/package")
               (:file "emu/cpu")
               (:file "emu/memory")
               (:file "emu/operand")
               (:file "emu/cycle")
               (:file "emu/control")
               (:file "emu/move")
               (:file "emu/arith")
               (:file "emu/pairs")
               (:file "emu/skip")
               (:file "emu/device")
               (:file "emu/uart")
               (:file "emu/key")
               (:file "emu/disk")
               (:file "emu/clock")
               (:file "emu/net")))

(asdf:defsystem #:j18/as
  :description "j18as: the assembler from the command line."
  :depends-on (#:j18/asm)
  :components ((:file "driver/as")))

(asdf:defsystem #:j18/ops
  :description "j18ops: DDT's instruction tables, rom/ddtops.s, from the instruction table."
  :depends-on (#:j18/isa)
  :components ((:file "driver/ops")))

(asdf:defsystem #:j18/disk
  :description "j18disk: a disk image, a boot block and text files, in the dense layout."
  :depends-on (#:j18/isa)
  :components ((:file "driver/disk")))

(asdf:defsystem #:j18/debug
  :description "REPL conveniences over the emulator: boot, proceed, step, breakpoints, peek, dis."
  :depends-on (#:j18/emu)
  :components ((:file "driver/tap")
               (:file "driver/display")
               (:file "driver/debug")))

(asdf:defsystem #:j18/run
  :description "j18: the emulator from the command line."
  :depends-on (#:j18/debug)
  :components ((:file "driver/j18")))

(asdf:defsystem #:j18/tests
  :depends-on (#:j18 #:j18/as #:j18/debug #:j18/run #:j18/disk #:fiveam
               (:feature :sbcl (:require "sb-bsd-sockets")))   ; the display's tests play its viewer
  :components ((:file "tests/package")
               (:file "tests/words")
               (:file "tests/isa-tests")
               (:file "tests/asm-tests")
               (:file "tests/emu-tests")
               (:file "tests/handler-tests")
               (:file "tests/restart-tests")
               (:file "tests/ddt-tests")
               (:file "tests/driver-tests"))
  :perform (asdf:test-op (o c)
             (uiop:symbol-call :fiveam :run! (uiop:find-symbol* :all-tests :j18/tests))))
