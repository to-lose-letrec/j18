# J18

An 18-bit, big-endian CPU with 9-bit bytes: PDP-10 vocabulary on a PDP-11
skeleton, built to be fun to implement and program and easy to put on an
FPGA or into an emulator. Seven general registers plus a dedicated PC and
interrupt stack pointer, PDP-11-style operand modes, compare-and-skip
control flow, two-segment protection, memory-mapped I/O.

The name honours James Bowman's J1, the Forth-first FPGA processor. The
kinship is in spirit, not in the ISA: the J1 is a stack machine and the J18
is a register machine with PDP blood.

## Status

The machine exists as a design and in software. This repository holds the
instruction set, a cross-assembler, a reference emulator, and a ROM with a
Forth and a DDT debugger that boot on it. The emulator has a console, a
second serial line, a disk, a clock and a network interface. There is no
hardware implementation yet.

Everything is Common Lisp, developed on SBCL with Quicklisp. The test suite
needs FiveAM.

## Trying it

Assemble the ROM and start the machine:

    bin/j18as -o rom/kernel.img -s rom/kernel.sym rom/kernel.s
    bin/j18 rom/kernel.img

That lands in the Forth:

    2 3 + . 5  ok

`^Z` is the console key and enters DDT; `^C` leaves the emulator.

To run the tests:

    sbcl --non-interactive \
         --eval '(push (truename ".") asdf:*central-registry*)' \
         --eval '(ql:quickload :j18/tests)' \
         --eval '(asdf:test-system :j18)'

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

    bin/j18as [-o image] [-l listing] [-s symbols] [--strict] [-q]
              [--program | --split | --absolute] [--stack words] source.s ...

The image is the dense layout, headerless, from the assembly's origin; the
symbol file is text, `.ORIGIN` and `.ENTRY` first, then every symbol with
its octal value. Errors are reported as `file:line:column: message` and
leave no image behind. `-l -` lists to standard output. `.INCLUDE "file"`
splices a file's text in place, as C's `#include` does, with paths
relative to the including file; an error inside it names that file and
its own line. Inside a macro body `'` joins the text on either side into
one name, so `I'CELL` with `CELL` passed as `TOIN` is `ITOIN`.

Several sources make one image, each source a unit. A name a unit
defines is private to it unless the unit says `.GLOBL name`; a name it
uses and does not define is whichever unit's global that is. `.TEXT`,
`.DATA` and `.BSS` name the section of the lines after them, and the
image holds every unit's text, then every unit's data, then every unit's
bss, units in the order given. `.END` ends its own unit. One source that
uses none of the four directives assembles exactly as it always has, and
none of them is ever required. This is how the C compiler's output is
put together; the ROM does not use it.

A program image is for a loader that has never seen the program: a
header, then the text, then the data. It is written only when asked for,
and a source needs nothing in it to be built either way.

- `--program`: placeable anywhere and in one piece, assembled from 0.
- `--split`: placeable, with `.TEXT` from 400000 and `.DATA` and `.BSS`
  from 0, the high and low segments of a process. A PC-relative operand
  reaches from one to the other.
- `--absolute`: in one piece, to be loaded where it was assembled, for
  code that runs unrelocated.
- `--stack n`: the stack room in words, octal.

The header is eleven words, 13 in octal, numbered here in octal:

    0-1  MAGICK in SIXBIT, 554147 514353
    2    flags: 1 split, 2 absolute
    3    the header's length, 13
    4    words of text
    5    words of data
    6    words of bss, which is not stored
    7    words of the low segment up to the top of the stack; in an
         image of one piece the text is among them
    10   entry: .END's, or the start of the text
    11   load address if absolute, otherwise 0 for the loader to fill
    12   words of symbol table after the data; none yet

A program image refuses a word in `.BSS` that is not zero, a word outside
the three sections, a placeable image of one piece that does not begin
at 0, and a low segment of more than 400000 words.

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

