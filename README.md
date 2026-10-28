# J18

An 18-bit, big-endian CPU with 9-bit bytes: PDP-10 vocabulary on a PDP-11
skeleton, built to be fun to implement and program and easy to put on an
FPGA or into an emulator. Seven general registers plus a dedicated PC and
interrupt stack pointer, PDP-11-style operand modes, compare-and-skip
control flow, two-segment protection, memory-mapped I/O.

The name honours James Bowman's J1, the Forth-first FPGA processor. The
kinship is in spirit, not in the ISA: the J1 is a stack machine and the J18
is a register machine with PDP blood.

## Layout

- `doc/`   the design document and the instruction-set reference, exported
           from the Claude Doc that is the source of truth
- `isa/`   the one opcode table, the field layout, the condition table and
           the length function; everything else loads this
- `asm/`   the cross-assembler over that table
- `emu/`   the reference emulator, in Common Lisp
- `rom/`   the machine Forth and DDT that live in the 4K-word ROM
- `driver/` the command-line drivers, one system each, run by `bin/`
- `tests/` FiveAM suites

## Assembling

    bin/j18as [-o image] [-l listing] [-s symbols] [--strict] [-q] source.s

The image is the dense layout, headerless, from the assembly's origin; the
symbol file is text, `.ORIGIN` and `.ENTRY` first, then every symbol with
its octal value. Errors are reported as `file:line:column: message` and
leave no image behind. `-l -` lists to standard output.

## Loading

    (push (truename ".") asdf:*central-registry*)
    (ql:quickload :j18)
    (ql:quickload :j18/tests)
