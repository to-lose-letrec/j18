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
- `rom/`   the machine Forth and DDT that live in the 8K-word ROM
- `driver/` the command-line drivers, one system each, run by `bin/`
- `tests/` FiveAM suites

## Assembling

    bin/j18as [-o image] [-l listing] [-s symbols] [--strict] [-q] source.s

The image is the dense layout, headerless, from the assembly's origin; the
symbol file is text, `.ORIGIN` and `.ENTRY` first, then every symbol with
its octal value. Errors are reported as `file:line:column: message` and
leave no image behind. `-l -` lists to standard output. `.INCLUDE "file"`
splices a file's text in place, as C's `#include` does, with paths
relative to the including file; an error inside it names that file and
its own line. Inside a macro body `'` joins the text on either side into
one name, so `I'CELL` with `CELL` passed as `TOIN` is `ITOIN`.

The total on the summary line is the image's length, gaps included. An
assembly of more than one file or 4K block then lists the words each file
placed, and the words placed and free in each 4K block. `-q` omits all of
it.

## DDT's instruction tables

    bin/j18ops [file]

writes `rom/ddtops.s`, or the file named, from `isa/table.lisp`: one
descriptor word per opcode, the names as SIXBIT slots, and the list of
unwritten registers DDT's typeout reads. The file is generated, never edited;
after a change to the instruction table, run it again. The test suite
fails while the file is stale.

## Running

    bin/j18 [-i] [--wait] [-s symbols] [--origin n] [--entry n] [--budget n]
            [--divisor n] [--memory words] image.img

The terminal is the UART, and `^Z` is the console key, the level-7
device at 10020 that DDT answers; the machine never sees it as a
character, and at a terminal it no longer suspends the emulator. The
image loads at the origin and starts at the entry from the `.sym` beside
it, or from the options, octal. `--memory`
sizes physical memory in words, `200000` for a 64K machine; a reference
past the top traps as a nonexistent-memory fault, and APR word 6 holds the
last address so a ROM can find the top without probing. Whatever stops
the machine, the driver prints the stop line, the registers and the next
few instructions, and exits 0 for `HALT 0` and 1 otherwise. At a terminal
`bin/j18` adds `--wait`: a halt is reported and the machine kept up, so
`^Z` can resume it through level 7, and `^C` exits; a `WAIT` sleeps until
an interrupt instead of stopping. Through a pipe nothing waits. With `-i` it
boots and lands in the REPL with `j18/debug` in scope instead of running:

    (proceed)          run to a halt, breakpoint, unhandled trap or Ctrl-C
    (si) (so)          step one instruction; step over a call
    (r) (r 3)          the register block; one register, setf-able
    (dis 'loop 5)      disassemble with symbols; (peek 'str 8) (poke a v ...)
    (bp 'done) (unbp 'done) (bps)
    (address 'done) (sym 14)

Addresses are integers or quoted symbol names from the `.sym` file.

## Loading

    (push (truename ".") asdf:*central-registry*)
    (ql:quickload :j18)
    (ql:quickload :j18/tests)