## Disk images

    bin/j18disk -o image.dsk [--boot boot.img] [--image file.img ...] [--blocks n] [file ...]

builds a disk in the dense layout, 2,048 words to a block. `--boot` puts an
assembled image in block 0, warning unless its first two words are BOOTBL
in SIXBIT. Each `--image` then starts a fresh block from 1 and is laid down
word for word, the last block filled out with zeros, for a boot block to
load. Each text file starts a fresh block after those, two characters
to a word as LDB reads them, split only where a line ends and padded with
spaces, so LOAD has source to read. `--blocks`, octal, pads the image with
empty blocks. The block map is printed in octal.

At cold start the ROM reads block 0 into 30100. If it begins with BOOTBL,
it asks "Enter to boot, (f) for Forth": Return enters it at 30102, and F
or f goes to the Forth. Without a disk or a
boot block it goes to the Forth with nothing printed. A boot block is
assembled at `.ORG 30100` and begins with `.SIXBIT |BOOTBL|`; it is
entered with a valid return stack in R6 and the console table working,
so `PUSHJ R6,@CEMIT` and the rest are available to it.

## Running

    bin/j18 [-i] [--wait] [-s symbols] [--origin n] [--entry n] [--budget n]
            [--divisor n] [--tick n] [--memory words] [--disk image.dsk]
            [--latency n] [--line-in file] [--line-out file]
            [--net interface] [--net-latency n] [--display] image.img

The terminal is the UART, and `^Z` is the console key, the level-7
device at 10020 that DDT answers; the machine never sees it as a
character, and at a terminal it no longer suspends the emulator. The
image loads at the origin and starts at the entry from the `.sym` beside
it, or from the options, octal. `--memory`
sizes physical memory in words, `200000` for a 64K machine; a reference
past the top traps as a nonexistent-memory fault, and APR word 6 holds the
last address so a ROM can find the top without probing. A size above
`1000000` is memory past the 256K words an address reaches; APR word 6
stays at `777777` and word 7 counts all of it in 512-word pages. A store into
either ROM bank, 0–7777 or 20000–27777, by an instruction or by disk DMA,
is ignored without a trap, as the hardware's is; only the loader writes
there. `--disk` puts
an image file in the disk controller at 10100, written through on every
write and write-protected if the host won't let it be written; without
it the drive is empty and PRESENT is clear. `--latency` is how many
instructions the controller holds READY clear after a command, 0 without
it, so a driver that waits for the disk has something to wait for. A
second UART, the same device as the first, is at 10140 and 10160 on the
same level: `--line-in` names what it receives and `--line-out` what
its output is added to, each a file, a FIFO or a terminal, and without
them nothing arrives and what is sent is dropped. `--net` attaches the
network interface to a TAP device on the host, which `sudo bin/j18tap up`
makes and `sudo bin/j18tap down` removes. `--display` puts the display
at 10240, a DEC Type 340 that draws lists of points, vectors and
characters fetched by DMA; its registers are set out at the head of
`driver/display.lisp`. The picture is shown by aap's
[p7sim](https://github.com/aap/p7sim), a program of its own: run
`p7sim localhost` once the machine is up, and it may be closed and run
again while the machine goes on. The display itself is C, built apart
from this repository: [dis340](https://github.com/to-lose-letrec/dis340),
where `make lisp` builds `libdis340.so`. The library is looked for in
`../dis340/lisp` beside this directory, which is where a clone made next
to this one puts it, or wherever `J18_DIS340` names.
It runs on the host's time whatever `--tick` says. The clock at 10120 ticks 60
times a second of the host's time once something enables it; `--tick`
makes a tick that many instructions instead, and gives a waiting machine
its tick at once, so a run repeats exactly and a run through a pipe gets
past a `WAIT`. Whatever stops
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

## Licence

MIT. See [LICENSE](LICENSE).
