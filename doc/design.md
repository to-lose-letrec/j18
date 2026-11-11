# 18-bit CPU Design

Oct 4, 2026 · @James Taylor

## Overview

An 18-bit, big-endian CPU built to be fun to implement and program, and easy to port to FPGAs and emulators. It deliberately combines the best of three machines:

- **PDP-10:** register-plus-memory instructions, any register as a stack pointer, compare-and-skip, AOJ/SOJ loops, LDB/DPB bitfields, PUSHJ/POPJ calls with skip return.
- **PDP-11:** 3-bit operand modes, immediate and PC-relative operands through the modes, extension words only when needed.
- **M6809:** several stacks usable at the same time, with push/pull by register mask.

Portability: Xilinx 18Kb and Lattice ECP5 block RAMs natively support 9- and 18-bit widths. A C emulator holds a word in a masked `uint32_t`.

External memory: the rule is lane alignment. Any arrangement where no chip spans the halfword boundary at bit 9 gives one-cycle byte stores; any that does makes every STB a read-modify-write. Three ×8 chips at 6 bits each fail the rule. Four candidates pass it. (1) FPGA block RAM, the primary: Xilinx 7-series and Lattice ECP5 blocks are natively ×18 with 9-bit byte-write enables, and an XC7A100T holds 270K words, the whole address space, on chip; an XC7A200T holds 730K. (2) A ×18 synchronous SRAM, sold for parity use, whose two 9-bit lanes each have a byte-write enable; only the 18 Mbit class (1M × 18, TQFP-100, 3.3 V) is still in production and it wants a clock and a controller. (3) Two 256K × 16 asynchronous SRAMs, one per halfword, each byte in its chip's low 9 bits; 44-pin SOJ at 1.27 mm (AS7C34098A, 10 ns) or TSOP II (AS6C4016, 55 ns), 7 bits wasted per lane. (4) Four 512K × 8 DIP-32 parts at 8+1 per halfword (AS6C4008, 55 ns, 2.7 to 5.5 V): two chips carry the octets and two carry the ninth bits, socketable and breadboardable. Proposed; the choice follows the FPGA board.

## Data formats

Words are 18 bits, bytes are 9 bits, and the byte at the lower address is the high half of a word.

| Item | Value | Status |
| --- | --- | --- |
| Word | 18 bits | Settled |
| Byte | 9-bit slot, 2 per word | Settled |
| Byte order | Big-endian | Settled |
| Byte width on load/store | 8 or 9 bits, signed or unsigned | Settled |
| Bit numbering | 0 = LSB, 17 = MSB; byte 0 of a word is bits 17–9 | Settled |

### SIXBIT names

Names are SIXBIT, fixed length, three characters per word. Settled 2026-10-26.

**Encoding.** The PDP-10's: a SIXBIT code is the ASCII code minus 040, so the set runs from space (0) through the digits (020–031) and the uppercase letters (041–072) to underscore (077). Three characters sit at positions 12, 6 and 0, left to right, so a word reads as a three-character group in a dump. Names pad on the right with spaces, which are zeros, so a short name equals its padded form and the numeric order of the words is the alphabetical order of the names.

**Fixed length.** A six-character name is exactly two words, compared with two CAMs, and nothing longer is a name. Where a name goes: filenames, Forth headers, DDT symbols, directory entries. Text is never SIXBIT; it is 9-bit ASCII in bytes. This also settles the symbol-table encoding: the PDP-10's squoze and the PDP-11's RADIX-50 pack three characters of a 40- or 50-symbol alphabet into 16 or 17 bits, which buys nothing over three in 18 and costs a multiply and a divide per character against one EXT. One name encoding everywhere.

**Assembler.** `SIXBIT /NAME/` lays down a name padded to the word; character constants are ASCII, and a SIXBIT character is written as the ASCII one minus 040.

**The idiom**, unpacking a two-word name to the terminal:

```
; R1 -> the name, two words.  Pair R2/R3, descriptor in R4, count in R0.
        MOVEI   R0, 2
WORD:   MOVE    R2, (R1)+           ; next word
        MOVEI   R4, 1406            ; first character: p = 12, s = 6
CHAR:   EXT     R2, R4              ; R3 = the character
        ADDI    R3, 40              ; to ASCII
        PUSHJ   R6, TYO             ; type R3
        SUBIL   R4, 600             ; next position; skip once past 0
        JRST    CHAR
        SOJN    R0, WORD
```

Packing is the mirror: SUBI 40, then DEP with the same stepping descriptor, depositing a space, zero, when the input runs short.

**Register planning.** EXT's result lands in R+1, so the descriptor cannot live in R+1 and the word cannot share a register with the pointer. A field loop occupies four registers before it has done anything: the word, the field, the descriptor and the pointer. That is the price of the pair convention and it is acceptable, but a loop planned with the word in R2 and the descriptor in R3 will overwrite its own descriptor.

## Instruction format

Settled: a 6-bit opcode followed by four 3-bit fields, each aligned to one octal digit, so an instruction reads directly as 6 octal digits.

&#91;embedded content: instruction word · 6|3|3|3|3 fields\]

reg names the register operand, always written first; the mnemonic gives the direction, as with MOVE and MOVEM or LDB and STB; reg code 7 names ISP in stack instructions and is reserved elsewhere. idx code 7 denotes the PC, which is not in the register file. mode + idx form a PDP-11-style operand specifier, which absorbs the old indirect bit as the deferred modes. aux holds the skip condition, the byte width, an opcode extension, or EXT's sign-extend and skip bits, depending on the instruction.

## Addressing modes

Settled: the 3-bit mode field and the idx register form a PDP-11 operand specifier. Only modes 6 and 7 add an extension word, so register operations take one word.

| Mode | Syntax | Operand | Extension word |
| --- | --- | --- | --- |
| 0 | `R` | the register itself | no |
| 1 | `(R)` | memory at R | no |
| 2 | `(R)+` | memory at R, then R is incremented | no |
| 3 | `@(R)+` | memory at the address stored at R, then R is incremented | no |
| 4 | `-(R)` | R is decremented, then memory at R | no |
| 5 | `@-(R)` | R is decremented, then memory at the address stored at R | no |
| 6 | `X(R)` | memory at R + X | yes (X) |
| 7 | `@X(R)` | memory at the address stored at R + X | yes (X) |

With idx code 7, which denotes the PC, the same modes give the familiar forms:

- Immediate = `(PC)+`, absolute = `@(PC)+`, relative = `X(PC)`, relative deferred = `@X(PC)`.
- Indirection is single-level, because an 18-bit indirect word holds only an address.
- The assembler names variants by mode (ADD, ADDI, ...), so programmers see more than 64 instructions. This is settled.
- Autoincrement steps by 1: one word in word ops, one byte in byte ops (see Byte addressing).
- idx code 7 with modes 0, 1, 4 and 5 is undefined and traps, so the PC is never a register-mode or autoincrement operand. Settled 2026-10-11.

## Registers and stacks

There are seven general registers, R0–R6, any of which can be a stack pointer, as on the PDP-10. The PC and the interrupt stack pointer ISP are dedicated registers outside the file. In an operand specifier idx code 7 denotes the PC, which gives immediate and PC-relative addressing; reg code 7 names ISP in PUSH, POP and PUSHJ. No data instruction can write the PC: every transfer is PUSHJ, JSP, JRST, JUMP, JFCL, POPJ or RTI, so a disassembly shows each one in the opcode column.

| Register | Role | Status |
| --- | --- | --- |
| R0–R6 | General purpose; any of them can be a stack pointer | Settled |
| PC | Program counter, dedicated; idx code 7 in operand specifiers | Settled |
| ISP | Interrupt stack pointer, dedicated; reg code 7 in stack instructions; resets to 0, so its first push would wrap to 777777; the ROM loads it at cold start, and an entry past the top of memory halts | Settled |

- **Stacks grow downward.** Push is pre-decrement and pull is post-increment, the same as modes 4 and 2, as on the PDP-11 and 6809. The PDP-10's upward stack carried a count in the left half of P, which has no room here. Settled.
- **Any register, several at once.** Stack instructions name their pointer in reg, so two or more stacks work at the same time, as on the 6809, with no privilege banking. By ABI convention R6 is the return stack and R5 the second stack, which is the return and data stack for a Forth. Settled.
- **Placement is software's choice.** No stack is at a fixed address. ISP resets to 0, so its first pre-decrement push wraps and lands at the top word of memory: the interrupt stack grows down from the top with no initialization, and the monitor puts the user stack below it. Vector placement is still open. Settled.
- **Index 0 is an ordinary register:** the mode field already says whether an operand is indexed, so the PDP-10 rule "index 0 means no index" isn't needed. Settled.
- **Push and pull by register mask, 6809 style.** reg names the stack pointer, and mode, idx and aux give 9 bits: an 8-bit mask for R0–R6 and PC, and a ninth bit for the status word ST. Mask bit n is Rn, bit 7 is PC and bit 8 is ST, so the mask fills the three octal digits after reg (POPJ = 200, RTI = 600). PUSH stores in descending bit order, ST, PC, R6 … R0, so R0 is nearest the top; POP loads in ascending order, and a POP naming PC or ST takes effect before the next fetch. The pointer register's own bit must be clear. Opcodes PUSH and POP, spelled out; a single register is a one-bit mask, so the PDP-10 forms PUSH R6, R0 and POP R6, R0 are just the one-bit-mask forms of those two opcodes, and they still do opposite things: in a Forth, PUSH R5, R0 pushes TOS onto the data stack and POP R5, R0 pulls it back. PUSH takes registers only: a memory word is pushed with MOVEM to -(R). Notation: in assembly the mask is written as a list in braces, PUSH R6, {R2, R3} or POP ISP, {R0, R1, ST, PC}, and the braces mean "these registers, as one mask": the assembler sets bit n for each Rn named, bit 7 for PC and bit 8 for ST, in any order written, and R0..R6 is the range form. The order of transfer is fixed by the bit order above, never by the order inside the braces. So {R2, R3} is mask 014, {R2, R3, PC} is 214, {PC} is 200 and {ST, PC} is 600, which is why POPJ and RTI are just names for two masks. Settled.
- **Calls, PDP-10 style.** PUSHJ pushes the return address on the stack named in reg and jumps to the effective address. JSP saves the return address in reg and jumps, for leaf routines with no stack; the return is `JUMPA (R)`. POPJ is POP with only the PC bit set; there is no separate return opcode. Settled.
- **Skip return is unchanged from the PDP-10:** `AOS (R6)` then POPJ. The instruction after a skip-returning call must be one word, which JRST guarantees. There is no return-and-skip opcode. Settled.
- **Interrupts use ISP.** An interrupt is the hardware executing PUSH ISP, {ST, PC}, so the entry frame equals a software push and a handler returns with one POP naming its registers, ST and PC. RTI is `POP ISP, {ST, PC}`. Handlers save registers with `PUSH ISP`. ISP is loaded and stored through the PI processor device, exec-only, giving one interrupt stack per process (see Protection and privilege). Settled.
- **Overflow** is not detected by the base machine, as on the 6809; base-and-limit protection will supply a guard region below the stack. Settled.

A brace list is a set of registers, and PUSH or POP moves exactly as many words as there are names in it. `POP ISP, {ST, PC}` is not one value going to two places: ISP names the stack, the braces name what comes off it, and two names mean two words and two increments of ISP, in bit order, PC (bit 7) from the lower address and ST (bit 8) from the one above it:

```
before:   1(ISP): ST      pushed first, higher address
          0(ISP): PC      pushed last, top of stack

POP ISP, {ST, PC}         PC ← 0(ISP), ST ← 1(ISP), ISP ← ISP + 2
```

The frame is a struct, not a sequence. After any PUSH, ascending addresses from the pointer hold the named registers in ascending number, lowest register nearest the top, so memory reads like the register file laid out in order and a saved frame can be indexed by register number. The push order is whatever produces that layout on a downward-growing stack, which is descending, and the pop order is its reverse. On POP, R0 does take the first word off the stack; on PUSH it is written last, so it ends on top. The list order and the transfer order are both irrelevant once the picture is seen:

```
after PUSH R6, {R0..R6, PC, ST}:
  0(R6) R0   1(R6) R1   …   6(R6) R6   7(R6) PC   8(R6) ST
```

Stack idioms. The mask is the three octal digits after reg, bit n = Rn, 7 = PC, 8 = ST:

```
        POPJ    R6,                     ; POP R6, {PC}            mask 200
        PUSH    R6, R1                  ; one register, as on the PDP-10
f:      PUSH    R6, {R2, R3}            ; callee-saved prologue   mask 014
        POP     R6, {R2, R3, PC}        ; restore and return      mask 214
        MOVE    R3, 1(R6)               ; saved registers sit lowest-numbered on top
        POP     R5, {R0, R1}            ; two cells off one stack ...
        PUSH    R6, {R0, R1}            ; ... onto another, order preserved
int:    PUSH    ISP, {R0, R1}           ; entry frame is already PUSH ISP, {ST, PC}
        POP     ISP, {R0, R1, ST, PC}   ; handler exit; RTI alone is mask 600
        PUSH    ISP, {R0, R1, R2, R3, R4, R5, R6}   ; context switch: whole process, mask 177
        POP     ISP, {R0..R6, ST, PC}   ; resume another process,  mask 777
```

The hardware walks the mask from bit 8 down on PUSH and from bit 0 up on POP, so a frame unstacks exactly as it was stacked. A memory word is pushed with MOVEM to -(R); the pointer register's own bit is never set.

## Byte addressing

Settled 2026-10-25: B. Addresses name 18-bit words, and a 9-bit byte is simply a halfword. This keeps the full 256K-word space with no alignment rules, and word code never thinks about bytes.

|  | A: byte-addressed | B: word-addressed, byte index |
| --- | --- | --- |
| An 18-bit address names | a 9-bit byte | an 18-bit word |
| Address space | 256K bytes = 128K words | 256K words = 512K bytes |
| `char *` vs `int *` | same representation | one word each; `char *` = word address × 2 + half |
| Autoincrement step | 1 for bytes, 2 for words | 1 word; byte ops scale the index register by bytes |
| Alignment | words at even addresses; odd addresses trap | none needed |
| Growth path | KI10-style paging onto 22-bit physical memory (Protection and privilege) | logged 2026-10-28, not scheduled |

Ruled out: PDP-10 byte pointers (C). A pointer holding address, position and size can't fit in 18 bits with an 18-bit address.

How B works:

- **Byte index in the idx register.** In byte ops, idx holds a byte index: word = R>>1, half = R&1. With mode 6 `X(R)`, X is a word base, so `LDB R0, BUF(R1)` reads byte R1 of BUF.
- **Autoincrement steps one byte.** `(R)+` in a byte op adds 1 to the index, so walking a buffer needs no extra arithmetic.
- **Devices are not a byte problem.** IDE, UARTs and other byte-wide devices never see memory addresses. Each device register is a word with its data in the low 8 or 16 bits, read and written with I/O loads and stores (PDP-10 DATAI/DATAO style).
- **Pack and unpack.** One instruction moves a 16-bit device value to or from the two 8-bit bytes of a word, so IDE sectors pack two octets per word.
- **C's `char *` is one word:** the byte index, word address × 2 + half, which is the form byte ops already take in idx, so `LDB R0, (R1)+` walks a string. Every pointer is one word, as old Unix and Minix code assumes, and the compiler inserts one shift at each `int *` ↔ `char *` cast. The limit is that byte-addressable data must sit in the first 128K words of a process's address space. With base-and-limit relocation that limit is per process, not per machine, and code can sit above it because function pointers never become `char *`. Fat pointers were rejected because no addressing mode takes a base register plus a byte register, so every byte access would cost a MOVE and an EXT, and `void *`, `malloc` and `memcpy` would all turn fat. A descriptor plus a word address stays available for the rare program that needs bytes beyond 128K words. Settled 2026-10-25.

Variable byte width is a load/store attribute. Settled 2026-10-11:

1. **Width as a load/store attribute.** Every memory slot is 9 bits. Byte loads and stores (`LDB`, `STB`) take a width of 8 or 9 bits plus a signed/unsigned choice, 4 combinations in two aux bits. An 8-bit store clears bit 8 of the slot, so octet buffers read back clean at 9 bits. Widths 7, 8 and 9 all address the same halfword slots, but 6 would mean three per word and PDP-10 byte-pointer stepping, so widths 6 and 7 are dropped and sub-slot packing is bitfield work. The spare aux bit on `LDB` is skip if nonzero, written LDBN, so a string loop's exit sits under the load (settled 2026-10-11).

## Register field operations

EXT and DEP treat a word as a record of fields. They are not byte operations: bytes are addressable memory units and belong to LDB and STB, while a field lives inside a word that is already in a register. Settled 2026-10-25.

What they are for:

- **Decoding instructions.** DDT's disassembler and an emulator split a word into opcode (6 bits at 12), reg (3 at 9), mode (3 at 6), idx (3 at 3) and aux (3 at 0).
- **Device status and control.** Picking a ready bit or an error code out of a CONI word, or building a CONO word.
- **System structures.** Protection words, directory entries, flags packed into a word.
- **Packed SIXBIT.** Three 6-bit characters per word at positions 12, 6 and 0, as in filenames and DDT symbols.

In nearly every case the field is a constant fixed at assembly time, so the descriptor is an operand, usually immediate, and never ties up a register it doesn't need.

Encoding:

- **Register pair.** reg holds the word and reg+1 holds the field, right-justified. EXT copies the field out into reg+1, and DEP copies the low s bits of reg+1 into the field of reg; the mnemonic gives the direction, as with LDB and STB. The word stays put, so a disassembler can EXT field after field without reloading it. reg = R6 traps, since there is no R7 to pair with, as for MUL.
- **The operand is the descriptor,** through the usual mode and idx. A constant field uses the immediate alias, EXTI or DEPI; a stepping field keeps its descriptor in a register.
- **Descriptor format.** p sits in bits 11–6 and s in bits 5–0, so a descriptor reads as four octal digits, pp ss: the opcode field is p = 12, s = 6, written 1406. Bits 17–12 are zero, and a descriptor with p + s over 18 traps.
- **aux on EXT.** Bit 0 sign-extends the field (EXTS), bit 1 skips if the field is nonzero (EXTN, the twin of LDBN), and bit 2 is spare. DEP's aux is free.

Because p is in the high part, stepping past position 0 makes the descriptor negative, which a result-skip catches. Walking a packed SIXBIT word, with the word in R0:

```
        MOVEI  R3, 1406     ; first character: p = 12, s = 6
LOOP:   EXTN   R0, R3       ; R1 = character; skip if nonzero
        JRST   DONE         ; a zero (space) ends the name
        ...                 ; use R1
        SUBIL  R3, 600      ; next position; skip once past position 0
        JRST   LOOP
DONE:
```

### Multiply and divide

MUL and DIV work on a register pair, as EXT and DEP do, and follow the PDP-10's shape. MUL multiplies reg by the operand and leaves the full 36-bit product in the pair, high word in reg and low word in reg+1. DIV divides the 36-bit value in the pair by the operand and leaves the quotient in reg and the remainder in reg+1, the remainder taking the sign of the dividend. Both are signed. reg = R6 traps, since there is no R7 to pair with. Divide by zero, or a quotient that does not fit in 18 bits, sets the sticky ND flag and leaves the pair unchanged, as the PDP-10's No Divide does; a trap can be layered on when traps are designed. Settled 2026-10-26.

The full product is free in hardware: a 7-series DSP slice multiplies 18 × 18 with the 36-bit result in one cycle, so the TLS estimates that lean on it hold. aux on both stays free and is the reserve for variants; unsigned forms (MULU, DIVU) for 18-bit bignum limbs and single-word forms (IMUL, IDIV) are the first candidates.

## Control flow

Settled: control flow uses PDP-10-style compare-and-skip instead of general condition flags. A condition compares a register with an operand directly, so no flag register sits between them.

Settled: the 3-bit aux field holds the condition, so each skip/jump family costs one opcode instead of eight. aux 0 never skips, so the bare forms are plain operations, and setting bit 2 negates any condition.

| aux | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Condition | never | E | L | LE | always | N | GE | G |

| Family | Action | Skips or jumps when |
| --- | --- | --- |
| CAM / CAI | compare register with operand | condition holds |
| SKIP | test operand | condition holds |
| JUMP | test register | condition holds |
| AOS / SOS | add or subtract 1 to memory | condition holds |
| AOJ / SOJ | add or subtract 1 to a register | condition holds (loop counters) |
| JRST | one-word PC-relative jump, 12-bit signed word displacement | always |

The immediate forms (CAI, etc.) come from the mode field, so the whole family takes about 7 opcodes.

JRST is the one-word unconditional jump: the 12 bits after the opcode hold a signed word displacement from the PC, reaching 2048 words either way, and the assembler errors when the target is out of reach, so a JRST is known to be one word on sight. JUMPA is the long form with the full operand modes. Settled 2026-10-11.

Open issues:

- **Skip length.** The next instruction may be one or two words. Settled 2026-10-11: a taken skip reads the first word of the next instruction and advances by its length. An instruction is two words when it has an operand specifier and either mode is 6 or 7, or idx is 7 with mode 2 or 3; everything else, including JRST, TRAP, PUSH and POP, is one word. The cost is one extra fetch on a taken skip. The same length function serves the disassembler and the debugger's single step. Skip return no longer depends on this: the skipped instruction after a skip-returning call is one word by convention, and JRST is always one word.
- **Unsigned compares.** Addresses use all 18 bits, so pointer compares need unsigned conditions. Settled 2026-10-11: CAMU, one opcode, the unsigned twin of CAM with the same eight aux conditions and CAIU by mode. Only the two-operand compare needs it: SKIP and JUMP test against zero, the loop counters are signed, and bytes from LDB are positive. Mnemonics put the U after the condition: CAMLU, CAMLEU, CAMGU, CAMGEU and CAILU, CAILEU, CAIGU, CAIGEU; the E, N, never and always forms duplicate CAM. Rejected: a software sign flip (two instructions and a scratch register per pointer compare), subtract and JFCL on carry (three or four instructions), and a signedness bit (aux is full).

### Carry and flags

Settled: a status word holds three arithmetic flags, C, V and ND (see Status word below). Comparisons still use skips, never flags.

- **Only arithmetic sets the flags:** ADD, SUB, ADC, SBC, increments and shifts. Loads, moves, logic ops and skips leave them unchanged.
- **C** holds the carry or borrow from the most recent arithmetic op.
- **V** is sticky: set on signed overflow, and cleared only when tested.
- **ADC / SBC** add or subtract including C, for any precision.
- **JFCL** (jump on flags and clear): reg is a 3-bit flag mask and mode + idx give the target. It jumps if any masked flag is set, then clears the flags it tested. Mask bit n is ST bit n: C, V and ND, which fill it exactly.
- **Interrupts** push two words to ISP, ST and then the PC, the same order as PUSH ISP, {ST, PC}, so a handler's POP can restore its registers and return in one instruction (order changed 2026-10-11).

```
ADD  R1, lo(Y)     ; low halves; sets C
ADC  R0, hi(Y)     ; high halves plus C; sets V on signed overflow
JFCL V, OVFL       ; optional: jump if V, then clear it
```

Settled 2026-10-25: result-skips on ADD, SUB, ADC and SBC. aux holds a skip condition tested on the result, using the same eight conditions as AOS and AOJ, so SUBE R0, R1 subtracts and skips if the result is zero. Unlike AOS and AOJ, the step can be any operand, which the PDP-10 could not do: ADDIL R0, 5 adds a constant and skips if the result went negative. The I comes before the condition, as in CAIL, and costs nothing: it is the immediate-mode alias every operand instruction already has. Since aux 0 never skips, the plain forms are unchanged. The Boolean ops and LSH/ASH/ROT already use aux to pick their function, so they get no result-skips. TDN covers logic results, and MOVE with a skip is SKIP.

Bit tests, settled 2026-10-26: TDN reg, op ANDs the register with the operand, skips on the aux condition tested on that result, and stores nothing. It is the PDP-10's test-direct family under its own names: TDN never skips, TDNE skips if the masked bits are all zero, TDNN if any is set, TDNA always, and the remaining conditions test the AND result as a signed number. The immediate alias is TRNE and its kin, the PDP-10's right-half-immediate tests, which here cover the whole word; TDNEI is also legal under the I rule. AND is symmetric, so either operand may be the mask: `TRNE R0, 100` tests bit 6 of a CSR copy in R0, and `TDNN R1, tty` tests the CSR against a mask in R1, which is the CONSZ and CONSO idiom for memory-mapped devices. One opcode; the alternative was an AND into a scratch register and a SKIP.

### Status word

ST is an 18-bit word whose right byte belongs to the user and whose left byte belongs to the kernel. Settled 2026-10-26.

| Bits | Field | Writable in user mode |
| --- | --- | --- |
| 0 | C, carry | yes |
| 1 | V, overflow, sticky | yes |
| 2 | ND, no divide, sticky | yes |
| 3 | T, trace: trap after every instruction | yes |
| 4–8 | spare | yes |
| 9 | U, user mode | no |
| 10–12 | PRI, current interrupt priority, 0–7 | no |
| 13 | spare (UIO dropped 2026-10-26 with memory-mapped I/O) | no |
| 14–17 | spare | no |

The flags sit at bits 0–2 so that JFCL's 3-bit mask is ST bits 0–2 directly: C, V and ND fill it exactly. V means arithmetic overflow and nothing else; ND is set by DIV on a zero divisor or a quotient that does not fit, and both are sticky so a loop checks once at the end.

The halves carry the privilege rule. In user mode a POP or RTI that names ST loads only the right byte, so a user program can set T to single-step itself but cannot change its mode or its priority. In exec mode a POP of ST loads all 18 bits. Any mode may read ST, through PUSH with its mask bit.

The priority follows the PDP-11, not the PDP-10: the current level lives in ST rather than in the interrupt device. An interrupt at level n pushes ST and PC to ISP, clears U and T, sets PRI to n and jumps through its slot; interrupts at or below PRI are held off. The handler ends with RTI, which restores the old U, PRI and T in one POP, so dismissing the level costs nothing. A trap (TRAP n, an illegal or privileged instruction, a bounds violation, a trace trap) enters the same way but leaves PRI unchanged, since a trap is not an interrupt. A user program that needs a device gets the I/O page, or part of it, mapped into its high segment; the UIO flag that first stood at bit 13 was dropped with the memory-mapped I/O model.

## Interrupts and traps

Seven priority levels, slots per level, and the PDP-10's low-core map. Settled 2026-10-26.

**Levels.** PRI in the status word is three bits: levels 1–7, with 0 meaning none. Level 7 is the highest and a request at or below PRI is held off. This is the PDP-11 convention, the reverse of the PDP-10's, where level 1 was the top. Seven request lines feed a priority encoder. Each device is assigned a level by the level field of its CSR, written with CONO, with a hardware default so the ROM works before an OS runs; a machine with more devices than levels shares a level and polls with CONI, as the PDP-10 did. Defaults: console or panel key at 7, clock at 6, disk at 5, UART at 4, display and others below.

**Slots.** Each slot is two words of ROM holding `JUMPA @VEC+n`, relative deferred through a RAM table VEC that the ROM initialises and the OS overwrites as it takes devices over. The ROM sets every level entry to a dismissing RTI and every trap entry to the executive DDT, so the machine is debuggable before any OS exists. The PC resets to 0 and the ROM begins with a jump over the vector area.

**Low core and the scratch page, settled 2026-10-28.** ROM word 0 is JUMPA COLD. Words 40–71 are the thirteen slots, each JUMPA @VEC+n with n = (slot − 40)/2: TRAP at 40, levels 1–7 at 42–56, illegal 60, privileged 62, bounds (nonexistent memory included) 64, trace 66, interrupt stack 70; 72–76 are unassigned and zero, which is an illegal instruction. The ROM proper begins at 100. The scratch page is the first RAM above the I/O page, at addresses the OS and DDT know: CONTAB = 30000 holds the console table, KEY at +0, KEY? at +1, EMIT at +2, BLOCK at +3, RESUME at +4; MEMTOP at +5, the last physical address copied from APR word 6; DDTRAM at +6, the address of DDT's RAM; VEC at +10 through +24, one word per slot; DDTSAV at +25 through +35, DDT's save area (DDTRAM and DDTSAV added 2026-11-05). The kernel's own RAM begins at 30100. Console routines are reached by PUSHJ R6, @CKEY and so on, relative deferred through the table, and obey one register convention that an OS repointing the table must keep: R0 carries the character in or out (KEY? returns −1 or 0 in it), BLOCK takes the block number in R0 and the buffer address in R1 and returns 0 in R0 if the block was read, nonzero if not (added 2026-11-05), a routine may clobber R0 and R1 and nothing else (tightened 2026-10-29 from R0–R2, so the console entries keep the register rule below), and it returns with POPJ R6. The convention is stated in machine registers, not the Forth's names for them, since DDT and an OS are callers too (2026-11-06). Cold start fills both tables with one BLT each from ROM images (ICONS through ICONE, IVECS through IVECE, start and end labels that give each BLT its length), copies MEMTOP, sets ISP to MEMTOP and ISPLIM a margin ISTKL below it (ISP is never left at 0 once ISPLIM is set, since 0 reads as below the limit and the first entry would halt), starts DSP at ISPLIM and RSP a DSTKL below that, lowers PRI to 0 with SPL so the console key can arrive (COLD enables it just after the BLTs, level 7 in PI and the key in KYCSR, which is safe because PRI resets to 7), and enters QUIT. The initial IVECS image sends levels 1–6 to a dismissing RTI, level 7 to KEYENT, and every trap to a HALT with the slot number. KEYENT takes the console key's press at KYTAKE, rewrites the ROM's console table from ICONS and joins DDTENT, leaving the frame a TRAP leaves, so $P resumes whatever the key interrupted (2026-11-11).

**ROM entry points use the C ABI's registers, settled 2026-10-29.** Every routine the ROM offers to a caller outside itself, the console entries and the shared helpers alike, uses registers as a C function does: arguments in R0 and R1, the result in R0, R2 through R5 untouched (a routine that needs a third register pushes it and pops it), the stack on R6 by PUSHJ and POPJ. The premise is that the stacks stay where they are whichever system is running: Forth's RSP, the C stack pointer and the DDT's stack are all R6, so a routine written to this rule is callable from Forth code, from a C program and from the DDT without a wrapper, and neither Forth's TOS (R3) nor a C caller's saved registers are at risk. The first shared helpers are the SIXBIT pair, named 2026-10-29 for the machine word each call produces: PK6WRD takes a pointer to characters one per cell in R0 and a count in R1, folds case, and returns three characters packed at 12, 6 and 0 in R0, zero-fed past the count so the word comes out space-padded, with the pointer and count advanced for the next call; the caller decides how many words a name is, two for a dictionary header or a DDT symbol, four for an ITS-style filename pair, by calling it that many times. UP6WRD, its inverse, unpacks a word to three cells and arrives with the first printer that needs it (ID., WORDS, the DDT's symbol output). WORD is PK6WRD's first caller; it grew the routine as WPACK and WPACK3 with the count in SCR3 and the result in TOS, and lifting it out means exactly the register change above, no more. The one-character step inside PK6WRD is a local label, PK6BIT or plainer: it has three values live across a call plus the character, which the register rule cannot carry in R0 and R1, so it is never an entry. Callers outside the kernel reach the helpers through a jump table at ROM address 100, where ROM proper begins: JUMPA PK6WRD at 100 and JUMPA UP6WRD at 102, two words per entry since a JUMPA by absolute operand is two words (JRST would be one but reaches only half the ROM from there), so a call from anywhere is PUSHJ RSP,100, the JUMPA passes through, and the POPJ returns to the caller. The kernel may be edited freely behind it. The table is ROM because nobody repoints these entries; the console table is RAM because the OS does. Minix never calls either: its names are 9-bit characters, and the only SIXBIT it meets is the ROM's symbol table through the DDT, which is the DDT's business.

**The console UART is guaranteed, and REMIT, RKEY and RKEYQ are its fixed entries, settled 2026-10-30.** The reason for two paths to the console is the driver, not the device. The ROM drives the UART by polling, which is right for the Forth and the DDT and wrong for an operating system: an OS takes the same UART over with an interrupt-driven driver, with buffering, type-ahead and a line discipline, and from then on nothing else may poll the device behind that driver's back. The console table at CONTAB is how the rest of the system follows it: RAM, so the OS stores its driver's entries into CEMIT, CKEY and CKEYQ and the Forth's EMIT and KEY and the DDT's console go through the driver unchanged. The same takeover is why the polled path must also survive in ROM: when the OS's driver is the thing that has failed, a panic path needs a way out, and a way to read an answer, that no store into RAM can have broken. Those are three JUMPA entries in the jump table behind PK6WRD, UP6WRD, OCTEMT and SIXEMT, never repointed: REMIT at 110 reaching UTXC, the polled transmit routine; RKEY at 112 reaching URXC, which waits for a character and consumes it; RKEYQ at 114 reaching URXQ, which reports −1 if a character waits and 0 if not, without consuming it. Cold start loads the entries themselves into CONTAB, never the routines behind them, so until something repoints the table each pair is one entry, and an OS restores the ROM console by storing 110, 112 and 114 back; the routines' own addresses move with the kernel and are never published. All three keep the ROM entry register rule: the character in or out in R0, low 8 bits, R0 and R1 clobbered, everything else preserved, PUSHJ RSP in and POPJ out. They leave the UART's interrupt enables alone and do not coordinate with an interrupt-driven driver: REMIT's output interleaves with the driver's, RKEY races it for each character and only the first taker sees it, and RKEYQ's −1 can go stale if the driver takes the character first. RKEY's take also clears the receiver's ERROR bit, so an earlier overrun is cleared, not reported. That is acceptable on a panic path and is why the fixed entries are not a second console. An OS's panic path tries the table first and falls back to the fixed entries when it distrusts its own driver; that choice is the OS's. The entries can make this promise only because the device is promised: every J18 has the DL11-shaped console UART, receiver at 10040 and transmitter at 10060, the FPGA build, the emulator and any reduced configuration alike. The same table covers the rarer case of a console that is not the UART at all, a video display and keyboard on the FPGA or USB serial on a Pico, and a Forth that redirects EMIT into a buffer, but neither is the reason for it, and no device-selection scheme or table of consoles is built on it. Further serial lines are tty devices and the OS's business.

**Who owns what.** The Forth owes COLD and the console routines: the two BLTs, MEMTOP, the stacks, SPL, and the polled UART KEY, KEY? and EMIT behind the table, later the disk read behind BLOCK. It uses none of the slots itself: it polls, and it never traps on purpose. The reset word, the slots and the IVEC image are the ROM's, placed in the kernel file (or a low-core file it .INCLUDEs) because the Forth is the ROM's spine and the component that must stand when nothing else does. DDT owes two IVEC entries, TRAP and level 7, plus the trap entries, and RESUME in the console table; nothing in the slots changes when it arrives. An operating system owes nothing to any of it: it stores its handlers into VEC and its routines into the console table, the ROM's words keep working through the new pointers, and the slots, being ROM, are never touched.

| Octal | Slot | Enters on |
| --- | --- | --- |
| 0 | reset | power-up; runs straight into ROM |
| 40 | TRAP n | the TRAP instruction: system calls |
| 42–57 | levels 1–7, two words each | device interrupts |
| 60 | illegal instruction | undefined opcode, or reg = R6 on a register-pair op |
| 62 | privileged instruction | HALT in user mode, or any use of ISP |
| 64 | bounds violation | protection, when designed |
| 66 | trace | T set: after each instruction |
| 70 | interrupt stack | ISP crossed ISPLIM downward: once, PRI to 7; a further entry below the limit halts with 7777 |
| 72–77 | spare | future traps |

**Entry and exit.** An interrupt or trap is the hardware executing `PUSH ISP, {ST, PC}`, then clearing U and T and fetching the slot. An interrupt also sets PRI to its level; a trap leaves PRI unchanged. The handler ends with `POP ISP, {..., ST, PC}` (RTI when nothing else was saved), which restores the old mode, level and trace bit in one instruction, so dismissing a level costs nothing. Interrupts are taken between instructions: a taken skip, a two-word instruction and a multi-register PUSH or POP each complete first.

**Interrupt stack limit.** ISP is physical and unsegmented, so nothing bounds it, and a trap inside a trap handler would otherwise recurse through all of memory two words at a time. PI holds ISPLIM beside ISP, reset to 0, which checks nothing; the ROM sets ISP and ISPLIM together with a margin of a few dozen words between them. A push through ISP that crosses ISPLIM downward, whether the hardware entry, `PUSH ISP` or `PUSHJ ISP`, raises the stack trap through slot 70, once, on the crossing: the hardware entry takes it at once on top of the frame that crossed, before the handler's first instruction; a software push takes it after its instruction. The stack trap is the one trap that sets PRI, to 7, since its handler is a panic path that reports and halts or reinitializes. Any other entry that begins with ISP below ISPLIM halts the processor with code 7777, the stack intact for DDT; the stack trap's own entry is the one exception, since by construction it begins below the limit. Entry therefore still never faults: it enters or it halts. Settled 2026-10-27.

**Trap numbers.** A TRAP handler reads its number back from the instruction, as the PDP-11 did. The saved PC is one word into the frame and points past the TRAP word:

```
trap:   MOVE    R0, (ISP)           ; saved PC, on top of the frame, just past the TRAP
        MOVE    R0, -1(R0)          ; the TRAP word itself
        ANDI    R0, 7777            ; the 12-bit number
```

**A device handler**, end to end, with the console UART at level 4:

```
tty:    PUSH    ISP, {R0, R1}       ; ST, PC already pushed; PRI = 4, exec mode
        DATAI   R0, TTY             ; the character
        ...                         ; queue it
        CONO    R1, TTY             ; re-arm: R1 holds the CSR bits
        POP     ISP, {R0, R1, ST, PC}
```

The console key at level 7 enters the executive DDT from ROM, which is how DDT is reached when nothing else works. Device-supplied vectors were considered and declined: with one level per device the per-level slot is already a per-device slot, and the PDP-10 model needs no vector on the bus.

## Protection and privilege

Two segments split at bit 17, KA10 style, with the processor's own state reached through two exec-only devices. Settled 2026-10-26.

**Segments.** In user mode (U = 1) an address with bit 17 clear is in the low segment and one with bit 17 set is in the high segment. Each has a base and a limit in words, any word, no page granularity; the high segment also has a write-protect bit. Every user reference, instruction fetch included, is checked against its segment's limit and relocated by its base. In exec mode there is no relocation and no check. The low segment is the byte-addressable data the Byte addressing section already confines to the low 128K words; the high segment is code, and a shared write-protected high segment is how one copy of a runtime serves every process, as TOPS-10 and ITS did it. A limit of zero means no segment, so a process may have only a low segment.

**What traps.** A reference at or past its segment's limit; a write to a protected high segment; a carry out of the base-plus-offset add, so a bad base cannot wrap into the kernel; in user mode, HALT and any instruction naming ISP as reg 7. The I/O page is physical and reachable only through a segment the kernel maps, so user I/O is a mapping decision; the APR and PI blocks are never mapped.

**Faults are not restartable.** The saved PC is past the instruction and auto-increment side effects may have happened. The OS kills the process or hands it to its DDT; stack growth is an explicit system call, as in early Unix, not a fault. The APR fault register holds the virtual address that failed and the kind: fetch, read, write, protected or nonexistent.

**Nonexistent memory.** Nothing is anchored at the top of memory: ROM at 0, the I/O page at 10000, DDT's ROM bank at 20000, the scratch page above it, the interrupt slots inside the ROM. The top is only the number the ROM loads into the stack pointers at cold start, so a machine of 128K or 64K words (a Pico 2 emulator, a test configuration) has the same map with a lower top. A reference past the top of physical memory traps through the bounds slot with the fault kind nonexistent, in exec mode too, as a PDP-11 bus timeout and the KA10's NXM did; read-as-zero is declined because the ROM could not then tell empty memory from absent, and mirroring because the top would alias onto kernel data. APR word 6, MEMTOP, read-only, holds the address of the last word (777777 on a full machine), so the ROM reads the top of memory rather than probing for it, publishes it in the scratch page, and the Forth and DDT read that cell; the kernel never assembles 777777 as a constant. ISP resets to 0 and its first push would go to 777777, which a small machine lacks: an entry whose frame would land past the top halts with the stack code 7777, like an entry below ISPLIM, so entry still never faults. In the emulator the size is a parameter of the machine (:memory-words, bin/j18 --memory). Settled 2026-10-28.

**Expansion path: KI10 paging.** The two segments are the KA10's scheme, and the KA10's successor shows the way past 256K words without touching the 18-bit address. The KI10 kept the 18-bit virtual address, split it into a 9-bit page number and a 9-bit offset, and mapped each of the 512 pages through a half-word entry of five flag bits and a 13-bit physical page number, so physical memory grew to 22 bits, 4M words, while no instruction changed. The J18 version is the same entry in one word: flags plus a 13-bit physical page number, 512-word pages, a per-process page map of 512 words that one APR register points at in place of the two bases, 22-bit physical addresses. The KL10's extended addressing, which widened the virtual address with sections, a global indirect-word format and new instructions, is declined: the word stays 18 bits and the virtual space stays 256K words. Not scheduled; the segment scheme stands until an OS needs more physical memory than the address space. Restartability: with paging used only to make physical memory larger than virtual, a fault still means the job is dead, so the rule above holds. Demand paging, where a fault means bring the page in and retry, would need every instruction to back out before its first side effect or to resume after it, a cycle-level commitment that must be designed in before any hardware and cannot be retrofitted. Logged 2026-10-28.

**The kernel reaches user space PDP-10 style**, by reading the user's base and limit from APR and using the addressing modes it has:

```
                                    ; R1 = user pointer, R2 = user LLIM, R3 = user LBASE
        CAMLU   R1, R2              ; unsigned: pointer below the limit?
        JRST    efault              ; no: bad address
        ADD     R1, R3              ; relocate
        MOVE    R0, (R1)            ; the user's word
```

PDP-11-style previous-mode moves were declined with the previous-mode field in ST. PXCT, opcode 70 on the reference tab, settled later the same day, does their job better: it executes one instruction with its operand reads or writes mapped and bounds-checked in the user's context, so a system call fetches an argument with PXCT over a MOVE and copies a buffer with PXCT over a BLT, one instruction each with the hardware doing the checking. The hand method above is the fallback and the statement of what the hardware does.

**Processor devices, in place of SPEC.** The KA10 loaded its relocation register with DATAO APR and ran its PI system with CONO PI, so the naming rule gives these their PDP-10 form and the SPEC placeholder is dropped. Both devices are exec-only: their blocks are never mapped into a user segment.

| Device | Registers |
| --- | --- |
| APR | LBASE, LLIM, HBASE, HLIM with the protect bit, fault address and kind |
| PI | ISP, pending and enabled level masks |

**One interrupt stack per process.** ISP is stored and loaded through PI, so a kernel that blocks inside a system call keeps a kernel stack per process. The switch is the stack idiom plus two moves:

```
        PUSH    ISP, {R0, R1, R2, R3, R4, R5, R6}   ; ST, PC already on the stack
        DATAI   R0, PI                               ; ISP: this process's stack pointer
        MOVEM   R0, PCB_ISP(R6)                      ; into its control block
        MOVE    R0, PCB_ISP(R5)                      ; the next process
        DATAO   R0, PI
        POP     ISP, {R0..R6, ST, PC}
```

**Handlers that call ordinary code: the carve.** Settled 2026-11-09. A handler that calls functions written to the C ABI needs R6 to be a kernel stack, and it cannot simply trust the R6 it arrived with. There is no banked stack pointer and exec mode does not relocate, so on an entry from user mode R6 is a user virtual address. Nor can ISP serve as that stack: idx 7 is the PC, so nothing addresses through ISP, and ordinary code would need a second calling convention. The PDP-11 answer, testing the saved U bit and loading a kernel stack pointer when it is set, has a race on J18. A higher level can interrupt between any two instructions, including before the outer handler has switched R6. The nested handler then sees U clear, because it interrupted exec code, and pushes through the user's R6 as a physical address. The PDP-11 has no such window only because it banks SP by mode.

The carve divides the process's one stack instead. On entry the handler lowers ISPLIM to M words below ISP and starts R6 at that floor: nested interrupts push their frames into the M-word gap above it, and ordinary code's frames grow down from it into the rest of the process's stack. On the way out ISPLIM goes back, and the handler's own POP restores R6. Nothing reads U, and no global is kept. Two shared routines do it, called through ISP after the handler has saved what it uses, R6 included:

```
KENTER: MOVE    R0, [PI+1]          ; ISP
        MOVE    R1, R0
        SUB     R1, [PI+2]          ; ISP - ISPLIM
        CAMLEU  R1, #M              ; skip if already carved: R6 is a kernel stack
         JRST   KCARVE
        MOVE    R1, [PI+2]
        PUSH    R6, {R1}            ; ISPLIM as it is, for KLEAVE
        POPJ    ISP
KCARVE: MOVE    R1, [PI+2]          ; the old ISPLIM
        SUB     R0, #M
        MOVE    R6, R0              ; R6 at the gap's floor, nothing pushed yet
        MOVEM   R0, [PI+2]          ; ISPLIM raised to it
        PUSH    R6, {R1}            ; the old ISPLIM, for KLEAVE
        POPJ    ISP

KLEAVE: POP     R6, {R1}
        MOVEM   R1, [PI+2]          ; ISPLIM back
        POPJ    ISP

handler: PUSH   ISP, {R0, R1, R2, R3, R4, R5, R6}
        PUSHJ   ISP, KENTER
        ...                         ; ordinary calls on R6
        PUSHJ   ISP, KLEAVE
        POP     ISP, {R0, R1, R2, R3, R4, R5, R6, ST, PC}
```

**Why it has no window.** A handler finds the stack already carved when ISP lies within M words above ISPLIM, and then uses the R6 it has. Otherwise it carves at its own ISP. Interrupts nest strictly, so a nested handler always returns before the code it interrupted resumes, and every handler leaves ISP, ISPLIM and R6 as it found them. An interrupt that arrives before the carve, between moving R6 and raising ISPLIM, or after ISPLIM is restored, therefore carves for itself below an R6 that has nothing live on it yet or any longer, and is gone before that R6 is used. One that arrives while the stack is carved pushes its frames into the gap and its ordinary calls below the current R6. The test that tells the two apart holds only while the process's whole stack is comfortably more than M words above its base ISPLIM, which any sensible stack is.

**The gap's size.** The bounded side gets the fixed budget. Levels nest only upward, so each level's handler is on the stack at most once: M covers seven levels' frames, the two-word entry plus what each saves plus KENTER's return, with a margin for a trap taken inside a handler. Seven levels saving all of R0–R6 come to 70 words. If nested frames ever cross into R6's region, ISPLIM catches it and the stack trap fires. R6 has no fixed budget and no check below, as for any exec-mode stack; a compiler that wants one emits it.

**What it asks of the rest of the system.** A handler that calls nothing, such as the UART handler above, does none of this and costs nothing. Because ISPLIM now changes at run time, it is part of a process's state: a context switch saves and restores it beside ISP, two more moves through PI. A system call that blocks inside ordinary code leaves its R6 frames above the ISP frames the switch pushes, and resuming the process restores both, so the one stack per process holds literally. Tested in tests/handler-tests.lisp: level 6 raised at every instruction boundary of a level-4 handler and level 7 inside that at sampled boundaries, all from a user loop whose R6 points at low core, with the naive U-bit check kept as a control that fails in exactly the window described.

Each device is a 16-word block in the I/O page (see I/O model); APR and PI are the top two blocks.

## I/O model

Memory-mapped, PDP-11 style, with the PDP-10's four-verb discipline kept as a convention and its mnemonics kept as macros. Settled 2026-10-26.

**Why memory-mapped.** Every instruction and addressing mode works on a device register, so a C driver is a volatile pointer, DDT examines a device the way it examines anything else, the emulator dispatches on address, and a device with eight registers is eight words. Privilege comes from the segment map: the page is physical and a user program reaches it only through a segment the kernel maps, which makes user I/O a kernel decision expressed in the one mechanism the machine already has. The PDP-10's I/O instructions were declined for the cost of reaching devices through four instructions only, and their lack of a clean answer for multi-register devices.

**The page.** 4K words at 10000–17777, between the two ROM banks, word-only, decoded in the FPGA to the device bus. It sits low rather than at the top so that the stacks, which grow down from the top of memory, and ISP, which resets to 0 and first pushes to 777777, never border a device register: a kernel stack underflow reads kernel data, not a device. The PDP-11 put its page at the top for a 16-bit sign-extension reason that does not apply here.

| Octal | Region |
| --- | --- |
| 0–7777 | ROM, low bank: low core and the Forth, vectors at 40–77 |
| 10000–17777 | I/O page: 256 blocks of 16 words |
| 20000–27777 | ROM, high bank: DDT and its symbol table |
| 30000 up | scratch page, kernel RAM, then user memory, stacks growing down from 777777 |

**The whole map, word by word.** Drawn 2026-11-05 for a full machine. Lines marked *planned* are designed but not yet built; the block buffer moves the kernel's variables and the dictionary up by 4000 when it arrives, from 30154 and 30165 today. Redrawn 2026-11-06 for the split ROM.

```
ROM, low bank, 0-7777, 4K words
  000000  JUMPA COLD
  000040  interrupt and trap slots, JUMPA @VEC+n     40-71
  000100  jump table: PK6WRD UP6WRD OCTEMT SIXEMT    100-114
          REMIT RKEY RKEYQ
  000116  IVECS, ICONS, COLD, the Forth              to 3543 today
          room for the Forth to grow                 to 7777

I/O page, 10000-17777, 256 blocks of 16 words
  010020  console key, block 1
  010040  UART receiver, block 2
  010060  UART transmitter, block 3
  010100  disk controller, block 4         planned
  017740  PI, block 254
  017760  APR, block 255

ROM, high bank, 20000-27777, 4K words
  020000  DDT                                        to 20473 today
          its symbol table                 planned
          room for DDT to grow                       to 27777

Scratch page, 30000-30077
  030000  CONTAB: CKEY CKEYQ CEMIT CBLOCK CRESUM     +0 to +4
  030005  MEMTOP                                     +5
  030006  DDTRAM                                     +6
  030010  VEC, one word per slot                     +10 to +24
  030025  DDTSAV: R0-R6, PC, ST                      +25 to +35

Kernel RAM, from 30100
  030100  TIB, 80 characters                         30100-30147
  030150  WBUF                                       30150-30153
  030154  RBLK, the block buffer           planned   30154-34153
  034154  RAMVARS, the kernel's variables            34154-34164
  034165  RAM dictionary, growing up to LIMIT
          (LIMIT is capped at 377777; above it, free)

Top of memory, for MEMTOP = 777777
  777277  DDT's RAM, at DDTRAM                       777277-777476
  777477  return stack, down from RSP = 777577       777477-777576
  777577  data stack, down from DSP = 777677         777577-777676
  777677  interrupt stack, down from ISP = 777777    to ISPLIM = 777677
```

The ROM is 8K words in two banks, settled 2026-11-06: the low bank, 0–7777, holds low core and the Forth, and the high bank, 20000–27777, holds DDT and its symbol table, with the I/O page between them. The 4K ROM was a challenge rather than a requirement, and DDT's symbol table, at three words a symbol, would not have fitted beside the disassembler. The earlier plan for 8K, moving the I/O page to 20000 for one contiguous ROM, is declined: it would have renumbered every settled device address, and the split gives DDT a bank of its own, which is the point of writing it to run anywhere. An OS copies the one bank, code and table together, with no boundary to find; neither half can grow into the other; and the Forth symbols in the table are the Forth's absolute addresses, still right wherever DDT is copied. The cost is that the scratch page and kernel RAM move up 10000, CONTAB to 30000 and the kernel's RAM to 30100, and that the image file holds 4K words of zeros where the I/O page is: harmless in the emulator, whose loader writes memory beneath the I/O routing, and a reason for two images or a segmented format once the banks are separate ROMs. Nothing addresses across the banks: the Forth reaches DDT only through IVECS's DDTENT and ICONS's RESTOR, full-address words, and DDT calls no ROM code. A third bank remains possible without moving anything. Estimated 2026-11-06: the low bank holds FOURTH's word set with about 1,000 words to spare, room for most of ANS Core and its smaller optional word sets.

**Blocks and the CSR.** Each device owns a 16-word block. Word 0 is its control and status register: READY at bit 17, so `SKIPL csr` is the poll; ERROR at bit 16; interrupt enable at bit 6; the device's interrupt level in bits 0–2, which is how a device is assigned a level. Word 1 is the data word. Words 2–17 are the device's own: DMA address and count for the disk and display, registers for CF, and so on. A data word is non-destructive to read; a device that consumes on read puts the take on a separate word or on an acknowledge bit, so a DDT examine never eats a character. The processor devices are the top two blocks of the page: APR holds LBASE, LLIM, HBASE, HLIM, the fault address and kind, and MEMTOP, the last physical address, read-only in word 6; PI holds the pending and enabled level masks in its CSR ISP in its data word and ISPLIM, the interrupt stack limit, in word 2. Neither block is ever mapped into a user segment.

**The UART, as the worked example.** The serial port is the first device after APR and PI, and its blocks show the convention in practice. Its shape is the DEC DL11 (KL11): the receiver and the transmitter are separate devices, each with its own block, so each has one READY, one enable, one level and one data word like every other device, with no second ready bit or second enable anywhere. No chip is modelled beyond that shape; the 16550 and its kin bring register maps no J18 software expects, and an FPGA UART is a baud generator, a shift register each way and a done flag with this block as its register front. Taking the receiver at block 2 of the I/O page, 10040: word 0, URCSR, has READY at bit 17 (a character is waiting), ERROR at bit 16 (framing, overrun or parity), interrupt enable at bit 6 and the level in bits 0–2, 4 by default. Word 1, URBUF, is the received character and may be read any number of times; the DL11 clears DONE on a read of RBUF and here nothing is cleared by a read. Word 2, URTAKE, consumes it when written with anything: READY drops and the device withdraws its request. Word 3, URBAUD, is the baud divisor, shared by both halves; in the emulator it sets how many cycles pass before the transmitter's READY returns, so print loops wait instead of taking an interrupt per instruction. The transmitter at block 3, 10060: word 0, UXCSR, has READY at bit 17 (the shifter is empty), interrupt enable at bit 6 and the level in bits 0–2. Word 1, UXBUF, transmits the character written to it; READY drops until the shifter empties, and with the enable set its return raises the level, so a print loop writes one character per interrupt and waits in between. Both halves default to level 4 and share slot 50, so the handler reads both CSRs and serves whichever is ready, as a PDP-10 handler does with CONSO; the kernel may give them different levels instead. A second character arriving before the take sets ERROR for overrun, which is why a receive handler takes before it stores; a handler that forgets the take sees the same level again the moment RTI restores PRI. The line carries eight bits: transmit drops bit 8 and receive clears it, the NIC's octet rule. The emulation behind the blocks is free: an input queue fed from the host's stdin or a pty, output to the host, and a poll between instructions and while waiting that turns host input into READY and a request. The handler, in the settled syntax, where CONI and DATAI are the MOVE macros:

**The processor blocks, word by word, and two emulator rules.** Settled by the device build, 2026-10-27. APR, block 255 at 17760: word 0 holds the fault kind in bits 0–2 (0 none, 1 fetch, 2 read, 3 write, 4 protected), and a 1 written to its bit 8 resets the machine, bit 17 being left free of READY's meaning; word 1 the fault address; 2 LBASE, 3 LLIM, 4 HBASE, 5 HLIM with the protect bit at 17, where a 17-bit limit leaves the room. PI, block 254 at 17740: word 0 reads the enabled levels at bits 1–7 and the pending levels at bits 11–17, bit 10+n for level n, so `SKIPL PI` is “level 7 pending”, and a write to it sets the enable mask only; word 1 ISP; word 2 ISPLIM. Neither block interrupts on its own behalf. An absent block reads zero and ignores a write, so a DDT examine of the page is harmless; a bus-timeout trap can be added later if driver typos want catching. The UART's divisor resets to 0, which means no timing: a character is delivered whenever READY is clear, so the port runs as fast as the handler takes characters and never overruns, and the transmitter is ready again at once; a nonzero divisor is cycles per character both ways, with overrun setting ERROR, which is what the tests set and what the FPGA's baud generator is.

```
URCSR=10040             ; receiver: READY 17, ERROR 16, IE 6, level 0-2
URBUF=10041             ; received character, readable any number of times
URTAKE=10042            ; write anything: consume it
URBAUD=10043            ; baud divisor, shared by both halves
UXCSR=10060             ; transmitter: READY 17 = shifter empty, IE 6, level 0-2
UXBUF=10061             ; write a character: transmit

UARTI:  PUSH ISP, {R0, R1}
        SKIPL @#URCSR           ; receiver ready?
         JRST XMIT              ; no: the transmitter raised the level
        MOVE R0, @#URCSR        ; CONI
        TRNE R0, 200000         ; ERROR clear? then skip
         JRST RXERR
        MOVE R0, @#URBUF        ; DATAI: the character, still in the device
        MOVEM R0, @#URTAKE      ; take it: READY and the request drop here
        MOVE R1, @#RXIN         ; ring-buffer in pointer, a byte index
        STB R0, (R1)+
        ANDI R1, RXMASK
        MOVEM R1, @#RXIN
        POP ISP, {R0, R1, ST, PC}   ; restore and dismiss in one instruction
XMIT:   ...                     ; next character of the output ring to UXBUF,
        ...                     ; or clear IE in UXCSR when the ring is empty
        POP ISP, {R0, R1, ST, PC}
```

**The console key.** Added 2026-11-10. The panel's interrupt switch, for a machine that has no panel: one device at level 7 whose only job is to reach the executive DDT whatever is running. It is block 1, at 10020; block 0 stays empty, so a stray reference to the base of the page finds nothing. Word 0, KYCSR, has READY at bit 17 while a press waits, interrupt enable at bit 6 and the level in bits 0–2, 7 by default. Word 1, KYTAKE, acknowledges the press when written with anything: READY drops and the request with it, as URTAKE does for a character, and a handler that forgets the take is re-entered the moment RTI lowers PRI. A press while one waits is the same press. There is no data word. In the emulator the key is a character on the console: ^Z, after ITS, where ^Z returns to DDT, taken out of the input before the UART sees it, so no program receives ^Z as a character. bin/j18 sets `susp undef` at a terminal so the host does not take ^Z for suspend; ^C still interrupts the emulator. Like every device it resets disabled, and PI's enable mask resets to 0, so the key reaches DDT only once something enables both, bit 7 of PI word 0 and bit 6 of KYCSR. A halted machine answers level 7 alone, so the key is also how a HALT is resumed; at a terminal bin/j18 passes `--wait`, which reports a halt and keeps polling instead of exiting, and sleeps through a WAIT, so there is a machine left to press it on. Through a pipe the emulator stops as before. What can still hold it off is exec-mode code that raises PRI to 7, which DDT and the stack trap do and nothing else should, clears either enable, or ruins ISP; user mode can do none of these.

**The disk controller.** Settled 2026-11-05. One block serves every medium: CF over IDE or SD over SPI in the FPGA, a library such as SdFat on a Teensy, an image file in the host emulator. Whatever sits behind it, software sees only these words, so the ROM's read and an OS's driver are written once. Block n of the dense format is sectors 9n through 9n+8 from the start of the device, so a card written by one implementation reads in all of them and an image file is a card copied byte for byte. The disk is block 4, at 10100. Word 0, DKCSR, has READY at bit 17 (idle, ready for a command), ERROR at bit 16 (the last command failed), PRESENT at bit 15 (medium in, read-only), interrupt enable at bit 6 and the level in bits 0–2, 5 by default. Data moves by DMA, so there is no data word: word 1, DKCMD, is the go word, as UXBUF is the transmitter's. Writing 1 reads, 2 writes, and READY drops until the command finishes; a command written while READY is clear is ignored, and DKCMD reads 0. Word 2, DKBLK, is the block number, one 18-bit word: 2^18 blocks of 4,608 bytes, about 1.2 GB, and a larger card is partly unused. Word 3 is reserved and reads 0, room for a high word. Word 4, DKADDR, is the DMA word address and word 5, DKCNT, the word count, 1–2048: a short read takes the start of the block, a short write zero-fills the rest. One command moves at most one block; reading several is a loop in software. A transfer leaves DKBLK, DKADDR and DKCNT as written, so a retry is a second write of DKCMD and DDT shows what was asked. Word 6, DKERR, read-only, says why ERROR is set: 1 no medium, 2 block out of range, 3 bad count, 4 read failed, 5 write failed, 6 write-protected, 7 DMA past MEMTOP; the next command clears it. Word 7, DKSIZE, read-only, is the capacity in blocks, valid while PRESENT is set. Words 10–17 read zero. With the enable set, READY's return raises the level; the ROM polls instead. A read is DKBLK, DKADDR and DKCNT, then 1 to DKCMD, then SKIPL DKCSR until READY, then a test of ERROR, and UBLOCK returns 0 or DKERR in R0. The emulator holds READY clear for a set number of instructions after a command, 0 meaning at once as URBAUD's 0 does; the tests set it nonzero, so a read that forgets to wait fails there and not first on hardware.

```
DKCSR=10100             ; READY 17, ERROR 16, PRESENT 15, IE 6, level 0-2
DKCMD=10101             ; write 1 read, 2 write; reads 0
DKBLK=10102             ; block number
DKADDR=10104            ; DMA word address
DKCNT=10105             ; word count, 1-2048
DKERR=10106             ; error code, read-only
DKSIZE=10107            ; capacity in blocks, read-only
```

**Network interface and its DMA contract.** The NIC is a 16-word block like the others, with transmit and receive descriptor rings in memory, each descriptor a buffer word address and an octet count. The contract the TCP/IP stack depends on is the shape of a frame in memory: one octet per 9-bit byte with bit 8 clear, octet 0 of the frame in the left half of the first word, ascending from there, and the count in octets, so an odd-length frame leaves its last right half zero. Transmit reads the same shape and ignores bit 8. Buffers sit in the low 128K words so `char *` reaches them. The consequences are what make a stock stack portable: a header struct of 1-, 2- and 4-byte fields overlays a frame at the same byte offsets as on the wire; `ntohs` and `htons` become a repack of two 9-bit halves to 8-bit halves, one shift and a mask, and `ntohl` and `htonl` the same over a pair; the one's-complement checksum sums repacked words; and an 8-bit STB produces exactly this shape, so a frame built in software needs no conversion. Nothing in the stack need know the byte is 9 bits except those four macros and the checksum. Under the emulator the device is backed by a host TAP interface, so the driver is written once for both. Settled 2026-10-26.

**The macros.** The PDP-10 verbs survive as assembler macros in reg-first order, at no opcode cost:

| Macro | Expands to | Meaning |
| --- | --- | --- |
| CONI reg, dev | MOVE reg, dev | read the CSR |
| CONO reg, dev | MOVEM reg, dev | write the CSR from a register |
| DATAI reg, dev | MOVE reg, dev+1 | read the data word |
| DATAO reg, dev | MOVEM reg, dev+1 | write the data word |

CONO takes a register where the PDP-10's took an immediate, since there is no store-immediate. A CSR bit is set or cleared in one instruction with IORM or ANDCAM, the PDP-11's BIS and BIC, since the memory-destination Boolean group was added on the reference tab.

```
tty:    .EQU    10700               ; block 70 of the page
        MOVEI   R0, 104             ; interrupt enable, level 4
        CONO    R0, tty             ; MOVEM R0, tty
        ...
wait:   SKIPL   tty                 ; READY is the sign bit
        JRST    wait
        DATAI   R0, tty             ; MOVE R0, tty+1
```

**What moved.** UIO leaves the status word, since there are no privileged I/O instructions for it to permit; bit 13 is spare. The I/O opcode is dropped, 32 of 64 spoken for. The privileged set is HALT and any use of ISP.

## Opcode budget

47 of the 64 opcodes are spoken for as of 2026-10-26: all 47 named by settled sections or reference-tab entries, none proposed, no placeholders, and 17 free; 6x is test-and-modify (TDZ, TDO, TDC), 7x at the top of the space is the system class (XCT, WAIT, SPL), and 47 is held for CMPB. The map is regrouped by first digit: 0 control, 1 move, 2 arithmetic, 3 test and skip and jump, 4 pairs and blocks, 5 memory twins of 2x in 2x's order, packed from 50; in 1x and 4x the low bit is the direction, even toward registers. Assembler aliases (POPJ, RTI, JUMPA, NOP, CAI and every mode-named variant such as ADDI) cost nothing, and so do groups whose aux picks the function (the shifts, the Boolean ops), which take one opcode each. Status: Settled = named by a settled section; Proposed = named by a proposed item; New = first listed here as a placeholder; Dropped = withdrawn, the opcode returned to the pool.

Opcode numbers and per-instruction entries are on the reference tab: Instruction set

| Opcode | Operands | What aux does | Status |
| --- | --- | --- | --- |
| MOVE | reg, op | variants: MOVN, MOVM, SWAB, EXCH, MOVEA; two codes spare | Settled |
| MOVEM | reg, op | variants: SETZM, SETOM, MOVNS; four codes spare | Settled |
| LDB | reg, op | width 8 or 9, signed, N = skip if nonzero | Settled |
| STB | reg, op | width 8 or 9; two bits spare | Settled |
| EXT | word reg (field in reg+1), desc | S = sign-extend, N = skip if nonzero; one bit spare | Settled |
| DEP | word reg (field in reg+1), desc | free | Settled |
| PACK (dropped) | reg, op | dropped: 8-bit LDB and STB and the disk controller cover the octet work | Dropped |
| ADD, SUB, ADC, SBC | reg, op | condition, tested on the result | Settled |
| MUL, DIV | reg pair, op | variants: IMUL, MULU; IDIV, DIVU, IDIVU | Settled |
| LSH, ASH, ROT, LSHC, ASHC, ROTC | reg, count | kind picks the mnemonic: LSH, ASH, ROT and the pair forms LSHC, ASHC, ROTC; direction by sign of count; two spare | Settled |
| AND, IOR, XOR, EQV, ANDCM, ORCM, SETCM | reg, op | function picks the mnemonic: AND, IOR, XOR, EQV, ANDCM, ORCM, SETCM; one spare | Settled |
| TDN (TRN by mode) | reg, op | condition tested on reg AND op, nothing stored: TDN, TDNE, TDNN, TDNA | Settled |
| CAM | reg, op | condition, signed; CAI by mode | Settled |
| CAMU | reg, op | condition, unsigned; CAIU by mode | Settled |
| SKIP | reg, op | condition; reg code 7 = test without loading | Settled |
| JUMP | reg, target | condition; aux 4 = JUMPA, aux 0 = NOP | Settled |
| AOS, SOS | reg, op | condition; reg code 7 = no load | Settled |
| AOJ, SOJ | reg, target | condition | Settled |
| JRST | disp12 | none: all 12 bits are the displacement | Settled |
| JFCL | mask, target | free | Settled |
| PUSHJ | stack, target | free | Settled |
| JSP | reg, target | free | Settled |
| PUSH | stack, mask | ninth mask bit (ST) | Settled |
| POP | stack, mask | ninth mask bit (ST) | Settled |
| DATAI, DATAO, CONI, CONO (macros) | reg, device | none: assembler macros over MOVE and MOVEM on the I/O page; the opcode is free | Dropped |
| SPEC (dropped) | reg | folded into the APR and PI processor devices, reached by the I/O set; the opcode is free again | Dropped |
| TRAP | n12 | none: 12-bit trap number | Settled |
| HALT |  |  | Settled |
| ADDM | reg, op | condition, tested on the new memory value | Settled |
| ANDM, IORM, XORM, EQVM, ANDCAM, ORCAM, SETCAM | reg, op | function picks the mnemonic; one spare | Settled |
| DMOVE | reg pair, op | DMOVN at aux 1; six spare | Settled |
| DMOVEM | reg pair, op | free | Settled |
| BLT | reg pair, end | BLTB at aux 1; six spare | Settled |
| DADD, DSUB | reg pair, op pair | condition, tested on the 36-bit result | Settled |
| SUBM | reg, op | condition, tested on the new memory value | Settled |
| DMUL | reg pair, op pair | free | Settled |
| DDIV | reg pair, op pair | result select: DDIV, DMOD, DDIVU, DMODU; four spare | Settled |
| XCT | addr | PXCT context bits: reads, writes in the user context; exec-only when nonzero | Settled |
| WAIT | none | none; exec-only | Settled |
| SPL | level | the level itself; exec-only | Settled |
| TDZ | reg, op | condition on the bits before clearing; TRZ by mode | Settled |
| TDO, TDC | reg, op | condition on the bits before setting or complementing; TRO, TRC by mode | Settled |

Three rules keep the budget honest. Every skip family uses aux 0 for "never", so its bare form is the plain operation and no separate opcode is needed. Opcodes whose aux is free (DEP, PUSHJ, JSP, JFCL, DMOVEM, DMUL), and the unused codes under MOVE and MOVEM, are the reserve: each can later host eight variants through aux as an opcode extension before a new opcode is spent. JRST and TRAP consume all 12 field bits and have no reg, mode, idx or aux.

### Naming

PDP-10 vocabulary on a PDP-11 skeleton, settled 2026-10-12. An instruction takes the PDP-10 name wherever one with the same meaning exists (MOVE/MOVEM, LDB, CAM and the condition suffixes, SKIP, JUMP, AOS/SOS, AOJ/SOJ, JRST, PUSHJ, POPJ, JSP, PUSH, POP, LSH/ASH/ROT, the Boolean set, DATAI/DATAO/CONI/CONO, JFCL), the PDP-11 name where only it has one (STB, ADC/SBC, RTI, TRAP, R0–R6, the operand syntax), and a new name only when neither does (the U of CAMU, the N of LDBN, EXT/DEP, PACK). TEST became TDN and SPEC was dropped, both by this rule.

Every operand instruction accepts an I-suffixed alias for the immediate mode (MOVEI, ADDI, CAIL, CAILU): an assembler spelling of mode 2 with idx 7 that costs no opcode.

Six borrowed names keep their spelling with a shifted meaning, accepted knowingly. SUBM is memory ← memory − R, where the PDP-10's was memory ← R − memory. DMUL and DDIV give 36-bit results where the KL10's gave a 72-bit product and took a 72-bit dividend. JRST is the one-word 12-bit relative jump and JUMPA the full-address one, the reverse of the PDP-10's emphasis. ADC and SBC are the two-operand add and subtract with carry, not the PDP-11's single-operand form. RTI is an alias for POP ISP, {ST, PC}, as POPJ is for POP with PC. JFL was renamed JFCL because it already clears the flags it tests, which is what the PDP-10 name says.

## Software targets

These aren't design decisions. They are what the machine should be able to run, and the yardstick for the open questions. No single OS is required: the aim is decisions that stay compatible with several, and Unix gets weight because it is the best-trodden path, with the most code, documentation and history.

### A Unix-like OS

PDP-11 Unix ran each process in 64 KB, and this machine addresses 256K words, so memory is not the limit. C's `char *` is a one-word byte index (see Byte addressing), so every pointer is one word and old code that assumes this ports cleanly. Each process gets up to 128K words of byte-addressable data, about 288 KB, which is generous next to the 64 KB + 64 KB of PDP-11 and Minix 1/2 processes.

### C ABI

The PDP-11's shape in C's terms, with two register arguments. Settled 2026-10-26.

**Types.** `char` is 9 bits, `CHAR_BIT` is 9, `char` is unsigned by default, and everything is sized in chars. The dialect is C89; there is no `long long`.

| Type | Bits | sizeof | Alignment | Held in |
| --- | --- | --- | --- | --- |
| char | 9 | 1 | 1 | low 9 bits of a register |
| short, int | 18 | 2 | 2 | one register |
| long | 36 | 4 | 2 | a pair, high word in Rn and low in Rn+1, the same order in memory |
| `char *`, `void *` | 18 | 2 | 2 | byte index, word × 2 + half |
| other object pointers | 18 | 2 | 2 | word address |
| function pointers | 18 | 2 | 2 | word address, never converted to `void *` |

These are the PDP-11's numbers, char 1, int 2, long 4, pointer 2, so sizeof-dependent code ports as it stands. A cast between an object pointer and `char *` or `void *` is one shift each way. Division truncates toward zero and the remainder takes the dividend's sign, which is what DIV does, so `/` and `%` are one instruction each; `>>` on a signed value is ASH; overflow wraps and V is ignored. Structs pack chars two per word with everything else word-aligned, are returned through a hidden pointer in R0 with the real arguments shifted by one, and `offsetof` is in bytes.

**Pointer and integer conversions.** A pointer converted to an integer yields its byte index, whatever it points to: `char *` and `void *` already hold one, and an object pointer is shifted left once. An integer converted to a pointer is read as a byte index: it becomes a `char *` or `void *` as it stands and an object pointer by one shift right. Function pointers are the exception and convert as word addresses with no shift, since code may sit above 128K words and nothing indexes bytes through one; small integer constants cast to function pointers, such as SIG\_DFL and SIG\_IGN, are unaffected. The rule makes the integer-address idioms of old Unix and Minix correct as written, `vir_bytes`, `phys_bytes`, `vir2phys`, pointer differences and `(unsigned) p & 1`, at a cost of at most one shift per conversion, and a pointer round-tripped through an integer comes back equal. All of it lives in the compiler's conversion code and nowhere else: no program ever sees a word address as an integer, and nothing outside the compiler needs to know the rule exists. Minix 2's kernel, mm and fs carry about 257 such casts, concentrated in system.c and mm/exec.c, and all of them come out right without a line changed. Settled 2026-10-26.

**Registers.** Every register is an argument register or a callee-saved one, and with seven the count has to be the PDP-11's rather than System V's: four argument registers would leave one survivor across a call, and a loop that calls anything would spill on every iteration.

| Register | Role | Saved by |
| --- | --- | --- |
| R0, R1 | arguments 1 and 2; the return value; a `long` in the pair | caller |
| R2, R3, R4 | callee-saved | callee |
| R5 | frame pointer; callee-saved when the compiler omits the frame | callee |
| R6 | stack pointer; PUSHJ pushes the return address here | balanced |

Arguments beyond the second go on the stack right to left, so the third is at the lowest address, and the caller pops them after the call. A `long` argument takes R0:R1 whole; one that does not fit in the registers left goes to the stack whole, never split. Pairs are sequential, since MUL and DIV take any Rn with Rn+1. For a call to a variadic function the caller pushes two empty words after the stack arguments, directly above the return PC, and the callee stores R0 and R1 into them in its prologue; every parameter then has a home in order from 2(R5), and va\_arg walks one contiguous list. C89 requires the prototype with its ellipsis in scope at every such call, so the caller always knows; a long first parameter fills both slots, as it fills R0:R1. The frame below the arguments is the non-variadic one shifted by two words. A va\_list is a word pointer, never a char\* or void\*: every argument occupies whole words, so va\_arg steps by the argument's size in words and reads the word it reaches, and the compiler's stdarg code never converts between a byte index and a word address. A byte-index va\_list would need a shift at every va\_arg, and the generic form that reuses the pointer value under the argument's type would read the wrong word. The Forth uses R5 as its data stack and R4 as IP; those are that program's conventions, not the ABI's.

```
variadic callee after prologue:    non-variadic:
  0(R5) saved R5                     0(R5) saved R5
  1(R5) return PC                    1(R5) return PC
  2(R5) parameter 1, stored from R0  2(R5) argument 3
  3(R5) parameter 2, stored from R1  3(R5) argument 4
  4(R5) argument 3, pushed by caller
  5(R5) argument 4
```

**The frame.** Pre-decrement push, R5 pointing at the saved registers:

```
        3(R5)   third argument          ; and up
        2(R5)   return address          ; pushed by PUSHJ
        1(R5)   saved R5
        0(R5)   saved R4                ; R5 points here
       -1(R5)   first local             ; and down, R6 at the bottom
```

```
f:      PUSH    R6, {R4, R5}        ; the callee-saved registers f uses
        MOVE    R5, R6              ; frame pointer
        SUBI    R6, 3               ; three locals
        ...
        MOVE    R0, 3(R5)           ; the third argument
        ...
        MOVE    R6, R5              ; drop locals
        POP     R6, {R4, R5, PC}    ; restore and return

        PUSHJ   R6, f               ; the call
        ADDI    R6, 2               ; caller pops two stack arguments
```

A leaf that uses only R0 and R1 is a body and a POPJ. No alignment rule beyond words. No red zone: interrupts never touch the user stack, since they use ISP, but a signal delivered by the OS might. The frame pointer is kept by default for DDT's stack traces and omitted where the compiler can prove it unneeded.

**What the ABI does not decide** is where text and data go. The compiler emits them as separate sections and the linker places them: text at 400000 and data at 0 for a user process under an OS, both at physical addresses for a standalone or ROM program in exec mode. Same object code, two link maps.

### C compiler

Settled 2026-10-27: the C compiler for the Minix port is pcc, the Portable C Compiler, with a J18 back end. cl-compiler continues as the learning thread and is not on the port's critical path; the back end's shapes are expected to feed ideas back into it.

**Why pcc.** Its front end and middle pass already accept the whole Minix 2 tree: K&R definitions with register parameters, unions, enums, brace initializers, function-pointer tables, stdarg. Word addressing is a front-end feature, not a retrofit: `WORD_ADDRESSED` routes pointer scaling through the target, `offcon` and the byte-pointer conversion templates carry the char\*/void\* rule, and `CHAR_UNSIGNED` is a one-line switch. Its PDP-10 target, the only word-addressed one, had drifted; revived in a scratch copy on 2026-10-26 (patch at \~/src/pcc-pdp10-revival.diff, six files, +488/-147), it compiles 407 of 419 Minix files across kernel, mm, fs, inet and the lib subset; the rest are floating point, which NOFLOAT removes, and source issues identical on the pdp11 target. lcc was the alternative and hardwires eight bits per byte in some twenty places of its front end.

**What the back end is.** One case line in configure.ac and a directory arch/j18 of six files, about 3,000 lines, structured on pdp11 (the healthy small-register target) with the word-addressed pieces taken from the patched pdp10:

- macdefs.h: this section transcribed. Sizes char 9, short 18, int 18, long 36, pointer 18; `CHAR_UNSIGNED`, `WORD_ADDRESSED`; registers R0–R6 with R5 as FPREG, R6 as STKREG, R2–R4 callee-saved, sequential pairs for long; limits and alignments.
- code.c: the ABI. bfcode moves the two register arguments to temporaries and places stack parameters from 2(R5); a variadic callee takes every parameter from the stack slots. funcode loads R0 and R1, pushes the rest right to left, and reserves the two empty words before a variadic call. efcode handles struct return. The stdarg builtins use a word-pointer va\_list.
- local.c: clocal (parameters and automatics onto the frame, pointer conversions per the pointer rule), offcon, ninval for initialized data with byte-index constants for char\* and void\*, myp2tree.
- local2.c: prologue and epilogue, the operand printer for X(R), @X(R), #X and @#X, and the helpers the templates name by letter: byte and halfword access, struct copy by BLT, call cleanup.
- order.c: offstar and notoff. A byte index with a displacement is a legal operand on J18, since LDB and STB take an indexed operand, so this is simpler than the PDP-10's byte pointers.
- table.c: 150 to 200 templates, each a tree pattern, operand shapes and types, register needs, and the assembly text. Most are one instruction. A missing one is reported as "Cannot generate code" naming the node, which is the work list.

**Order of work.** macdefs.h and the register table first: the compiler then builds and starts complaining. Then leaf loads and moves, arithmetic, compare and branch, calls, and the conversions; the Minix tree is the test, a count that goes up. Output is assembly for the J18 assembler; the object format and a linker are still open.

**Where the ABI reaches into the compiler.** Three places, each now with a named home in the back end: pointer conversions (clocal and the PCONV templates), the variadic slots (funcode and bfcode), and the word-pointer va\_list (the builtins). Everything else is ordinary C89 that any target needs.

### Other systems: ITS and friends

An ITS-like system is just as legitimate, and in some ways a better fit. It has no C compiler as a target, so the `char *` decisions simply go unused, at no cost. Systems built on assembler, BCPL, Lisp or Forth think in words and touch bytes only when they choose to. ITS also used DDT as its command interpreter, so DDT in ROM becomes the start of the user interface, not just a fallback debugger. Its job tree, word-oriented files and SIXBIT names suit an 18-bit word, and packed SIXBIT is already EXT/DEP work.

### A system of its own

Minix is a serious target and the first one. The bigger goal beyond it is a system of J18's own: not quite ITS and not quite anything else, built on its own design and decisions. This is a direction, not a settled design. Logged 2026-10-31.

**Microkernel and ITS are not in tension.** In Minix the Unix personality lives in user-space servers such as PM and VFS, not in the kernel, so a different set of servers on the same kernel makes a different system. An ITS-style naming server is a VFS replacement that the kernel never sees. ITS's own system services would benefit from user space for the same reasons any service does: crash isolation, restarting a failed server, and developing drivers without a reboot. ITS already had the beginnings of this in the JOB device, which let a user job implement a device that other jobs opened by name. Being ITS-like is also no commitment to everything ITS provided. Its kernel was small, and much of what made ITS what it was came from what users could add freely and run concurrently. In a microkernel, that is just running another server.

**What ITS-like means at the core.**

- DDT is the top-level superior. The debugger is the shell, one keystroke from inspecting whatever is running.
- The job tree. A superior can stop, examine and modify its inferiors, and that is where DDT's power comes from. The kernel primitives this needs are ones a microkernel already has: stop a process, copy into and out of it, and set its registers. The job tree is therefore a process-server design, not a kernel change.
- Devices sit at the top of the namespace, and users add more as servers.
- PCLSRing. A system call interrupted midway is backed out or completed, so a job can be stopped, examined and resumed at any point. This is separate from the hardware rule that faults are not restartable (see Protection and privilege). It constrains how kernel calls and server requests block and restart, so it has to be designed in early.

**DDT as the shell.** This is the idea that is hardest to explain, because readers arrive expecting a shell to mean Bash and a debugger to mean GDB, two separate programs. Here there is one program. DDT runs at the top level, and a command is a job loaded as DDT's inferior. That is the same relationship any process has to its own DDT, so the shell and the debugger are not two modes or two tools. A way to picture it: a Bash in which every command runs under a GDB that never exits, where the GDB is the Bash. The consequences:

- **A failure stops; it does not end.** A job that faults is held, not killed, with its registers, memory and symbols at the failing instruction. Investigating it means examining that held job, not reproducing the failure under a debugger later. This is the default reading of the fault rule in Protection and privilege, which lets the OS kill the process or hand it to its DDT; here the shell is that DDT.
- **Pipes are no exception.** A pipeline is a superior wiring its inferiors: it creates the stages, connects each one's output to the next one's input, and starts them. A channel is just more of an inferior's state for the superior to set. Every stage stays an inferior, so DDT can stop the whole pipeline, examine any stage, and see the data sitting between two stages and how far each got before continuing. A Unix shell can do none of this, because it keeps no hold on its stages.
- **The gap is the command language, not the model.** DDT's syntax is terse and built for examining and depositing. As a shell it needs a small grammar for running and wiring jobs, and for command files. Nothing in the model resists one. ITS's DDT simply never grew one far.

The cost is a future consideration, not a ROM one. The ROM's Forth and DDT are this arrangement in small, which makes them the first instance of the idea rather than a fallback.

**IPC cost is real but can be contained.** L4 showed that slow IPC was a design failure of the first-generation microkernels, not an inherent cost. Four measures keep the cost down:

- Short messages travel in registers, so a short call copies nothing. The ROM entry rule is this idea in small.
- Rendezvous is synchronous, so the kernel keeps no message queues or buffers.
- Bulk data moves by grant: the server receives a handle to the client's buffer and copies once, however many servers the request passes through.
- Requests are coarse: a line, a block or a name lookup, never a character.

**File names.** ITS names a file with FN1 and FN2, one 36-bit SIXBIT word each. Its versions are a convention on a numeric FN2, which spends the extension to get versions. TENEX, TOPS-20 and VMS kept name, extension and version as separate fields, and that is the model here. On J18 a six-character name takes two words, as Forth headers already do, so FN1 and FN2 take four words. The lookup key is (FN1, FN2, version), and `>` means the highest version of FN1 FN2. PK6WRD and UP6WRD already pack and unpack exactly these name words for any parser.

The layout is open:

- **ITS style:** everything lives in the directory entry and a lookup is one read. ITS links still work in this layout, because an ITS link names another file's name, as a symbolic link does.
- **Unix style:** a directory entry holds only a name and a file number, and the rest lives in a per-file record. The Unix hard link, two names for one file, needs this split.

A sketch of the split: a 6-word entry (FN1, FN2, version, record number) and a record of about 8 words (mode, owner, group, a 36-bit date, length, and the block map). Each is rounded to a power of two so that indexing is a shift.

**Protection: integrity, not privacy.** Privacy, meaning not reading what isn't yours, is optional by design. ITS's openness, with everything inspectable, is part of what it was. Integrity is different: a stray deposit should not take down everyone. ITS had little integrity protection, and that was mostly social, not technical. The community was small and everyone could see everyone, newcomers were taught the norms, and a crash was cheap. On this machine the likeliest offender is its owner at 2 a.m., so the guard rails mainly protect the owner from their own mistakes. The rules:

- Reads are open and writes are scoped.
- Authority follows the job tree: a job may modify its own subtree. The kernel and the servers belong to no user's subtree.
- Privilege is a deliberate step, not a wall. Someone who really wants to poke the system can ask to, and the guard rail is there to stop accidents, not determined people.

The segment scheme already supplies the mechanism.

**No root.** An all-powerful superuser is ambient authority: the power comes from who you are, not from what you hold. That makes every privileged program a path to all of it, so the protection is only as strong as the weakest of them. This is the confused deputy problem scaled up to the whole system. Two sets of systems settled the answer, though mainstream systems never adopted it:

- Plan 9 has no superuser on the file server, and its per-process namespaces make privilege a matter of what is in your namespace.
- Capability systems make authority a handle you hold. KeyKOS, EROS, seL4, Capsicum and Zircon work this way.

Here authority is your subtree, the handles to the servers you hold, and your job's namespace. Something must still own the hardware, but that is the kernel, which is code and not an account. Escalating to it takes a kernel bug, not a mistake in any one of many privileged programs.

**Ownership waits for enforcement.** Owner and group words protect only when the OS is the only way to reach the disk. That means the OS owns CBLOCK, keeps the ROM block entry away from user code, and never maps the I/O page into a user segment. Until that holds, owner and group words are labels. Mode bits such as write-protect and don't-delete are cheap and guard against mistakes without any security model. The file record reserves an owner word, left zero until an OS can enforce it.

### J18, Everywhere

This is a future line of work, not scheduled: show that the J18 runs comfortably on most hosts one would care to put it on from the late 1980s onward. The goal is a portable C emulator, plus a small adapter for each platform. Logged 2026-11-01.

**Why it is feasible.** The 18-bit word is why this works. An 18-bit word fits in a 32-bit host integer with 14 bits to spare, so every add, compare and shift is one native operation plus a mask. Only the pair operations need more, such as MUL's 36-bit product and DADD, and those take two host words. A PDP-10 on the same host pays two words for every operation. Memory scales the same way: 256K words at one 32-bit longword each is 1 MB, against 2 MB for a PDP-10 stored in 64-bit words.

**What a host needs.** A host needs two things: a 32-bit integer and a flat address space. Both became ordinary in the late 1980s with the 386, the 68020 and 68030, and the ARM2. That is where running the J18 became easy. Early-1980s hosts can run it, but not without a lot of work.

**The portable core.**

- It is written in C89, and a word is an `unsigned long`. C89 guarantees `long` is at least 32 bits, so a word fits on every conforming compiler, including the 16-bit-`int` compilers on DOS and the early Amiga.
- Pair operations use two longs. `long long` is an optional fast path where C99 is available, so the core needs no `<stdint.h>`.
- Memory size is a build parameter, as `:memory-words` is in the Lisp emulator. A small host runs the same memory map with a lower top (see Protection and privilege, Nonexistent memory).

**The platform layer.** It is three adapters, matching the J18's devices. The UART is host character input and output, or a real UART on a microcontroller. CF/IDE storage is a file or a flash region. The timer is whatever tick the host has.

**Conformance.** The Lisp emulator is the reference. Both emulators run the same ROM image and test programs, and their traces are compared. The FiveAM vectors are exported as data, so the C emulator is checked against them rather than trusted.

**Rough tiers.**

- **Full 256K words:** a 386 with a DOS extender, 68020 and 68030 machines, the Archimedes.
- **About 128K words:** an Amiga 500 or Atari ST with 1 MB, and the RP2350, with 520 KB.
- **Tens of K words:** the RP2040, with 264 KB. This is the appliance configuration under Firmware.
- **Possible, but slow:** an 8088 or 286 PC in real mode. 1 MB of words crosses 64K segments, so the core needs huge pointers.
- **A toy only:** 8-bit hosts with 64 KB, such as the 6502 and Z80, with bank switching.

### TLS and the web

TLS is slow but usable: a handshake should take seconds, not hours. Published X25519 key exchange on 8- and 16-bit microcontrollers takes roughly 5–15 million cycles, which is about a second at 10 MHz. Checking a certificate chain adds a few seconds. ChaCha20-Poly1305 for bulk data needs only adds, rotates and XORs, and should run at tens of KB/s. What it relies on:

- **MUL gives the full 36-bit product** in a register pair. This matters most for public-key speed; without it the figures above get several times worse.
- **ADC/SBC** for bignum carry chains, already settled. 16-bit limbs in 18-bit words leave 2 spare bits, so a multiply-accumulate loop can defer carry propagation.
- **An entropy source** for key generation, part of the I/O design.
- **Constant-time MUL and branches**, if side channels matter.

### CF and IDE storage

The SBC6120 has it easy, because 3 bytes are exactly 2 twelve-bit words. Here, 18-bit words and 8-bit bytes only line up every 72 bits: 9 bytes = 4 words, and 9 sectors (4,608 bytes) = 2,048 words exactly. There are three ways to store data:

| Packing | Waste | Holds 18-bit words? | Cost |
| --- | --- | --- | --- |
| Dense: 9 bytes per 4 words, 2,048-word blocks of 9 sectors | none | yes | a shift gearbox, best placed in the FPGA disk controller so DATAI returns whole words |
| 3 bytes per word, 6 bits used of each | 25% | yes | simplest, no gearbox |
| One octet per 9-bit byte, via 8-bit LDB and STB | 11% | no, only 16 of 18 bits | interchange with FAT and PC files |

The third option can't hold executables or any full 18-bit data, so a native filesystem needs one of the first two. Settled 2026-10-25: the dense format for the native filesystem, with one multi-sector read per block, and octet-per-byte for foreign files. The packing happens in the disk controller: its block in the I/O page carries a DMA address and a word count, it reads nine sectors and writes 2,048 whole words, and software never sees octets. Settled 2026-10-26.

Dense layout, the SBC6120 trick at a different ratio. Each 9-bit byte is an octet plus a ninth bit (bit 17 or bit 8). A group of 4 words is written as its 8 octets in order, then a ninth byte gathering the 8 ninth bits. For each word, in order: set aside the left half's top bit and write its low 8 bits as a byte, then do the same with the right half. The set-aside bits fill the ninth byte from the left, so its first two bits belong to the first word, the next two to the second, and so on. Built from the bottom, that is a shift left by 2 and an add of each word's pair, in word order. Nothing ever straddles a byte boundary: the octets are what an 8-bit STB already produces, and only the gathered byte needs shifts. Settled 2026-10-25.

### Firmware: Forth and DDT in ROM

The boot ROM is a Forth system, in the tradition of Sun's OpenBoot, and the ISA already suits it:

- **Stacks by convention.** R6 is the return stack and R5 the data stack, as the ABI already says.
- **One-instruction NEXT.** With R4 as the interpreter pointer, direct-threaded NEXT is `JUMPA @(R4)+`, mode 3, the same trick PDP-11 Forths used with `JMP @(IP)+`.
- **Strings and I/O.** `LDBN` and `(R)+` give tight string loops, and DATAI/DATAO reach the console UART and the CF card directly.

DDT also lives in ROM, so a debugger is there even when storage is broken, much as the PDP-10 always kept DDT close at hand. A few thousand words for DDT plus Forth is a small ROM. From the Forth prompt you can examine and deposit memory, enter DDT, or read a boot block (one 2,048-word block, nine sectors) to start an operating system. Settled 2026-10-26.

What the ROM is, and is not. The Forth is a machine Forth, not an ANS system: about seventy words, the inner interpreter with DOES>, the outer interpreter, the defining words, one wordlist, single-precision arithmetic on the native MUL and DIV, `BEGIN UNTIL` and `IF ELSE THEN` for control, a block read from CF, and `.` `.S` `WORDS` `DUMP` because a monitor without them is not one. Pictured numeric output, the mixed-precision division tower, DO loops, vocabularies, MARKER and file words are left out; anyone who wants them defines them. The estimate is about 1,100 words for the Forth, so Forth plus DDT fit in the 4K ROM with room. The opcode table lives in ROM because the DDT disassembler needs it, and ROM DDT deposits octal. The inline assembler is not in ROM: it is pure Forth over that table, `OP`, `FLUSH` and the mode words, and loads from a block or is typed in. The editor and anything larger are loadable too.

This is the design's scaling thesis in one image. The ROM is the same in every instantiation. The smallest is a C emulator on a microcontroller such as a Raspberry Pi Pico 2, with the ROM image and a few tens of K words, meant as an appliance that is programmable at the prompt even when no other software exists and never meant to boot an operating system. The largest is an FPGA with the full 256K words, CF storage and a terminal, where the same ROM reads a boot block and hands the machine to a kernel. Between them, a machine Forth with a loadable assembler covers the appliance case without pretending to be the operating system case: if a program needs the assembler's speed, that is the sign it wants an OS underneath it.

Placement: the ROM sits low in memory, and the PC resets to 0 and runs straight on from there, as on the Z80. ROM and ISP stay apart, because ISP resets to 0 too and its first push wraps to the top word. The kernel runs unrelocated, so it still sees the ROM and DDT stays reachable after boot. User processes are relocated and have their own address 0. Settled 2026-10-25.

Two DDTs, as on the PDP-10. The ROM copy is the executive DDT, like TOPS-10's EDDT: it runs in kernel mode and is entered from the console or by a privileged kernel call, so it can examine the whole machine. A user program gets its own DDT in its own address space, debugging only that process. The OS can load it by copying the ROM image into the process, so no separate disk copy is needed. Console entry is the level-7 interrupt (see Interrupts and traps); the user DDT runs in the process's own segments, and a breakpoint in a shared write-protected high segment needs the OS to give that process a private copy first, as TOPS-10's SETUWP did. Settled 2026-10-26.

Vectors: fixed two-word slots in low ROM, one per interrupt level and trap, as the KA10 kept fixed low-core slots. An interrupt pushes ST and PC to ISP and jumps to its slot. Each slot holds `JUMPA @VEC+n`, relative deferred (mode 7, idx = PC), which jumps to the handler address in word n of a RAM table the OS fills in. The OS owns its handlers at the cost of one extra memory reference per interrupt. Seven levels and the 40–77 slot map are in Interrupts and traps. Settled 2026-10-25.

### Forth conventions

Settled 2026-10-27. The ROM Forth is FOURTH (the ITS Forth in MIDAS) carried over, and these are the points where the machine forces a choice. Everything not listed here is FOURTH's.

**Threading.** Direct. A thread is a list of code-field addresses and NEXT is `JUMPA @(IP)+`. A code field is code: a CODE word's machine instructions begin there, and a colon definition's is `JSP R0, DOCOL` followed by the thread, two words since the JSP is PC-relative with an extension. DOCOL is `PUSH RSP, IP` / `MOVE IP, R0` / NEXT; DOCON, DOVAR and DODOES likewise receive the body address in R0. EXIT is `POP RSP, IP` / NEXT. EXECUTE is `MOVE R0, TOS` / `POP DSP, TOS` / `JUMPA (R0)`. Subroutine threading was considered and declined: the ROM Forth is a pre-boot environment and speed is not what it is for.

**Registers.** FOURTH's W earns no register here. Under direct threading it is live only from the JSP into DOCOL and its siblings, and the two other uses in the kernel (MATCH and EXECUTE) are a scratch register's work. The scratch registers nonetheless have fixed names where the kernel needs one, settled 2026-10-28: R0 is BODY, the register every code field's JSP links through: the JSP leaves the address after its own two words, which is the body (cfa+2), so DOCON reads (BODY), DOVAR hands over BODY itself and DOCOL loads IP from it, no offsets. It was first called LNK and renamed the same day, since LINK and LNK a letter apart point in opposite directions, back along the dictionary and forward into the word; R1 is the DOES> thread link, loaded by the parent's JSP R1, @#DODOES; R2 is W wherever FOURTH's W survives, in MATCH and EXECUTE. R2 because it has to be one of them and the kernel takes scratch registers from the lowest up, nothing more. EXECUTE is therefore MOVE W, TOS / POP DSP, TOS / JUMPA (W), the register being free to choose since the code field's own JSP sets BODY.

| Register | Role |
| --- | --- |
| R0, R1, R2 | scratch, dead between words; named where a role recurs: R0 BODY (code-field JSP link, holds the body), R1 DOES> thread link, R2 W (MATCH, EXECUTE); R0:R1 and R1:R2 are the pairs MUL, DIV, EXT and DEP need |
| R3 | TOS, the cached top of the data stack |
| R4 | IP, the interpreter pointer |
| R5 | DSP, the data stack pointer; points at the second item |
| R6 | RSP, the return stack pointer; also the PUSHJ stack for subroutines inside CODE words |
| R7 | ISP, the machine's interrupt stack, never the Forth's |

Nothing passes between words in R0–R2, and every CODE word that consumes the top ends with `POP DSP, TOS`. A division goes through scratch, since DIV on TOS would pair R3 with IP: `MOVE R0, TOS` / `IDIV R0, (DSP)`, quotient in R0 and remainder in R1. IMUL writes only R, so `IMUL TOS, R0` is fine. R6 as RSP coincides with the C ABI's stack pointer, so a CODE word can PUSHJ R6 into a C leaf routine; nothing depends on it.

**Stacks.** Both grow down, because PUSH decrements and then stores. With TOS in R3, the second item is at `(DSP)` and the third at `1(DSP)`, the offsets FOURTH uses. The return stack is RSP's alone; interrupts use ISP.

**Headers.** FOURTH packs flags, length and link into one word because the PDP-10 has halves. The J18 link is a full word, and the match key still needs the length, so the length has a word of its own and the flags ride in it. Aligning entries to steal bit 0 of the link was considered and rejected: that word exists either way, so the alignment would buy nothing and cost a mask on every link fetch.

```
HEADER: 400000 immediate | 200000 smudge | 000037 length    word 0, the match key
        LINK                                                  word 1, previous header's word 0; 0 ends the chain
        .NAME |FIND  |                                        words 2–3, the first six characters, SIXBIT
CFA:    JSP R0, DOCOL        or the CODE word's instructions  word 4
```

**FIND's answer, settled 2026-10-29.** `FIND ( c-addr -- c-addr 0 | xt 1 | xt -1 )`. Nothing found leaves the address and 0. Found leaves the xt, which is the code field's *address*, header + 4, never its contents, and then **1 when the word is immediate, -1 otherwise**: the standard's values, and the ones the kernel returns. The test is the sign of header word 0: 400000 is bit 17, so the flags word is negative exactly when the word is immediate, and `SETO TOS / SKIPGE (H) / MOVN TOS,TOS` yields the flag with no mask. Length and name are matched by addressing the buffer off TOS, `(TOS)`, `1(TOS)`, `2(TOS)`, against header words 0 with 400000 cleared, 2 and 3, each pair through one scratch register, since CAM compares a register with memory. FIND uses two scratch registers and never touches the return stack.

The constants are FOURTH's. FIND compares word 0 with the immediate bit cleared against the sought length, then the two name words, and follows `1(H)` on a mismatch; a smudged word never matches because its length word is corrupted, and SMUDGE toggles it with XORM. MATCH's trick survives as `ASH T, -20`: the immediate bit becomes −2, and SETCM yields the 1 or −1 FOURTH returns above the cfa, which is `4(H)`.

**Cells and bytes.** A cell is 18 bits. Character addresses are byte indices, twice the word address, so C@ and C! are LDB and DPB and string loops step with `(R)+`. A double is a pair, high word at the lower address as DMOVE has it; UM\* and UM/MOD are MULU and DIVU on a pair, so FOURTH's shift loops and their registers disappear. \* is IMUL and / is IDIV, the single-word forms: MUL and DIV write the pair (R, R+1), and from TOS that pair reaches IP. / is floored, as FOURTH's is, settled 2026-11-03: IDIV truncates toward zero, and a nonzero remainder whose sign differs from the divisor's takes one from the quotient; MOD follows the same rule. In-line branch operands are the absolute address of the cell to execute next; FOURTH's −1 is gone because `(IP)+` steps after the fetch.

**The code field is always the absolute form.** `JSP R0, @#DOCOL` assembles to `050370 DOCOL`: a constant first word and the routine's address second. Never the PC-relative `JSP R0, DOCOL`, whose second word would differ for every child. So `>BODY` is `2 +` for everything that has a body, CREATE lays down `050370 DOVAR` and `(DOES>)` changes only the second word, and SEE or DDT tells a word's kind by comparing that second word with DOCOL, DOVAR, DOCON or a DOES> address. The kernel writes the spelling once, in a macro the defining macros share, because `@#X` (absolute, one level) and `@X` (through the word at X, two levels) are two characters apart and the PDP-10 reader's instinct runs the wrong way.

**DOES>.** The child's code field is `JSP R0, @#PDOES`, where PDOES is `JSP R1, @#DODOES` inside the parent's thread, followed by the DOES> thread. DODOES is `PUSH RSP, IP` / `MOVE IP, R1` / `PUSH DSP, TOS` / `MOVE TOS, R0` / NEXT: R1 is the thread, R0 the child's body. The classic DTC trouble, a call that leaves the body address on a hardware stack, does not arise because JSP links through a register. A thread therefore contains machine code in exactly one place, the JSP after `(DOES>)`; `(DOES>)` stores IP into LATEST's second word and EXITs, so the parent's own thread never runs into it. A deferred word's code field can be `JUMPA @body`, two words and no DODEFER, which only DTC allows. Against ITC the cost is one word per definition and the gain is NEXT in one instruction; ITC would need the same register at NEXT that DTC gets from the JSP.

**The dictionary spans ROM and RAM.** The ROM holds the kernel's entries, chained among themselves and ending in 0. LATEST and HERE are RAM cells, set at cold start to the ROM's last header and to the start of the RAM dictionary; the first word defined at the console goes at HERE with its link into ROM, and FIND walks from RAM into ROM without knowing where one ends. A ROM word's body is read-only, so every variable the kernel owns (STATE, BASE, >IN, #TIB, LATEST, HERE and the rest) lives in a RAM cell and the ROM word's body holds that cell's address. The ROM word is therefore a constant whose value is that address, and its code field is DOCON, PUSH DSP, TOS / MOVE TOS, (BODY) / NEXT: fig-Forth's USER variable with an absolute address in place of the offset. The cells are laid out by the table of initial values: an entry's offset from INITS is its cell's offset from RAMVARS, the VAR macro names the entry (VAR |BASE|, XBASE, IBASE) and computes RAMVARS+IBASE-INITS for the body, and a variable without a table line is an undefined symbol at assembly rather than a wrong cell at run time. A CREATEd word's body is in RAM and is the data itself, so DOVAR, its code field, pushes BODY: PUSH DSP, TOS / MOVE TOS, BODY / NEXT. Changed 2026-11-04 from one DOVAR serving both, with CREATE laying down a pointer to a cell allotted just after: that cost a word per RAM variable and would have given every DOES> child a pointer for a body. RAM from 30000 upward: the console table and the top-of-memory cell, the kernel's variables, the terminal input buffer, then the RAM dictionary growing up; the stacks come down from the top of memory, and UNUSED is DSP − HERE. The dictionary stops at LIMIT, a RAM cell COLD sets once to the bottom of the return stack, S0 − DSTKL − RSTKL, capped at 377777 (to be lowered by DDT's 200 words of RAM, planned 2026-11-05): DP holds a byte address, and byte addresses reach only the low 128K words, so on a larger machine the Forth leaves the words above alone. ENSURE ( n -- ) aborts with DICTIONARY FULL when HERE + n would pass LIMIT; (HEAD) and ALLOT call it, while , and C, do not. LIMIT, HERE and DP are addresses that may exceed 377777, so every compare among them is unsigned. Settled 2026-11-04. Cold start copies that table from ROM to the cells with one BLT (MOVEI SCR1, INITS / MOVEI SCR2, RAMVARS / BLT SCR1, RAMVARS+\[INITE-INITS\]-1); a dictionary walk that reads each variable's value from the word after its body was shown and declined for the offset bookkeeping it asks of the reader. Nothing defined at the console is expected to survive: a power cycle clears RAM, and an operating system that boots will overwrite everything above the ROM. That is the design, not a defect; a definition worth keeping is typed into a block and LOADed, which is what BLOCK and LOAD are in the ROM list for. Settled 2026-10-28.

**BLOCK and LOAD, planned 2026-11-05.** BLOCK ( u -- a-addr ) only reads, into one 2,048-word buffer fixed in the kernel's RAM after WBUF (RBLK=RAMP, RAMP=RAMP+4000), so the dictionary starts 2K words later. The buffer sits low because TIB and DP hold byte addresses: one placed under the stacks could fall out of their reach on a large machine, and fixing it costs COLD no arithmetic. A RAM cell holds the number of the block in the buffer, −1 for none. Asked for that number again, BLOCK returns the buffer without reading; otherwise it calls @CBLOCK with the number in SCR1 and RBLK in SCR2. CBLOCK returns 0 in R0 on success and nonzero on failure, a change to its contract. BLOCK stores the new number only on success; on failure it stores −1, since a failed read may have left the buffer partly written, and aborts with a message. UPDATE, FLUSH and BUFFER stay out of the ROM; writing belongs to whatever is loaded. LOAD ( u -- ) saves TIB, #TIB, >IN and BLK, points TIB at the buffer as a byte address, sets #TIB to 4,096 and >IN to 0, stores u in BLK and runs INTERPRET. WORD and PARSE already stop at TIB + #TIB, so a block needs no end marker. On return LOAD restores the four and, when BLK is nonzero, calls BLK @ BLOCK again: a nested LOAD has overwritten the buffer, and that re-read is the whole cost of nesting. BLK 0 means the terminal, so block 0, the boot block, is never LOADed. QUIT stores RTIB*2 in TIB and 0 in BLK on entry, so an abort in mid-LOAD cannot leave ACCEPT typing over a buffer whose cell still names a block. The emulator has no disk yet; a scratch build points CBLOCK at a reader that fills the buffer with known text, which tests the cache, the error path and nested LOAD, while the ROM's UBLOCK stays HALT 3.

**ROM word list, the working list of 2026-10-27.** 104 words under FOURTH's names (recounted 2026-11-02; first given as 105), held to unless cut: nucleus LIT BRANCH 0BRANCH EXIT EXECUTE (DOES>) (."); stack DUP DROP SWAP OVER ROT ?DUP >R R> R@ DEPTH; memory @ ! C@ C! +! , C, ALLOT HERE; arithmetic + - \* / MOD /MOD UM\* UM/MOD NEGATE 1+ 1- 2\* 2/ AND OR XOR INVERT LSHIFT RSHIFT; compare 0= 0< = < > U<; terminal KEY KEY? EMIT CR SPACE TYPE ACCEPT; outer interpreter WORD FIND NUMBER INTERPRET QUIT ABORT COUNT >IN TIB #TIB BASE STATE LATEST BL; defining and compiling : ; CREATE DOES> VARIABLE CONSTANT IMMEDIATE \[ \] LITERAL ' \['\] ." ( ; control IF ELSE THEN BEGIN UNTIL AGAIN WHILE REPEAT; numbers out . U. .S; monitor DUMP WORDS ? DDT; blocks and boot BLOCK LOAD BOOT. Out, with what replaces each: pictured numeric output (. divides recursively), the DO family (BEGIN UNTIL with a counter), vocabularies (one list, LATEST), mixed precision and doubles (from UM\* and UM/MOD), S" and ABORT" (." stays), MARKER INCLUDE CASE POSTPONE RECURSE 2SWAP MIN MAX and the other comparisons (typed in or loaded from a block). PICK, NIP, TUCK, 2DUP, 2DROP, 2OVER, 0>, 0<>, <>, U> and ABS were cut here and built anyway, a few words each, along with TRUE, FALSE, DP and PARSE, which ( is built on. At about ten words each the list is about a thousand words of the 4K; anything added from here must be needed before a block can be read.

**Characters are bytes, settled 2026-10-31.** A Forth c-addr is C's `char *`: the byte index, word address × 2 + half, so C@ is `LDB TOS, (TOS)`, C! is an STB, and a string pointer means the same thing in the Forth, in C, in Minix and in DDT. A c-addr is therefore not an a-addr. HERE and the cells are word addresses, a string built in the dictionary takes a `2*` to become a c-addr, and CHARS and CHAR+ leave ANS's single address unit. The TIB holds 80 characters in 40 words and the TIB variable holds its byte address; >IN and #TIB count characters. WORD and NUMBER read with LDB. WBUF's own cells (the count, two SIXBIT words and the pointer) stay words, the pointer holding a byte address. A byte operation's `X(R)` displacement is a word base, so stepping a byte address back one is an SOS on the register, never `-1(R)`. PK6WRD and UP6WRD take a byte address on the ASCII side; the SIXBIT side is unchanged, three characters to a word and two words to a name, a format of its own and not reduced ASCII at another width. The dictionary is byte-granular, settled 2026-11-03: DP holds the byte address of the next free byte, so C, stores there and adds one. , ALLOT and HERE first round DP up to the next whole word; ALLOT counts in words, and HERE is that word's address, so DP @ is the next byte and HERE the next cell. A word half-filled by C, keeps its other half as RAM left it. Rejected: one character per cell, FOURTH's choice and plain ANS, at twice the space for every string and with a `char *` that would mean something else in the Forth alone.

### DDT and the Forth

Settled 2026-10-27. DDT is a machine-code program, not a Forth program, so that the ROM image copied into a process serves as the user DDT. Direct threading makes the two meet without coupling them:

- **An execution token is a go address.** `xt$G` starts the word: a CODE word's instructions, or the JSP into DOCOL and NEXT walking the thread. Single-stepping shows a Forth word running at the machine level with no help from the Forth.
- **A breakpoint on a word is a breakpoint on an address**, planted in the first word of its code field, and every call from any thread stops there.
- **The Forth's DDT word is a CODE word** whose body pushes TOS, so the whole data stack is in memory, and executes TRAP with DDT's reserved number, 40 for now (while nothing else traps, DDTENT does not read the number back), which makes entry from the Forth and entry from a trap one path. Proceed is RESUME, which returns to the instruction after the TRAP, and the word falls into NEXT. The console key reaches DDT by the same entry, through KEYENT in slot 56 (2026-11-11). Settled 2026-11-05, replacing a plain jump.
- **DDT cannot call a word**, since a word ends in NEXT, not a return. To execute an xt it lends a two-cell thread, the xt followed by BACK, a CODE word that traps back into DDT with the stacks as the word left them, and sets IP to it. That needs the Forth's register roles, R3 to R6, and nothing else about the Forth.

**The console table.** What keeps the copy honest is that ROM DDT and the Forth would otherwise talk to the UART blocks directly, and a user process cannot. Both go the same way instead, through one table in the first words of RAM above the I/O page, the ROM's scratch page, at a fixed address the OS knows; each call is one relative-deferred PUSHJ. Cold start fills it with the ROM driver's addresses before it touches the terminal, so the Forth depends on nothing it did not set up itself, which is already true of its stacks. Entries: KEY, KEY? and EMIT (polled UART in ROM; read, poll and write system calls in the user copy), BLOCK (the CF block read; a block call or an abort stub), and RESUME (reload the save area and `POP ISP, {ST, PC}` in ROM; a resume-with-context call in the copy). The OS repoints the table when it installs the copy, and may repoint the ROM DDT's own console at its tty driver after boot, so the executive DDT keeps working once the UART is the kernel's. The Forth becomes runnable as an ordinary user program for the same reason. A program that scribbles the scratch page takes the console with it, so DDT's entry from the console key rewrites the ROM defaults into the table before it prints anything.

**DDT entry is a convention, not a vector.** DDT has one entry address and a save area of its own in the scratch page: R0 to R6, PC and ST, nine words at DDTSAV, CONTAB+25 through +35, after VEC. The fixed address lets the trap entry store each register with a plain MOVEM, with no register needed to hold a base. Whoever enters DDT fills the save area first and jumps there. In ROM, the handler for DDT's reserved TRAP number, the trace trap and the console key fill it from the ISP frame. Under an OS, the kernel delivers a user breakpoint or trace trap by filling the same save area from the context it holds and entering the copy at the same address. DDT reads and edits the save area, and proceed goes through RESUME, the one operation a process cannot do for itself. The T bit is in the user's half of ST so a user DDT can single-step its process; reflecting trace and TRAP-number traps from user mode to the copy, rather than treating them as errors, is the OS's obligation and belongs to its design. DDT's other RAM, its variables, the breakpoint table, an input line and a stack of its own (the program's RSP may be what failed), is 200 octal words wherever DDTRAM, CONTAB+6, points. COLD places it under the return stack, at DSP − DSTKL − RSTKL − 200, and sets LIMIT below it so the dictionary cannot reach it; an OS sets DDTRAM to the copy's RAM as it repoints the console table. DDT never works the address out for itself, which would tie it to the Forth's stack sizes. Settled 2026-11-05.

The two live in separate source files and grow separately. The ROM build's Forth source names the spot with `.INCLUDE`, and neither file need know the other's internals. DDT starts at 20000, the start of the ROM's high bank (moved 2026-11-06 from 4400, where it shared the 4K ROM with the Forth), and has the bank's 4K words for its code and symbol table. Only COLD's TRAP vector and the console table name DDT's address, since the copy must run anywhere, and the assembler refuses to place a word where one already stands. Settled 2026-11-05. This brings `.INCLUDE` forward from deferred to needed for the ROM build.

## Open questions

- [x] Byte addressing: settled 2026-10-25 as B, with a one-word `char *` and byte data in the low 128K words of each process.
- [x] Bit numbering: settled 0 = LSB on 2026-10-11.
- [x] Register map: settled 2026-10-11 as R0–R6 general, PC and ISP dedicated.
- [x] Skip length: settled 2026-10-11, a taken skip advances by the decoded length of the next instruction.
- [x] Unsigned compares: settled 2026-10-11 as CAMU, one opcode, U after the condition (CAMLU, CAILU).
- [x] Result-skips: settled 2026-10-25 on ADD, SUB, ADC and SBC only.
- [x] LDB spare aux bit: skip if nonzero, LDBN. Settled 2026-10-11.
- [x] Operand order: reg first always; MOVEM and STB give the store direction. Settled 2026-10-11.
- [x] EXT/DEP: settled 2026-10-25 as register field operations on a register pair, with the descriptor as the operand: p in bits 11–6 and s in bits 5–0, so stepping past the last field goes negative.
- [x] Interrupt and trap vectors: settled 2026-10-25 as fixed low ROM slots, each jumping indirect through a RAM table. Level count and slot map settled 2026-10-26: seven levels, slots at 40–77 octal (see Interrupts and traps).
- [x] Native disk format: settled 2026-10-25 as the dense layout, 9 bytes per 4 words in 2,048-word blocks, with octet-per-byte for foreign files. Packing in the disk controller by DMA, settled 2026-10-26.
- [x] MUL and DIV: settled 2026-10-26, 36-bit product and dividend in a register pair, PDP-10 shape. The entropy source moves to the I/O design.
- [ ] Disk partition offset (raised 2026-11-05): block 0 of the dense format is sector 0 of the device, which collides with a card that also carries a FAT partition for foreign files. When interchange arrives, a base sector held by the controller and invisible to software would cover it, set by the implementation or a configuration word outside the 16 software sees.
- [ ] Lisp type tagging (raised 2026-10-27): an 18-bit pointer fills an 18-bit word, so a Lisp must choose where types live. Options: BIBOP, type by address range as MacLisp did, leaving fixnums and pointers full width and untagged, which suits the segmented space; low-bit tags from alignment, since a two-word cons leaves bit 0 free, giving 17-bit immediate fixnums and matching the flavour of the C pointer rule (byte index one bit wider than a word address); or boxing everything, as the 4K PDP-1 Lisp did. Not urgent: a cons is two words, CAR and CDR are one MOVE each, and 128K data words hold 64K conses, a KA10-scale Lisp. Decide before a Lisp runtime is written, since the garbage collector and the C ABI's pointer conversions both depend on it.

Not yet discussed: interrupts and traps, I/O, privilege modes.

## Decision log

| Date | Decision |
| --- | --- |
| 2026-11-11 | The ROM answers the console key. COLD enables level 7 in PI and the key in KYCSR just after the BLTs, safe because PRI resets to 7 and nothing arrives before SPL 0. Slot 56 is KEYENT, in low core: it takes the press at KYTAKE first, so $P cannot re-enter it, saves R0 and R1 around a BLT that rewrites the console table from ICONS, and jumps to DDTENT with JUMPA, since DDT's bank is out of JRST's reach. The frame is TRAP's, so DDT's save area and $P work unchanged, and ^Z now reaches DDT from a running Forth or a HALT. A second press inside DDT waits at PRI 7 and re-enters on $P. MEMTOP and DDTRAM are not restored. A test runs the ROM, scribbles CEMIT, presses ^Z and proceeds. |
| 2026-11-10 | At a terminal the emulator keeps a halted machine up. bin/j18 passes `--wait` whenever it puts the terminal in raw mode: a halt is reported as before, with a line saying ^Z presses the console key and ^C exits, and the emulator then polls the devices instead of exiting, so the key can resume the HALT through level 7; a WAIT is slept through until an interrupt rather than reported as a stop. ^C while halted exits with 130. Through a pipe, and from the tests, which call the driver without the option, a halt or a WAIT stops the run as before, so a scripted run cannot hang on HALT 0. A budget counts instructions across the waits. |
| 2026-11-10 | The console key is a device (I/O model, "The console key"): block 1 at 10020, level 7 by default, KYCSR with READY, enable and level as every CSR has them, and KYTAKE at word 1 to acknowledge a press, as URTAKE does; block 0 stays empty. In the emulator the key is ^Z, after ITS, taken out of the console's input before the UART sees it, and bin/j18 sets `susp undef` at a terminal so the host does not suspend on it. It reaches DDT only once COLD enables level 7 in PI and the key in KYCSR, both of which reset to 0; a halted machine answers it, so it resumes a HALT. Exec-mode code at PRI 7, with either enable cleared or with ISP ruined, can still hold it off; user mode cannot. The ROM's side, the enables in COLD and a slot-56 entry that takes the press and joins DDTENT, is next. |
| 2026-11-10 | DDT's `$]` and `$[` step one word forward and back, whatever the word holds, and type it in padded octal: line feed steps by an instruction, which on the J18 is not always a word, and an extension word is otherwise never shown. Each deposits first as line feed does, refuses a step past MEMTOP or around the ends of memory, sets INSLEN to 1, and leaves the location open; a line feed after it goes back to symbolic typeout from the next word. The point is the PC-relative modes: an immediate such as `ADD R0,#33` shows its extension word in full, but a relative operand types out as its target, and the offset stored there cannot be read off at a glance. ITS defines `$[` and `$]` to open the location at the left half of $Q, which means nothing for an 18-bit word with no half-word addresses, so the names are free in substance; `$$[` and `$$]`, ITS's effective-address forms, keep their meaning and are left for it. Backquote, the one plain key the ITS manual never mentions, was declined as a stretch to reach. DDT's bank holds 1,254 words, 2,842 free. |
| 2026-11-10 | DDT's `=` types a value in octal, as ITS's does: its argument, or with none $Q, the last word typed out. It neither opens nor closes a location, so one left open can still be deposited in. The two cases print differently, which ITS's do not: an argument, a number typed in, prints without leading zeros, `1234=` giving 1234; $Q, a machine word, prints all six digits, 000037, because the J18's instruction fields fall on octal digits, so a padded word reads field by field, opcode in the first two digits and register, mode, index and aux one digit each. A bad argument is refused as `/` refuses it: a digit outside the radix is N, more than six digits L. |
| 2026-11-10 | DDT types an opened location out as an instruction: `/`, line feed and `^` all print through TYPOUT, and a word that is no instruction prints in octal. TYPOUT records the instruction's length in INSLEN, 1 unless one of the three routines that read the extension word counts it to 2, and line feed steps by it, so it passes over an extension word instead of typing it out as an instruction. `^` still steps back one word, since a word cannot tell whether it is an extension word: going up from a two-word instruction shows the extension word above it. Line feed after a deposit steps by the length the old word typed out with. TYPOUT reads one word past the one opened, which matters only beside a device register with a read side effect. DDT's bank holds 1,169 words, 2,927 free. |
| 2026-11-10 | DDT typeout is complete: every instruction prints as the disassembler prints it, all 32,768 words of the typeout test exact. Format 0's operand dispatches on the mode through one of two tables, chosen by the index: the register column for 0–6 and the PC column for 7, whose reserved slots go to octal, so the dispatch refuses them itself as well as the operand check. An offset prints signed, as `-10(R1)`; an immediate or absolute word prints unsigned, as `#777777`; a PC-relative operand prints its target, the extension word added to the address after the instruction's two words. Typeout is not yet called from DDT's commands. ddtdis.s is 482 words, leaving DDT's bank 2,938 free. |
| 2026-11-09 | DDT typeout prints the register, a register mask, and the 12-bit operands. TYPOUT runs four phases in turn: the operand check, which sends a reserved specifier or a refused immediate to octal; the mnemonic; the register; the operand, dispatched on format. A mask lists every register it names, never a range, and an empty mask prints `{}`. A 12-bit number prints in octal, and a 12-bit target as the absolute address: the field sign-extended and added to the address of the word after the instruction. CTX and SPL print their level. PARTF, kept in DDT's RAM, records whether a part has printed, so a later part takes a comma and the first a space. Format 0's operands are still stubs, leaving 13,919 of the typeout test's 32,768 words wrong, all of them a missing operand; 18,849 are exact. |
| 2026-11-09 | Handlers that call ordinary code carve the process's one stack (Protection and privilege, after One interrupt stack per process). The PDP-11 answer, testing the saved U bit and loading a kernel stack pointer, is declined: with no banked SP, a higher level arriving before the outer handler has switched R6 sees U clear and pushes through the user's R6 as a physical address. Instead KENTER, called through ISP, lowers ISPLIM M words below ISP and starts R6 at that floor, so nested frames fill the gap and ordinary code grows down below it; a stack already carved, ISP within M of ISPLIM, keeps its R6. KLEAVE restores ISPLIM and the handler's POP restores R6. No U test and no global; M is bounded by seven levels' frames and guarded by the stack trap; R6 has the rest of the stack, unchecked. ISPLIM becomes per-process state, saved and restored by the context switch. A handler that calls nothing pays nothing. Demonstrated in tests/handler-tests.lisp from a user loop with R6 at 50: level 6 at all 295 boundaries of level 4 clean, level 7 inside it clean, the full sweep being 98,235 trials, and the naive check failing at exactly the six boundaries before R6 is switched, 53 words of low core overwritten. Raised by the Protos session's handler design. |
| 2026-11-09 | j18as reports sizes. The summary line's total is the image's length, gaps included: the ROM's 9,199 words hold 2,863 placed, the rest being the gap for the I/O page. An assembly of more than one file or 4K block now also lists the words each source file placed, with the addresses it spans, and the words placed and free in each 4K block, so code can be weighed against a bank's ceiling as it is written. Blocks are fixed 4K ranges, since the assembler knows nothing of banks; they line up with the ROM's two. `-q` omits the report. Demonstrated on the ROM: lowcore.s 173, kernel.s 1,683, ddt.s 316, ddtops.s 360, ddtdis.s 331; block 0 holds 1,856 words and block 20000 1,007, leaving 3,089 free. |
| 2026-11-08 | Typeout separates the parts of an instruction with a bare comma, MIDAS style and the ROM's own: `ADD R1,#5`, `PXCT 2,(R1)`, `PUSH R6,{R0,R1,PC}`. The Lisp disassembler and so the listings follow, and DDT's typeout matches them; the assembler accepts either spacing. In DDT, the first part after the name takes a leading space and each later one a leading comma, which takes a flag: whether a part has printed depends on the path through the earlier phases. Corrected 2026-11-09; this row first said no flag was kept. |
| 2026-11-08 | DDT's typeout begins, in rom/ddtdis.s, the mnemonic phase complete. TYPOUT takes the instruction's address in R0 and keeps three registers for the whole of it: DESC (R2) the descriptor, IWORD (R3) the word, IADDR (R4) the address, for the extension word; R0 and R1 are the printing registers. It dispatches on the aux kind through KINDTB, eight entries, so kind 7 needs no test of its own: DVAR prints slot+aux, DCOND the name then the condition letters and a U for kind 2, read back from DESC rather than kept in a flag, DCTX XCT or PXCT, DLVL the name, DPLN the name, testing aux only in the operand format. PRNAME prints a slot's two words through SIXWRD, which prints one SIXBIT word, stops at the first zero letter and preserves R2 and R3. A word that is not an instruction, found at any depth before the first character goes out, goes to NINS, which resets the stack to TYPOUT's entry level from TYPSP and prints the word in octal without leading zeros, ITS-style, then returns to TYPOUT's caller. Checks that only the operand phase would reveal, a reserved specifier and a refused immediate, are to be made at the outset, before anything prints. The typeout test runs now and fails on what has a register or an operand, 17,984 of 32,768 words, and will fall as the remaining layers go in. |
| 2026-11-08 | Typeout never spells an I-form, as settled 2026-10-26 and missed when DDT's tables were generated: the I-forms are the hand's abbreviation, accepted by the assembler, and typeout writes what they abbreviate, the plain name with the immediate as `#` in the operand, so `ADDI R1, 5` types out as `ADD R1, #5` and `CAIL R0, 7` as `CAML R0, #7`. The Lisp disassembler follows (word-mnemonic is the plain spelling), and so the typeout test. A store, EXCH or MOVEA on an immediate assembles and traps, and types out as written; an immediate the assembler refuses, on a target or a pair, is data. In rom/ddtops.s the immediate rule in bits 9–8 is now 0 accepted, 1 refused; the stem slots (CAI, TRN) and OPNOIM are gone: 149 name slots, 298 words. |
| 2026-11-06 | The ROM carries no symbol table for now. `.SYMTAB` works and stays in the assembler, but the ROM's own symbols are worth little to DDT on a machine where the program being debugged, and its symbols, live in RAM, and the table would cost 1,185 words of the high bank. When symbols arrive, DDT finds a table through three cells, its start, the start of its equates and its end, rather than through the labels, so cold start can point them at a ROM table and a loader at a program's table in RAM, in the same three-word format; several tables at once, as ITS DDT kept, can grow from that. Putting the ROM's table back is the one line `SYMTAB: .SYMTAB SYMHK,SYMEND` at the end of ddt.s. |
| 2026-11-06 | DDT's instruction tables are generated: isa/ddt-tables.lisp writes rom/ddtops.s from isa/table.lisp (bin/j18ops), so typeout cannot drift from the assembler and the Lisp disassembler. OPDESC is one word per opcode, every field an index for DDT to dispatch on through a small table of offsets rather than compare: format in 17–15 (operand, mask, 12-bit number, 12-bit target for JRST, none), aux kind in 14–12 (variant, condition, condition then U for CAMU, context for XCT/PXCT, level for SPL, plain, 7 not an instruction), reg rule in 11–10 (print, omit when 7, never, as a number for JFCL), immediate rule in 9–8 (none, name then I, the stem in the next slot), and the first name slot in 7–0. CAMU's U became an aux kind to give the format its third bit, which JRST's target needed. OPNAME holds the names as two-word SIXBIT slots, the condition letters first at OPCOND, a variant group as eight slots with zeros where reserved, runs shared where they repeat: 151 slots, 302 words. OPNORG and OPNOIM, zero-terminated, list opcode×8+aux for the register left unwritten (JUMPA, SETZM, SETOM) and the refused immediates (EXCHI, MOVEAI). Only the operand format has an aux field; elsewhere the low bits are a mask or a number, aux counting as 0 except as SPL's level. Opcode 0 is not an instruction to DDT: a word below 10000 prints as a number, as does anything that is not an instruction, ITS-style, where the Lisp disassembler writes ILLEGAL or .WORD. Tests: the file is current; the assembled tables, decoded field by field, name all 1,024 opcode, aux and immediate forms as word-mnemonic does and list the same unwritten registers; and DDT's typeout routine, TYPINS by +ddt-typeout+, called with R0 at the instruction, RBP and P set, by PUSHJ P, is compared with isa/disassemble over 32,768 first words, every opcode with every aux, mode and index, register and extension varied. That one skips until TYPINS is in the ROM; against a stub it ran in a second, returning every time. |
| 2026-11-06 | Assembler: `.SYMTAB HK,END` lays down DDT's symbol table, three words an entry, two SIXBIT words of the name then the value. Labels first, by value, for typeout's nearest-below search; then the equates, the `=` symbols with APR and PI, by name, from HK; END after the last. Equates are half-killed by place: DDT reads them on input and never prints them, so DSTK=50 cannot appear where 50 is typed out, and no flag word is needed. A consequence to watch: the scratch-page names (CONTAB, MEMTOP, DDTSAV) and the device registers are `=` symbols, so typeout will not use them either; a marker for half-killing, MIDAS's `==` being the precedent, would let `=` symbols print. Aliases and macro-private `$` names have no entry. Sized at the end of pass one and filled at the end of pass two, so an equate set from a later symbol is counted and has its final value; hence it must end the image, a word or label after it being an error. Names keep six characters, as instruction-set.md settled 2026-10-27, and two that agree in six are refused, naming both. The listing shows one entry a line, named. On today's ROM, `SYMTAB: .SYMTAB SYMHK,SYMEND` at the end of ddt.s gives 344 labels and 51 equates, 1,185 words from 20474 to 22735, leaving the high bank about 2,600 words. Not yet in ddt.s. Tests: layout and order, aliases and privates left out, a forward equate, six characters and collisions, the end-of-image rule (1088/1088). |
| 2026-11-06 | Assembler: JRST's range check narrowed to what the field holds. The displacement is 12 bits, signed, 2048 words back and 2047 forward, as the emulator decodes it and this document has said since 2026-10-11; the assembler accepted 4096 back and 4095 forward and masked the excess away, so a JRST 2048–4095 words off assembled without error and went elsewhere (a test JRST of 2561 words ran backward into an illegal instruction). instruction-set.md, which gave the wider figure, is corrected, and a test pins both edges. The ROM was not affected, its longest JRST reaching 297 words; it matters now that DDT has a 4K bank to grow in. |
| 2026-11-06 | The ROM is 8K words in two banks: low core and the Forth at 0–7777, DDT and its symbol table at 20000–27777, the I/O page between them unmoved. DDT's ORG becomes 20000, CONTAB 30000 and the kernel's RAM base 30100; everything else in the scratch page and the kernel's RAM is defined from those. The earlier plan, the I/O page to 20000 for a contiguous ROM, is declined: it renumbers every settled device address, and the split gives DDT a bank of its own to be copied whole, with neither half able to grow into the other. Nothing addresses across the banks, DDT calling no ROM code and the Forth reaching DDT through IVECS and ICONS. The image now spans 0–20473, 8,508 words, the I/O page's 4K zeros included, which the emulator's loader writes beneath the I/O routing. Demonstrated: MEMTOP at 30005 reads 777777 and DDTRAM at 30006 777277, 20000/ shows DDTENT's PUSH, a deposit at 300000 holds, `$P` returns with `.S` intact; the suite passes 1063/1063. Map table, word-by-word diagram, low-core paragraph and DDT placement updated. |
| 2026-11-06 | DDT starts code: `addr$G` stores addr in the saved PC, DDTSAV+7 (the save area copies the frame, R0–R6 then PC and ST), and leaves through RESTOR, so the other registers go back as saved. GOTO echoes the G, runs CHKNUM before the argument test so a token of bad digits reports N, refuses a bare `$G` with `?` until there is a start address to default to, and refuses an address above MEMTOP with M, since a jump past the top would fault on the first fetch with no DDT trap to catch it. DDTSAV is a scratch-page address, reached with `@#`, not an offset from RBP. Demonstrated: `0$G` cold-starts the machine, `.S` then showing `<0>`; on a 64K machine 200000$G gives ` M ?` and 177777$G jumps. Also, bin/j18 now clears icrnl with icanon and echo, so the Return key reaches the UART as CR (15), as an ITS terminal's did, and line feed is Ctrl-J: before, the tty turned every Return into LF and DDT stepped through memory on each one. ACCEPT already ends a line on either. |
| 2026-11-06 | DDT walks memory: line feed opens the next word and `^` the one before, each first depositing a typed value into the open location, as in ITS. Return, line feed and `^` dispatch separately and share DPOSIT, a PUSHJ'd routine: CHKNUM, then the store through LSTADD only if a location is open and a value was typed. Return then closes the location; line feed and `^` start a fresh line and open their address through DTAIL, which prints it in six digits, `/` and a tab and joins SOUT, recovering the address from R2, which DDTPT6's full turn leaves whole. Line feed opens `.+1` even when nothing is open, so walking on after Return works. Neither wraps: line feed from 777777 (AOSN finding zero) and `^` from 0 (tested before the SOS, since a signed test after it would refuse the whole upper half) give ` M ?`; a smaller machine's top is refused by SOUT's guard. `^` echoes itself; Return and line feed print a fresh line instead. Demonstrated: 300000/ 5 then line feed stores 5 and opens 300001, 7 then `^` stores 7 and opens 300000 showing 5; 400001/ then `^` opens 400000. |
| 2026-11-06 | DDT's number checks are one routine, CHKNUM, called by `/` and Return: N for a bad digit, L for more than six, POPJ when the number is good. Its errors leave by JRST and never return, so GETKEY now begins with MOVEA P,DSTK(RBP): every path into GETKEY is top level with nothing pending, and putting the stack back there drops whatever an error left, as ITS DDT's top level did. DDTRST, itself PUSHJ'd, cannot do it. Measured: P stands at 777346, the empty stack less DDTKEY's pending return, after one error, three or fifty; before the reset each refused number left a word behind. The kernel's register names are visible in ddt.s through the .INCLUDE, so DDT spells its own: RSP for RBP sent P up 50 words a keystroke. |
| 2026-11-06 | DDT deposits with Return. A location is open from a successful `/` until Return or an error: OPENF, kept after LSTVAL with the cells that outlive a command, is set beside the store to LSTADD, below the MEMTOP guard, so a refused open leaves nothing open, and is cleared by Return and by the error tail, never by DDTRST, which runs after every open. Return and line feed both reach DCRLF for now. It checks the token first (N for a bad digit, L for more than six), so a mistyped value is refused on its own line and a token of nothing but bad digits cannot slip past the argument test; then starts a fresh line; then, only if a location is open and a value was typed, stores DNUM through LSTADD; then closes the location and resets. SLASH's second half, from the guard on, is labelled SOUT, where line feed and `^` are to join with the next address in R0, by JRST: errors leave through WUTNE and never return, so a PUSHJ'd shared check would need WUTNE to reset P to DSTK(RBP). Demonstrated: `300000/` then 1234 and Return stores 1234; 89, 1234567, a bare Return and a value with nothing open store nothing. The emulator accepts stores into ROM, so a deposit over ROM looks as though it took; on hardware it will not. |
| 2026-11-06 | DDT guards a fetch and tidies its errors. `/` refuses an address above MEMTOP with ` M ?` before touching LSTADD or LSTVAL, so a refused open leaves `.` and `$Q` as they were; the compare is CAMLEU against the scratch page's MEMTOP, unsigned since addresses from 400000 up are negative to CAM, and on a full machine it never fires. The I/O page is not refused: an absent block reads zero and the present devices read without side effects, so examining device registers is allowed. Errors are one macro, `ERR label,"c"`, expanding to a load of the letter into R2 and a JRST to ERRTL, which prints a space and the letter and goes on to WUTNE: three words an error and the tail once. The error code (the ERR lines, ERRTL, WUT, WUTNE) lives at the end of ddt.s, within JRST's reach of every caller while DDT stays under about 2K words. DDTCRL ends by jumping to DDTEMT. Demonstrated on a 64K-word machine: 177777/ opens, 200000/ and 777777/ give ` M ?`. Catching the bounds trap itself, which an OS's mapping will need, is left for later. |
| 2026-11-06 | `$Q` is the last value printed, as in ITS: a value, not a command. ALTMOD sends `Q` to ALTLST, which echoes it, copies LSTVAL into DNUM and sets ARGF as typed digits would, and returns to GETKEY without a reset, so the next character uses it. Demonstrated: after `1/` shows 000325, `$Q/` and a bare `/` both open 325; lower case works as upper. Digits typed straight after `$Q` shift into it, to be settled when expressions arrive. |
| 2026-11-06 | A bare `/` opens the last value printed, as ITS's bare `/` used `$Q`, so pointers can be chased: LSTVAL, the cell after LSTADD and likewise kept across commands, takes each value `/` prints, and SLASH, finding ARGF clear, opens LSTVAL instead of DNUM. LSTADD stays the location last opened and nothing else. Demonstrated: `1/` shows 000325, the second word of JUMPA COLD, and a bare `/` then shows 004625, the word at 325. Reopening `.` is to be spelled `./`, as in ITS, once `.` is a token. |
| 2026-11-06 | DDT opens a location: `addr/` echoes the slash, rejects a bad digit (` N ?`, DGTERR's first caller) or more than six digits (` L ?`, LENERR), then prints a tab, the word at addr as six octal digits, and a tab, and resets the token. Errors are terse, one letter, as ITS DDT's were. The address is kept in LSTADD, ITS's `.`, the first cell after the token cells, which DDTRST leaves alone so line feed, `^`, Return and the deposits can find it; LSTADD holds that and nothing else. DIGIT sets ARGF when it packs a digit. DDT has its own printer, DDTPT6 calling DDTOCT six times to rotate R2 a full turn, since a DDT copied out of ROM cannot call OCTEMT; DDTOCT and DDTTAB end by jumping to DDTEMT. Demonstrated: `0/` shows 070674 (JUMPA COLD) and `4400/` 177177 (DDTENT's PUSH). A bare `/` is not yet refused, and nothing yet guards the I/O page or addresses above MEMTOP. |
| 2026-11-06 | DDT reads digits: GETKEY sends 0–9 to DIGIT, which counts the character in DCNT and, for the first six, shifts its value minus 60 into DNUM by 3; an 8 or 9 sets BDNUMF instead and is left out, the error to be raised when a terminator arrives, so 8 and 9 stay open to a later decimal input. A seventh digit and beyond is only counted and echoed. Errors share one tail: WUT echoes the offending character, WUTNE prints ` ?` without it, and both start a fresh line and call DDTRST, which clears the token cells (ARGF, BDNUMF, SYMF, DCNT, DNUM, DSYM1, DSYM2) before GETKEY; WARM calls DDTRST too, since DDT's RAM holds leftovers on entry. Cells that must outlive a command are to go after the token cells. Demonstrated: 12 leaves 12 in DNUM, 89 leaves 0 with the flag set, 1234567 leaves 123456. DGTERR, printing ` NUM ?`, is written but not yet reached. |
| 2026-11-06 | DDT's RAM laid out: RBP (R5) holds DDTRAM and P (R6), named for ITS's stack, starts DSTK (50) words above it, the stack below and the variables from DSTK up, each named as an offset chained from the one before: ARGF (an argument was typed), SYMF (a non-digit was seen, so the token is a symbol), DCNT (characters in the token, counted past six), DNUM (the number, frozen after six digits), DSYM1 and DSYM2 (the label, six SIXBIT characters, three a word). A token is fed to both buffers at once and its terminator picks one; more than six characters is typed and echoed but never resolves, so rubout can back out of it. Every variable is reached as NAME(RBP), keeping DDT position-independent. DDTKEY and DDTEMT jump through the console table, the routine's POPJ returning to their caller. |
| 2026-11-06 | The console table's contract is stated in machine registers: R0 carries the character, BLOCK takes R0 and R1, a routine clobbers R0 and R1 and nothing else, and it is entered by PUSHJ R6 and left by POPJ R6. The Forth's names for those registers (SCR1, SCR2, RSP) are its own and not the contract, since DDT and an OS call the table too; DDT keeps its state in R2–R5 across console calls on the strength of that rule. |
| 2026-11-05 | DDT listens: after the `*` it reads characters through CKEY (DDTKEY, as DDTEMT reaches CEMIT) and acts on each as typed, ITS-style, with no line buffer. ESC echoes `$` and takes the next character as an altmode command; `$P` proceeds through RESTOR, so `DDT`, `*`, `$P` returns to the Forth with the stack intact. Echo is always what the user typed; compares are made on a copy with a–z folded to upper case, punctuation untouched. An unknown command echoes as typed, then `?` and a fresh line. R5 is to hold DDT's RAM base and R6 its stack, so R2–R4 are DDT's working registers; commands are a compare chain for now, a table of offsets later, never absolute addresses. |
| 2026-11-05 | DDT reachable: entry and resume built in rom/ddt.s, included after ROMEND at 4400. DDTENT pushes R0–R6 onto the trap frame on ISP, BLTs the nine words into DDTSAV, takes its own stack from DDTRAM, starts a fresh line and prints `*`; RESTOR BLTs DDTSAV back over the frame and pops R0–R6, ST and PC in one instruction, so edits made in DDT take effect. Scratch-page references are absolute (`@#`), DDT's own calls PC-relative, and CEMIT is reached as MOVE then PUSHJ through a register, since `@#CEMIT` would jump into the table. The DDT word is PUSH DSP,TOS / TRAP 40 / POP DSP,TOS / NEXT; IVECS's TRAP slot is DDTENT and ICONS's RESUME slot RESTOR, retiring the URESUM placeholder. COLD sets DDTRAM to RSP − RSTKL − DDTRL (200) and lowers LIMIT by DDTRL. Demonstrated: `1 2 3 DDT` prints `*`, returns to `ok`, and `.S` shows `<3> 1 2 3`. The overlap test is dropped, the assembler already refusing overlapping words. |
| 2026-11-05 | DDT placed. ROM: DDT starts at 4400 octal (2,304), 4540 the fallback, with a test that the Forth ends below it; only COLD's TRAP vector and the console table name the address. RAM: the save area stays in the scratch page, DDTSAV at CONTAB+25–35, so the trap entry stores registers with plain MOVEMs; DDT's variables, breakpoints, input line and own stack are 200 octal words under the return stack, found through DDTRAM at CONTAB+6, which COLD sets (LIMIT below it) and an OS sets for the copy. Entry: the Forth's DDT word pushes TOS and executes DDT's TRAP, so the Forth and traps share one path, and RESUME returns after the TRAP into NEXT; the console key is left for later. Model: ITS DDT. |
| 2026-11-05 | Disk controller block settled, one register front for every medium (CF over IDE or SD over SPI in the FPGA, SdFat on a Teensy, an image file in the emulator): block 4 at 10100. DKCSR READY 17, ERROR 16, PRESENT 15, IE 6, level 0–2 (default 5); DKCMD a go word, 1 read, 2 write, ignored while busy; DKBLK one 18-bit block number (about 1.2 GB), word 3 reserved; DKADDR and DKCNT (1–2048, one block per command), left unchanged by a transfer; DKERR codes 1–7; DKSIZE in blocks. Block n is sectors 9n–9n+8, so the bytes on the medium are the same everywhere. The emulator holds READY clear for a set number of instructions so a missing wait fails in tests. Partition offset left open. |
| 2026-11-05 | BLOCK and LOAD planned (see Forth conventions): BLOCK ( u -- a-addr ), read-only, one 2,048-word buffer fixed after WBUF, a cell holding its block number (−1 none) so a repeat request reads nothing; CBLOCK returns 0 in R0 on success, nonzero on failure, and BLOCK then stores −1 and aborts. LOAD repoints TIB, #TIB and >IN at the buffer, keeps BLK, and re-reads the outer block after a nested LOAD; QUIT resets TIB and BLK on entry. Tested against a stub CBLOCK until there is a disk. |
| 2026-11-05 | WRDEMT renamed OCTEMT and given a partner, SIXEMT at 106, which prints a word as three SIXBIT characters, 40 added, high to low, through CEMIT; both rotate the next field into the low bits, mask and offset it, and come back whole after a full turn (OCTEMT 3, 7, "0", six steps; SIXEMT 6, 77, 40, three). The names say how each reads the word; both emit ASCII. SIXEMT is what WORDS and the DDT's symbol output print names with, so neither needs UP6WRD's buffer. The UART entries move again, from 106, 110 and 112 to 110, 112 and 114, keeping the conversions at 100–106 and the UART after them; still nothing outside the ROM is written against them. The routines are OCTPT6 and OCTPT, and SIXPT3 and SIXPT, each pushing R2 to hold the word across the EMITs. |
| 2026-11-05 | Jump table renumbered so the UART entries sit together, before anything outside the ROM was written against them: WRDEMT takes 104, beside PK6WRD at 100 and UP6WRD at 102, and REMIT, RKEY and RKEYQ move from 104, 106 and 110 to 106, 110 and 112 (The console UART is guaranteed). ICONS names the entries by label, so cold start follows. WRDEMT prints the word in R0 as six zero-padded octal digits, BASE ignored, by the ROM entry rule: R2 is pushed to hold the word across six EMITs, R0 and R1 are clobbered, everything else is preserved. It emits through CEMIT and has no console-table entry of its own: there is one way to write an octal word, so only the output path is ever redirected, and CEMIT already carries that. For the same reason it has no R, which in REMIT, RKEY and RKEYQ marks the ROM's own UART path past the table. DUMP calls it for both columns, and the kernel's ROTPT6 and ROTPT moved into lowcore.s as its routine. |
| 2026-11-05 | DUMP ( addr u -- ) built, a CODE word: one cell per line, addr: value, both always six octal digits whatever BASE is, from addr up to addr+u−1, each line opened with CR LF; a count of 0 or less prints nothing, and addresses wrap past 777777. Its printer is two headerless subroutines: ROTPT rotates SCR3 left by 3 and emits the low three bits as a digit from a copy in SCR1, and ROTPT6 calls it six times, so SCR3, the input, comes back whole after a full 18-bit turn. SCR3 survives EMIT, which may clobber only SCR1 and SCR2; taking input in R2, the printer is kernel-internal and not a ROM entry. Status: 100 of 104. |
| 2026-11-04 | DDT built as a no-op CODE word, the first header and so the last FIND reaches, which costs nothing on a word whose purpose is to leave Forth. DDT itself will be its own program in the ROM's free half, the Forth having 2K of the 4K: Forth is for programmatic debugging, DDT for looking at instructions, and DDT is later copied into an operating system, so it knows nothing of the Forth. The word will push TOS, making the data stack whole in memory, then jump; RESUME in the console table is the way back. Status: 99 of 104. |
| 2026-11-04 | /MOD built; the arithmetic words are complete. It is one CODE word: IDIV on a single-cell dividend, so FOURTH's S>D and FM/MOD, which ANS defines /MOD by, have no counterpart, then the floored fix-up on both results under one sign test, leaving ( rem quot ). / and MOD are now colon words, /MOD NIP and /MOD DROP, which saves 15 words for one more NEXT per division. UM/MOD moved beside /MOD, and all three share DIVERR. Status: 98 of 104. |
| 2026-11-04 | :, ; and IMMEDIATE built; the defining and compiling words are complete. XSMDGE, a headerless code word, XORs 200000 into the newest header's word 0; as a code word its label sits on its first instruction, with no code field, and a colon thread calls it like any other word. : is (NAME), (HEAD) with DOCOL, the smudge, then ]. ; is immediate: it compiles EXIT, smudges again to clear the bit, then [. FIND masks only 400000, so a smudged header fails the length compare and stays hidden while it is compiled; a word redefined in terms of its old self finds the old one. A definition that aborts stays smudged, its space not reclaimed. IMMEDIATE ORs 400000 in, so it sets the bit rather than toggling it. Status: 97 of 104. |
| 2026-11-04 | VARIABLE and CONSTANT built. VARIABLE is CREATE and one cell, initialized to 0. CONSTANT ( x -- ) is (NAME), (HEAD) with DOCON, then x laid down as the body, which DOCON fetches as it does for the ROM variables. Status: 94 of 104. |
| 2026-11-04 | Dictionary space (The dictionary spans ROM and RAM). LIMIT is set once by COLD to S0 − DSTKL − RSTKL and capped at 377777 with CAILU, since a byte DP cannot reach past that word; uncapped, a full dictionary wrapped DP to low memory. ENSURE ( n -- ) is a headerless colon word: HERE + n U> LIMIT aborts with DICTIONARY FULL. (HEAD) now checks the name with one unsigned compare, count − 1 U< 37, which catches 0 and anything over 37 alike, then calls 6 ENSURE before the first ,. ALLOT is a colon word, n ENSURE then HERE + n 2\* into DP, replacing the CODE version. Status: 92 of 104. |
| 2026-11-04 | 2\* fixed: it was ASH, which keeps the sign bit, so 200000 2\* gave 0 and 377777 2\* gave 377776. The standard's 2\* is a shift with a zero filled in, which is LSH. 2/ stays ASH, since the standard's 2/ keeps the sign; it is for numbers, and 1 RSHIFT halves an address. |
| 2026-11-04 | CREATE built, on (NAME), BL WORD DROP, and (HEAD) ( routine -- ), a colon word that lays the six header cells down with , : WBUF's count, LATEST's link, WBUF+1 and WBUF+2, JSPCON (050370, JSP BODY, @#) and the routine, then stores the pre-comma HERE in LATEST. Every header cell is a whole word, so FOURTH's half-word packing and its CODE (HEAD) have no counterpart, and , does the rounding. ENSURE and the length check, which reaches NAME LENGTH ERROR, are still to come. A CREATEd word's body is now its data: DOVAR pushes BODY, and the ROM variables, whose bodies hold a RAM address, use DOCON, which was already the same code as the old DOVAR. This supersedes the 2026-10-28 rule of one DOVAR with CREATE laying down a pointer (The dictionary spans ROM and RAM). Status: 92 of 104. |
| 2026-11-04 | DOES> built, immediate: it compiles (DOES>), then JSP R1, @#DODOES as two literal cells, 051370 and DODOES's address, since LIT carries one word and the absolute JSP is two. The instruction word is the named constant JSPDT. Spelled as an instruction in the thread it came out PC-relative and one cell short, so the listing was checked against the design's form. Tested by compiling DOES> into a hand-built parent for a hand-built child. Status: 91 of 104. |
| 2026-11-04 | (DOES>) built; the nucleus is complete. It loads the newest header from LATEST, stores IP at offset 5, the code field's address word, and exits as EXIT does. Three differences from FOURTH: one load, since LATEST holds the header itself where FOURTH's CURRNT points at a vocabulary cell; offset 5 in the J18 header; and IP itself, not 1(IP), since NEXT's (IP)+ has already stepped to the JSP R1, @#DODOES that follows. Tested with a hand-built child and parent: the parent's thread stops at the JSP, and the child runs the DOES> thread on its live body. Status: 90 of 104. |
| 2026-11-04 | BEGIN, UNTIL, AGAIN, WHILE and REPEAT built, immediate; the control group is complete. BEGIN leaves HERE; UNTIL and AGAIN compile 0BRANCH or BRANCH and then that address, so a backward branch needs no placeholder. WHILE is IF then SWAP, leaving its exit beneath BEGIN's address; REPEAT is AGAIN then THEN. Tested through hand-built colon words, with zero passes, an IF ELSE THEN nested in a WHILE loop, and a ." string before UNTIL. Status: 89 of 104. |
| 2026-11-04 | IF, ELSE and THEN built, immediate, as FOURTH has them less its -1. IF compiles 0BRANCH and leaves HERE over a 0 placeholder; ELSE compiles BRANCH with its own placeholder and resolves IF's through THEN; THEN stores HERE itself, the absolute address of the next cell (Cells and bytes). HERE and , round up alike, so a placeholder after a ." string lands where its address says. Nesting tested through hand-built colon words. Status: 84 of 104. |
| 2026-11-04 | ." built, immediate, on PARSE. Interpreting, it types the text. Compiling, it lays down the xt of (.") with , and then the text in the .ASCIC form that (.") reads: the count and each character go in with C, so they pack two to a word, and the next , rounds DP up to the word where (.") resumes, so no alignment step is needed. An empty string compiles nothing. Tested ahead of : by running a hand-built colon word. Status: 81 of 104. |
| 2026-11-04 | ( built on PARSE ( char -- c-addr u ), which joins the built-anyway sentence. PARSE walks byte pointers from TIB plus >IN to TIB plus #TIB as WORD does, with no counter: the length is the stopping pointer less the start, taken before stepping past a found delimiter, and >IN is the pointer less TIB. The delimiter is pushed so TOS can be the pointer, compared in place at (DSP), and its slot then takes the c-addr, so three scratch registers suffice. Status: 80 of 104. |
| 2026-11-04 | ' and \['\] built as FOURTH has them. ' is BL WORD FIND ?FOUND, leaving the xt or aborting with the name and ?; \['\] is immediate, ' then LITERAL, so it lays down LIT and the xt. Status: 79 of 104. |
| 2026-11-03 | UM\* built on MULU, the low word pushed and the high word in TOS. UM/MOD moved from DIV to DIVU, so it is exact whenever the quotient fits in 18 bits, the high word below the divisor, and every UM\* product divides back; on DIV it was exact only below 400000. A quotient that does not fit aborts with DIVISION OVERFLOWED: ND is sticky and an IDIV in / or MOD can leave it set, so a JFCL 4 to the next instruction clears it ahead of the divide and a second JFCL 4 tests it after. The MULU and DIVU sentence in Cells and bytes now holds as written. Status: 77 of 104. |
| 2026-11-03 | U< built on CAMLU, the unsigned compare, so FOURTH's flip of both sign bits before a signed compare is not needed. U> built anyway beside it on CAMGU and joins the built-anyway sentence. Status: 76 of 104. |
| 2026-11-03 | MOD, INVERT and NEGATE built. MOD is floored to match /: a nonzero remainder whose sign differs from the divisor's has the divisor added, so (a b /) times b plus a b MOD gives back a. INVERT is SETCAM in mode 0, NEGATE is MOVN. Status: 75 of 104. |
| 2026-11-03 | / built, floored as FOURTH's is (Cells and bytes): IDIV, then one off the quotient when a nonzero remainder's sign differs from the divisor's. \* fixed: it was MUL, which writes the pair, so from TOS the low word of the product landed in IP and the thread ran off; it is IMUL. / and UM/MOD share one DIVISION BY ZERO abort. Status: 72 of 104. |
| 2026-11-03 | The dictionary is byte-granular (Characters are bytes): DP, an exposed variable, now holds the byte address of the next free byte. C, stores there and adds one; , ALLOT and HERE round up to the next whole word, so bytes from C, pack two to a word and COUNT reads them. Chosen over a word address with a hidden half bit, which a DP ! would leave stale. C, is a colon word; ? built. Status: 71 of 104. |
| 2026-11-03 | .S built: the depth in angle brackets, then the stack bottom first, by DEPTH and PICK with a counter, leaving the stack as it was. The numbers-out group is complete. Status: 69 of 104. |
| 2026-11-03 | Numbers out: DEPTH, . and U. built, with UM/MOD beneath them. . and U. share a headerless helper that divides by BASE and recurses while the quotient is nonzero, emitting each digit on the way back, so there is no pictured output and no buffer. UM/MOD runs on DIV, which is signed: exact while the quotient is below 400000, which . and U. always meet with a high word of 0; a zero divisor aborts with DIVISION BY ZERO. Digits past 9 are not yet letters. ABS, on the Out line, was built anyway for . and joins the built-anyway sentence. Status: 68 of 104. |
| 2026-11-02 | ROM word list recounted: 104 words, not 105. The Out line no longer cuts PICK, NIP, TUCK, 2DUP, 2DROP and 2OVER, nor the comparisons 0>, 0<> and <>, which were built anyway, with TRUE, FALSE and DP; 2SWAP stays out. Status at the recount: 64 of the 104 built, the terminal and outer interpreter groups complete. |
| 2026-11-01 | J18, Everywhere logged as future work, not scheduled. A portable C89 emulator with a word in an unsigned long, pairs in two longs, and memory size as a build parameter. A three-adapter platform layer: UART, storage, timer. Conformance against the Lisp emulator by shared ROM, test programs and exported FiveAM vectors. A host needs a 32-bit integer and a flat address space, which became ordinary in the late 1980s; earlier hosts take a lot of work. Rough tiers recorded, from a full 256K words down to 8-bit toys. |
| 2026-10-31 | DDT as the shell, a future consideration logged under A system of its own. There is one program: every command is a job run as DDT's inferior, as any process is under its DDT. A failing job is held for inspection, not killed, as the default reading of the fault rule. Pipes are no exception: a pipeline is a superior wiring its inferiors' channels, so every stage and the data between stages stay inspectable. What remains to design is a command grammar for running and wiring jobs; the model does not resist it. |
| 2026-10-31 | OS direction logged, not settled (new subsection: A system of its own). Minix first; beyond it, a system of J18's own, ITS-like on a microkernel. The core is DDT as top superior, the job tree, devices at the top of the namespace, and PCLSRing, with IPC kept cheap by register messages, rendezvous, grants and coarse requests. File keys are (FN1, FN2, version) with the version a separate field, as TENEX, TOPS-20 and VMS did. Protection is integrity, not privacy: reads open, writes scoped by the job tree, privilege a deliberate step. No root; authority is subtree, handles and namespace. Ownership waits until the OS is the only path to the disk. |
| 2026-10-31 | Characters are bytes: a Forth c-addr is C's char \*, word address × 2 + half. C@ and C! are LDB and STB; the TIB is 80 characters in 40 words and holds a byte address; WORD and NUMBER read with LDB. PK6WRD and UP6WRD take a byte address on the ASCII side, the SIXBIT side unchanged. One character per cell (FOURTH, plain ANS) rejected for doubling every string and splitting char \* from C. C, deferred. |
| 2026-10-30 | Two console paths, justified by the driver: an OS replaces the ROM's polled UART code with an interrupt-driven driver for the same device, so the console table in RAM is repointed to it and EMIT and KEY follow, while the polled path stays in ROM for when that driver fails. Fixed entries, JUMPA, never repointed: REMIT at 104 (UTXC, transmit), RKEY at 106 (URXC, wait and consume), RKEYQ at 110 (URXQ, −1 or 0, no consume). Cold start loads the entries, not the routines, into CEMIT, CKEY and CKEYQ; an OS restores the ROM console by storing 104–110 back. ROM entry register rule; interrupt enables untouched; no coordination with an interrupt-driven driver (output interleaves, input races, RKEYQ can go stale), fit for a panic path only; RKEY's take clears an overrun unreported. An OS's panic tries the table, falls back to the fixed entries. Console UART guaranteed on every J18 (receiver 10040, transmitter 10060). Other consoles (video, USB serial, redirected EMIT) fit the same table but are not its reason; no console-selection scheme. |
| 2026-10-29 | ROM entry points use the C ABI's registers: R0, R1 in, R0 out, R2–R5 preserved, stack on R6; the stacks stay put whichever system runs, so one routine serves Forth, C and the DDT. Console entries tightened to clobber only R0 and R1. First shared helpers: PK6WRD (one word of three SIXBIT characters per call, zero-fed) and UP6WRD its inverse, reached through a JUMPA table at ROM 100 (PK6WRD at 100, UP6WRD at 102, two words per entry) so the kernel can move behind it. WORD is PK6WRD's first caller; WBUF is four cells (length, two name words, start address); VAR derives its init-table label with the macro join I'CELL. |
| 2026-10-29 | FIND settled and verified: ( c-addr -- c-addr 0 \| xt 1 \| xt -1 ), 1 for an immediate word and -1 otherwise, the xt being the code field's address (header + 4). The immediate test is the sign of header word 0 (400000 = bit 17). The buffer is addressed off TOS and each header word compared through one scratch register, so FIND needs two scratch registers and no return-stack cell. PK6WRD and UP6WRD written behind the table at 100 and verified; WORD packs through PK6WRD. LATEST is a VAR cell initialised from the table with LASTH=LINK placed after the last ROM header, before DICT. |
| 2026-10-28 | Low core and scratch page settled: word 0 JUMPA COLD; slots 40–71 as JUMPA @VEC+(slot−40)/2, 72–76 zero; ROM proper from 100. Scratch page: CONTAB 20000 = KEY KEY? EMIT BLOCK RESUME at +0..+4, MEMTOP +5, VEC +10..+24; kernel RAM from 20100. Console calling convention: PUSHJ RSP through the table, SCR1 in/out (KEY? −1/0), BLOCK SCR1 block SCR2 buffer, SCR1–SCR3 clobberable, POPJ RSP. Cold start: BLT ICON→CONTAB, BLT IVEC→VEC, MEMTOP from APR+6, ISP = MEMTOP, ISPLIM = ISP−ISTKL, DSP = ISPLIM, RSP = DSP−DSTKL, SPL 0, QUIT. Initial IVEC: levels RTI, traps HALT with slot number until DDT. Ownership: Forth owes COLD and the polled console routines; slots/IVEC are the ROM's, in the kernel file; DDT owes TRAP, level 7, trap entries and RESUME; an OS repoints VEC and the console table and never touches the slots. Demonstrated in the emulator: echo through the table, ISP 777777, ISPLIM/DSP 777677, RSP 777577, PRI 0. |
| 2026-10-28 | Forth dictionary spans ROM and RAM: ROM entries chain to 0, LATEST and HERE are RAM cells initialized at cold start, console definitions link from RAM into ROM. ROM variables point: the body holds a RAM cell's address, DOVAR pushes (BODY), the VAR macro steps a RAM pointer; CREATE uses the same shape so one DOVAR serves both. RAM layout from 20000: console table and MEMTOP cell, kernel variables, TIB, RAM dictionary up; stacks down from the top; UNUSED = DSP − HERE. Cold start BLTs an initial-value table into the cells. Expectation recorded: nothing defined at the console survives a power cycle or an OS boot; persistence is BLOCK and LOAD. Also today: the code-field link register renamed BODY (was LNK), since it holds cfa+2, the body. |
| 2026-10-28 | Scratch register names in the kernel: R0 = LNK, the link register of every code field's JSP (CFA macro, DOCOL, DOVAR, DOCON, DODOES); R1 = the DOES> thread link; R2 = W wherever FOURTH's W survives (MATCH, EXECUTE). All three remain scratch and dead between words. R2 chosen because it has to be one of them and the kernel takes scratch registers lowest first. EXECUTE becomes MOVE W, TOS / POP DSP, TOS / JUMPA (W). Also from the kernel's first lines (rom/kernel.s, James's): CODE is header, label, instructions, no JSP; ALIAS is a two-word code field JSP LNK, @#target, which re-links correctly into a colon target; LINK=.-2 after the link word (the sketch's .-1 was an off-by-one). |
| 2026-10-28 | Nonexistent memory settled: a reference past the top of physical memory traps through the bounds slot with a fifth fault kind, nonexistent, in exec mode too (PDP-11 bus timeout, KA10 NXM); read-as-zero and mirroring declined. APR word 6 MEMTOP, read-only, holds the last physical address, so the ROM reads the top of memory instead of probing and publishes it in the scratch page; the kernel never assembles 777777. An entry whose frame would land past the top halts with the stack code 7777 (ISP resets to 0). Grounds: nothing is anchored at the top of memory, so a 128K or 64K machine (Pico 2 at 520 KB SRAM cannot hold the full 576 KiB space; 128K words fits) has the same map with a lower top. Emulator: :memory-words on the machine, bin/j18 --memory, two tests (commit 2bfd6d3). Summary-table growth-path row updated to KI10 paging. |
| 2026-10-28 | Memory expansion path logged: KI10-style paging. Virtual address stays 18 bits; 512-word pages, a 512-entry per-process page map of one-word entries (flags plus 13-bit physical page number) pointed at by one APR register in place of the two segment bases; physical address 22 bits, 4M words. KL10 extended addressing (sections, global indirect words, new instructions) declined: the word and the virtual space stay 18 bits. Not scheduled; segments stand until an OS needs more physical memory than the address space. Restartability note: paging for capacity keeps faults non-restartable; demand paging would need instructions to back out or resume, which must be designed in before hardware. Raised while comparing the XC7A100T (smallest part holding the full 256K words on chip, 7 blocks spare) with the XC7A200T (room for a framebuffer, a cache in front of DDR, or a second core). |
| 2026-10-27 | Console table and DDT entry settled, replacing the three-vector sentence. One table in the ROM's scratch page (first words of RAM above the I/O page, fixed address) serves Forth and DDT alike: KEY, KEY?, EMIT, BLOCK, RESUME, each reached by a relative-deferred PUSHJ; cold start fills it with the ROM driver before touching the terminal; the OS repoints it for the user copy (system calls) and may repoint the executive DDT's console at its tty driver after boot; the Forth thereby runs as a user program too; DDT's console-key entry rewrites the defaults first. DDT entry is a convention: one entry address and a save area (R0-R6, PC, ST) that the ROM trap handlers fill from the ISP frame and the OS fills from the process context; proceed goes through RESUME. The OS must reflect user-mode trace and TRAP-number traps to the copy; T in the user half of ST exists for this. 4K ROM kept as the discipline on a 3,050-word estimate (Forth 1,100, DDT 1,200, opcode table 300 generated from isa/table.lisp, rest 450); trigger to go to 8K (I/O page to 20000) is Forth plus table above about 1,700 words at the first real listing; the ROM's own symbol table may live in CF block 1 rather than ROM. |
| 2026-10-27 | DTC implications settled and added to Forth conventions. The code field is always the absolute form JSP R0, @#X (050370 X): constant first word, routine address second, so >BODY is 2 + for everything with a body, CREATE lays down 050370 DOVAR, (DOES>) changes only the second word, SEE and DDT classify by the second word; the spelling lives in one macro because @#X (one level) and @X (two) read the wrong way round to a PDP-10 eye. DOES> worked through: child JSP R0, @#PDOES, parent holds JSP R1, @#DODOES then the DOES> thread; JSP links through a register so the DTC stack pitfall does not arise; DEFER as JUMPA @body. ITC declined: one word per definition saved against NEXT doubled, and ITC needs the same register at NEXT. Working ROM word list recorded: 105 words under FOURTH's names, with the exclusion list and what replaces each; about a thousand words of the 4K. New subsection DDT and the Forth: DDT is machine code so the ROM copy serves as the user DDT; under DTC an xt is a go address and a breakpoint on a word is a breakpoint on its code field; the Forth's DDT word is a CODE word entering DDT; DDT executes an xt through a two-cell trampoline (xt, BACK) and needs only the Forth's register roles; DDT's character in, character out and breakpoint trap go through a three-entry vector table at a fixed place the OS repoints for the user copy; the breakpoint is a reserved TRAP number. Forth and DDT are separate source files, DDT brought into the ROM build by .INCLUDE at a known address, so .INCLUDE moves from deferred to needed. |
| 2026-10-27 | Forth conventions settled (new subsection under Firmware). Direct threading, NEXT = JUMPA @(IP)+, a code field is code: CODE words begin there, colon definitions hold JSP R0, DOCOL (two words) then the thread; DOCOL = PUSH RSP, IP / MOVE IP, R0 / NEXT; subroutine threading declined. Registers: R0–R2 scratch (the MUL/DIV/EXT/DEP pairs), R3 TOS cached, R4 IP, R5 DSP, R6 RSP doubling as the PUSHJ stack, R7 ISP; FOURTH's W earns no register (two uses outside the DO\* words, both scratch). Both stacks grow down; second item at (DSP), third at 1(DSP); division goes through scratch. Header: word 0 flags+length with FOURTH's constants (400000 immediate, 200000 smudge, 37 length) as the match key, word 1 link, words 2–3 .NAME, word 4 the code field; the length needs a word regardless, so even-aligned entries with a flag in the link's bit 0 would buy nothing and were rejected. This amends the macro row of the same day: the header idiom carries over with the link in its own word. Cells 18 bits, character addresses are byte indices (C@/C! = LDB/DPB), doubles are pairs, UM\* and UM/MOD are MULU and DIVU, branch operands absolute. Tooling this day: bin/j18as, the table-driven disassembler, the j18/debug REPL package (one core hook, \*trap-hook\* in enter) and bin/j18 with -i; 97 tests. |
| 2026-10-27 | Assembler: a bare line is a row of cells (MIDAS's rule), expressions separated by whitespace or commas each assembling a word, a label naming the first; an operator always joins (XLIT, -5 for two cells); an unknown name followed by a register, # or @ stays a mnemonic error. Adopted so FOURTH's colon threads port line for line, branch targets losing their -1 under (IP)+. 91 tests. |
| 2026-10-27 | Assembler: \[ \] group in expressions like parentheses, no literal pool yet (DMOVE constants will want one); .ORG expr = .=expr; .END \[entry\] names the entry, default the origin, and stops the assembly; magic entry labels declined; the listing ends with origin, entry and word count; the raw image stays headerless, the entry and origin travelling in the listing, later the symbol file and the object format. .INCLUDE deferred. 90 tests. |
| 2026-10-27 | Assembler macros settled: MIDAS's facility as .DEFINE name params ... .TERMIN, the body raw tokens spliced into the stream in pass one; positional arguments with = defaults, strings passing whole; a symbol ending in $ private to each expansion; definition before use, no redefinition, depth capped at 32. .NAME lays down exactly two SIXBIT words, at most six characters, for the Forth dictionary and DDT. FOURTH's header idiom (.WORD FLAGS!LINK, LINK=.-1, .NAME) carries over unchanged. Conditionals, IRP/IRPC and concatenation deferred. asm/macro.lisp; 88 tests. |
| 2026-10-27 | Logged from the device and assembler builds. APR word layout (17760: fault kind 0–4 in bits 0–2 of word 0, reset by bit 8, fault address, LBASE, LLIM, HBASE, HLIM with protect at bit 17) and PI word layout (17740: enabled at bits 1–7 and pending at 11–17 of word 0, ISP, ISPLIM). An absent I/O block reads zero and ignores writes. The UART's divisor resets to 0, no timing, so the port runs at handler speed and never overruns; nonzero is cycles per character with overrun. Assembler: expression priorities \* / & over + - !, left-associative; .STRICT directive or :strict switch, length the only check; PXCT bits, target with the bits first; STR\*2 for a byte index, no new operator. The emulator runs every assigned opcode (84 tests), the I/O page routes after translation with APR, PI and the DL11-shaped UART as blocks, images move in the dense layout, and rom/hello.s assembles to the hand-packed rom/hello.img byte for byte and prints through the UART. |
| 2026-10-27 | UART settled as the worked I/O example in the DL11/KL11 shape: receiver and transmitter are separate devices, each a block with one READY, one enable, one level and one data word, so no second ready bit or enable exists. Receiver block 2 at 10040: URCSR (READY 17, ERROR 16, IE 6, level 0–2, default 4), URBUF readable any number of times, URTAKE consumes on write (never on a read, so a DDT examine never eats a character), URBAUD the shared divisor, which in the emulator sets the cycles before the transmitter's READY returns. Transmitter block 3 at 10060: UXCSR (READY 17 = shifter empty, IE 6, level), UXBUF transmits on write. Both default to level 4 and share slot 50; the handler reads both CSRs, CONSO style. Overrun before the take sets ERROR, so handlers take before they store. Eight bits on the line: transmit drops bit 8, receive clears it. No chip modelled beyond the shape: 6850 considered and set aside for its single block, 16550 for a register map nothing expects; an FPGA UART is a hundred-line core with these blocks as its front. Emulation behind the blocks unconstrained: host stdin or pty in, host out, a poll between instructions and while waiting. First device after APR and PI; needs the I/O page routed in read-word/write-word and a poll that run calls. |
| 2026-10-27 | Interrupt stack limit settled: ISPLIM in PI beside ISP, reset 0 = no check. A push through ISP crossing it downward (hardware entry, PUSH ISP, PUSHJ ISP) raises the stack trap through slot 70 once, on the crossing, immediately for an entry and after the instruction for a software push; it is the one trap that sets PRI, to 7. Any other entry beginning below ISPLIM halts with code 7777, stack intact for DDT. Entry still never faults: it enters or halts. Grounds: ISP is physical and unsegmented, and a trap inside a trap handler would otherwise walk ISP through all of memory. PDP-11 red/yellow zones declined as two thresholds and an emergency stack for what one margin buys. Also logged from the cycle-loop design, approved 2026-10-27: decode traps (reserved aux, bad reg code, privilege) are raised before any operand side effect, so an illegal instruction never steps a register; a bounds trap during operand evaluation keeps the side effects already made, as on the PDP-11. The saved PC is always the instruction's start plus its length from the pure length function, wherever evaluation stopped; a fetch fault saves the faulting address. TRAP n enters directly, pushing the PC after its own word even under XCT, so saved PC minus one is always the TRAP word. Trace is sampled before the instruction and taken before the interrupt check. Emulator: emu/cycle.lisp, emu/control.lisp (0x, PUSH/POP, XCT/PXCT, WAIT, SPL), emu/skip.lisp (SKIP). |
| 2026-10-27 | Assembler dialect settled: ; comments; octal with a trailing dot for decimal, no ^D or ^O; MACRO-11 dot names for pseudo-ops (.WORD .BYTE .BLKW .ASCII .ASCIZ .SIXBIT, = assigns, . is the location counter), pseudo-ops being outside the six-character rule; strings between a pair of " or a pair of \|, each literal inside the other (the bar after FOURTH's CODE \|?STACK\|), with backslash escapes \\n \\t \\\\ the delimiter and \\nnn octal to \\777 so pcc can emit any C string through .ASCIZ; a one-character string is a value in an expression, replacing a character-constant syntax. Arbitrary delimiters declined so the lexer needs no help from the parser. String token added to asm/lexer.lisp. |
| 2026-10-27 | Assembler symbols settled: case-insensitive everywhere, folded to upper case at symbol-table lookup (C89 permits it; no two Minix names differ only by case across 780 functions and 254 globals). Length is set by build mode: default takes any length, since 62 families of Minix function names collide at six characters and the pcc back end emits them; strict mode, on for the ROM build, requires at most six SIXBIT characters and errors rather than truncates. Every mnemonic already fits six. DDT's symbol table is two SIXBIT words plus a value, fixed stride; the Forth dictionary packs names the same way; the assembler converts to SIXBIT only when writing that table and reports collisions there. Lexer written in \~/src/j18 (asm/lexer.lisp), cribbed from cl-compiler: newline is a token, ; starts a comment, digits are octal unless dotted, identifiers admit . and $, mnemonic recognition left to the parser over the ISA table. Strings and ^D/^O wait on the dialect decision; the six-character rule leans the pseudo-op names toward MIDAS style without a leading dot, since .SIXBIT is seven. |
| 2026-10-27 | C compiler for the Minix port settled: pcc with a J18 back end (arch/j18, six files, \~3,000 lines on the pdp11 pattern with the word-addressed pieces from the revived pdp10 target). cl-compiler continues as the learning thread, off the critical path, and is expected to take ideas from the back end. Grounds: pcc's front end accepts the whole Minix tree and carries word addressing by design; the revived pdp10 target compiles 407 of 419 Minix files; lcc hardwires 8-bit bytes. New C compiler subsection under the C ABI records what the back end is and the order of work. |
| 2026-10-26 | va\_list is a word pointer. Arguments occupy whole words, va\_arg steps in words and reads the word it reaches, and stdarg never converts between byte index and word address. Found by reviving pcc's PDP-10 target against Minix 2 (407 of 419 files compile): pcc's generic va\_arg reuses a void\* va\_list under the argument's pointer type, which works on the PDP-10 only because indexing ignores the byte-pointer bits; under the J18 pointer rule, where void\* is a byte index and object pointers are word addresses, it would read the wrong word. A J18 pcc target therefore defines va\_list as a word pointer or supplies its own stdarg builtins, as the PDP-10 patch does. Third and last place where the ABI reaches into compiler semantics, after the pointer rule and the variadic slots. |
| 2026-10-26 | Variadic calls amended: the caller reserves two empty words above the return PC for every call to a variadic function, and the callee stores R0 and R1 into them, so the parameter list is one contiguous run from 2(R5) and va\_arg walks it with no hop over the saved PC and R5. The earlier wording (callee spills into its own frame just below the stack arguments) could not be contiguous because the return PC and saved R5 sit between. Found while sizing cl-compiler for Minix: the kernel printf in lib/syslib/kprintf.c, stdio, and execl are variadic, so stdarg is required. With the pointer rule, this is the second of only two places where the ABI reaches into the compiler's semantics. |
| 2026-10-26 | ISA table written in \~/src/j18 (isa/table.lisp): one entry per opcode with format, operand width, target flag, reg rule, aux kind with its names, and the immediate rule; one composer spells every mnemonic and the assembler's parser is built from it, so the two cannot drift. A generated listing (doc/mnemonics.md) shows every legal spelling by opcode and aux for checking by eye. EXCHI and MOVEAI, the two I-forms the rule would spell for instructions that always trap, are rejected by name in the assembler and left out of the table: 360 spellings. |
| 2026-10-26 | Assembler operand syntax settled in the reference tab's conventions: PDP-11 operand notation under PDP-10 mnemonics (Rn, (Rn), (Rn)+, @(Rn)+, -(Rn), @-(Rn), X(Rn), @X(Rn); with the PC: #X immediate, @#X absolute, bare X relative, @X relative deferred), @ always one level of deferral. The I suffix is sugar for #, so MOVEI R1, @1000 is MOVE R1, @#1000 and loads the word at 1000, as the spelling does on a PDP-10; an I-form takes a bare expression with optional @ and nothing else, and the DDT never disassembles to an I-form. Emulator: the operand evaluator is a fall-through series over mode and idx, PC cases first, each clause headed by its octal digits and an assembly example; a pure instruction-length function sits beside it in the ISA, and a test checks the two agree. |
| 2026-10-26 | NIC DMA contract settled: descriptor rings of buffer word address plus octet count; a frame in memory is one octet per 9-bit byte with bit 8 clear, octet 0 in the left half of the first word, odd-length frames zero-padded in the last right half; transmit ignores bit 8; buffers in the low 128K words. Header structs then overlay frames at wire offsets, ntohs/htons and ntohl/htonl become 9-to-8 half repacks, the checksum sums repacked words, and 8-bit STB builds frames directly. Emulator backs the device with a host TAP. Ethernet is the interface; SLIP via Minix's psip port and slip command stays as a free bring-up path, not a destination. |
| 2026-10-26 | Pointer and integer conversions settled in the C ABI: pointer to integer yields the byte index for every data pointer (object pointers shifted left once, char \* and void \* as they stand); integer to pointer reads a byte index (one shift right for an object pointer); function pointers convert as word addresses, no shift. One shift at most per conversion, round trips exact, and the rule is confined to the compiler's conversion code. Motivated by the Minix 2 study (\~/src/minix2): the \~257 vir\_bytes and phys\_bytes casts in kernel, mm and fs, and inet's byte-offset buffer accounting, are correct unchanged under it. |
| 2026-10-26 | The architecture is named J18, after James Bowman's J1 in spirit, not in ISA. Code at \~/src/j18 (Common Lisp; isa/, asm/, emu/, rom/, tests/), with both tabs exported to doc/. Processor state model fixed for the emulator: execution state is one of running, halted, waiting (running and waiting take any interrupt above PRI, halted only level 7); the PI device holds a request mask and an enable mask besides ISP, a level interrupting when requested, enabled and above PRI; the APR device holds LBASE, LLIM, HBASE, HLIM, the protect bit, and the fault address and kind (fetch, read, write, protected); an instruction counter serves the clock and single-step. XCT depth and the PXCT context bits are per-instruction, not state. |
| 2026-10-26 | TDO at 61 and TDC at 62 settled, completing the PDP-10 test family with TDN and TDZ: test the selected bits, then set or complement them; TRO and TRC immediates. TDO with TDZ is a lock. No held slots remain. Budget 47 of 64, 17 free; about 370 spellable mnemonics. |
| 2026-10-26 | 5x compacted: Boolean to memory moves from 56 to 52 so the three memory twins are contiguous at 50–52 and no live opcode sits in a row of trapping ones. The same-low-digit rule is dropped for the simpler one: 5x is 2x's twins in 2x's order. |
| 2026-10-26 | System class moved to the top of the space: XCT 70, WAIT 71, SPL 72, so both high bits set means a system instruction. Test-and-modify moves to 6x: TDZ 60, 61/62 held for TDO/TDC. |
| 2026-10-26 | After a sweep of the PDP-10 and PDP-11 catalogues: WAIT at 61 and SPL at 62 (exec-only; the PDP-11's wait-for-interrupt and set-priority-level), TDZ at 70 opening 7x test-and-modify with 71/72 held for TDO/TDC, DMOVN under DMOVE's aux 1, and MOVEA under PXCT defined as MAP (physical address of a checked user operand). CMPB held for 47. RESET to be a bit in the APR block, not an opcode. Declined with reasons: hardware floating point, decimal, the remaining Booleans, JFFO, the B forms, SMP primitives, LINK/UNLK, and a branch family. Budget 45 of 64, 19 free. |
| 2026-10-26 | XCT at 60 opens the 6x system class. aux bits select the user context for the executed instruction's operand reads and writes (PXCT, the KL10's previous-context execute), exec-only when nonzero; aux 0 is plain XCT. Skips skip past the XCT, nesting limited to four, traps under it record the executed address in APR. PXCT over MOVE and BLT becomes the kernel's hardware-checked path to user memory, copyin and copyout in one instruction; the hand method stays as fallback. Budget 42 of 64, 22 free. |
| 2026-10-26 | DMUL at 45 and DDIV at 46 in the C shape, not the KL10's: pair × pair to the low 36 bits, and pair ÷ pair with aux selecting quotient, remainder or their unsigned forms (DDIV, DMOD, DDIVU, DMODU), so no four-register quad. Names kept with the shift accepted; the borrowed-name list is now six. Budget 41 of 64, 23 free; 4x full except 47. |
| 2026-10-26 | SUBM added at 51 with the sane meaning, memory ← memory − R, the PDP-10's spelling kept with a shifted meaning (joining JRST, ADC/SBC, RTI on that list). Flag writer; result-skip aux. Nine flag writers. Budget 39 of 64, 25 free. |
| 2026-10-26 | Opcode map regrouped: PUSH and POP swapped to 17 and 16 so the low bit of every 1x opcode is the direction (even to registers); 4x is pairs and blocks (40 DMOVE, 41 DMOVEM, 42 BLT, 43 DADD, 44 DSUB); 5x holds the memory twins of 2x at the same low digit (50 ADDM, 56 Boolean to memory). Added DADD and DSUB (KL10 names, flag writers, result-skip aux), making eight flag writers. IMUL, MULU, IDIV, DIVU and IDIVU defined under MUL and DIV's aux. SETZ and SETO as assembler aliases for SETZM and SETOM in mode 0. XCT left undecided. Budget 38 of 64, 26 free. |
| 2026-10-26 | Five opcodes added at 40–44 on the reference tab: ADDM (sixth flag writer, result-skip aux), the Boolean-to-memory group in the PDP-10's CA forms (ANDM, IORM, XORM, EQVM, ANDCAM, ORCAM, SETCAM; IORM/ANDCAM are BIS/BIC on a CSR), DMOVE and DMOVEM (pair moves, auto-step by two, immediate traps), and BLT (ascending, interruptible, fill trick defined, BLTB byte form at aux 1). MOVEA added under MOVE aux 5 as the LEA. Halfword moves declined: the byte instructions are the halfword instructions here. SUBM, ADCM, SBCM and the B forms declined. Budget 36 of 64, 28 free. |
| 2026-10-26 | Test, skip and jump class entries settled on the reference tab: CAM/CAMU compare R against op; SKIP loads R whether or not it skips, reg 7 tests alone; TDN as settled; AOS/SOS step memory and skip, mode 0 steps a register; AOJ/SOJ step R and jump under the jump-target rule. No operand fetch is short-circuited. The Instruction set tab is complete: map, conventions and all four classes. |
| 2026-10-26 | Arithmetic class entries settled on the reference tab. ADD/SUB/ADC/SBC with the result-skip table and the C-as-borrow rule. MUL and DIV as settled, aux reserved for MULU/IMUL and DIVU/IDIV. Boolean group numbered: AND, IOR, XOR, EQV, ANDCM, ORCM, SETCM, complement on the operand side, one spare. Shifts: LSH, ASH, ROT and the pair forms LSHC, ASHC, ROTC; count is the operand's signed value, positive left; counts at or past the width saturate, rotates wrap; constant counts need the I form, and the assembler warns on a bare absolute count. |
| 2026-10-26 | SIXBIT names settled: PDP-10 encoding (ASCII minus 040), three per word at positions 12, 6, 0, space-padded, fixed length so a six-character name is two words compared with two CAMs. Names only; text is 9-bit ASCII. Squoze and RADIX-50 declined: no gain over three in 18 and a multiply per character. Unpack/pack idioms recorded with the register-planning rule that EXT's field lands in R+1. |
| 2026-10-26 | Move class entries settled on the reference tab. MOVE aux: MOVN, MOVM, SWAB (the PDP-11 name, since the halves are bytes and MOVS would promise address halves), EXCH. MOVEM aux: SETZM, SETOM, MOVNS (a self op on the AOS/SOS reg rule, reg 7 = no load). LDB's eight codes spelled LDB/LDB8/LDBS/LDB8S and their N forms; STB8; EXT/EXTS/EXTN/EXTSN; descriptor with high bits or p+s over 18 traps. PUSH/POP: empty mask is a no-op, own bit traps, entry frame leaves PC at 0(ISP) and ST at 1(ISP). Stores to an immediate trap. Corrected the trap listing's saved-PC offset to (ISP). |
| 2026-10-26 | Control class entries settled on the reference tab: HALT takes a 12-bit halt code, is privileged, and under the emulator suspends the cycle loop rather than exiting; TRAP legal in both modes; JRST ±4K from the next instruction; JFCL clears the masked flags always and jumps if any was set, reg 7 = mask 7; JSP saves the address after the whole instruction; PUSHJ evaluates the target before the push; POPJ its mirror with no check on the popped address; JUMPA = aux 4, NOP = 070100. Jump targets: mode 0 and immediate trap, the PDP-11 JMP rule. |
| 2026-10-26 | Instruction-set conventions settled on the reference tab: flags written by exactly five instructions (C and V by ADD/SUB/ADC/SBC, ND by DIV), C after subtract is the borrow; reset ST has PRI 7; reg 7 and idx 7 defaults; PC-relative and JRST measured from the next instruction; LDB/STB on a word operand use its low byte; operand side effects precede the result write; reserved aux or reg encodings trap; opcodes 40–77 unassigned and trapping until claimed, not permanently illegal. |
| 2026-10-26 | Opcode map settled on the new Instruction set tab: first octal digit is the class (0 control, 1 move, 2 arithmetic, 3 test/skip/jump), second is the instruction; 00 illegal so zeroed memory traps; 40–77 one contiguous reserve. Per-instruction entries (operation, aux, flags, traps, corner cases), the flag rules, reset state and the four placeholder definitions are the next session's work, written together with the emulator's opcode table. |
| 2026-10-26 | Disk packing settled in the controller: DMA address and count in its I/O block, nine sectors in, 2,048 whole words out. Two DDTs settled: executive DDT in ROM entered at level 7 or by kernel call; user DDT copied from ROM into the process, breakpoints in shared code need a private copy. No open items remain in the doc. |
| 2026-10-26 | TEST adopted as TDN, the PDP-10 test-direct family: AND reg with op, skip on the aux condition, nothing stored; TDN, TDNE, TDNN, TDNA by name, TRNE etc. as the immediate aliases. PACK dropped: 8-bit LDB/STB and the controller-side dense packing cover the octet work. Budget 31 of 64, 33 free, no proposals outstanding. |
| 2026-10-26 | C ABI settled: char 9 bits unsigned, int 18, long 36 in a pair (high in Rn), pointers 18 with char\*/void\* as byte index; sizeof char 1, int 2, long 4, pointer 2, the PDP-11's numbers; C89, no long long. Two register arguments in R0 and R1, return in R0 or R0:R1, R2–R4 callee-saved, R5 frame pointer (omittable), R6 stack; rest of the arguments on the stack right to left, caller pops; varargs spilled by the callee. Four register arguments declined: with seven registers it would leave one survivor across a call. Text and data placement left to the linker: two-segment map under an OS, physical for standalone. |
| 2026-10-26 | Firmware settled: ROM is a machine Forth (about seventy words, \~1,100 words of code, DOES> kept, ANS extras left out) plus DDT with the opcode table, in 4K. The inline assembler, the editor and anything larger are loadable, not in ROM; ROM DDT deposits octal. Scaling thesis recorded: one ROM image from a Pico 2 emulator appliance that never boots an OS up to the full FPGA machine that does. |
| 2026-10-26 | I/O model settled: memory-mapped, 4K-word page at 10000–17777 just above the ROM, placed low so the stacks and ISP's wrap never border a device. 16-word blocks, CSR at word 0 (READY bit 17, ERROR 16, interrupt enable 6, level in 0–2), data at word 1, non-destructive reads. APR and PI are the top two blocks; ISP is PI's data word. DATAI/DATAO/CONI/CONO kept as reg-first macros over MOVE and MOVEM. UIO dropped from ST (bit 13 spare); user I/O is a mapping. I/O opcode dropped: 32 of 64, 32 free. ROM fixed at 4K words for a machine Forth plus DDT; the page moves to 20000 if 8K is ever needed. |
| 2026-10-26 | Protection settled: two segments split at bit 17 (low = byte-addressable data, high = code, write-protectable and shareable), word-granular base and limit, checked and relocated in user mode only, exec mode unrelocated. Traps on limit, protected write, carry-out, privileged instruction, any user use of ISP. Faults not restartable; stack growth by system call. Kernel reaches user space by base and limit from APR. SPEC dropped: processor state lives in the APR and PI devices via DATAI/DATAO/CONI/CONO, exec-only even under UIO; ISP per process through PI. Budget 33 of 64, 31 free. |
| 2026-10-26 | Interrupts and traps settled. Seven levels, 7 highest (PDP-11 sense), a request at or below PRI held off. Slots per level, device-to-level by CONO with hardware defaults (console 7, clock 6, disk 5, UART 4). Slot map in the PDP-10's low-core style: TRAP at 40, levels 1–7 at 42–57, illegal 60, privileged 62, bounds 64, trace 66, 70–77 spare. Entry pushes ST and PC, clears U and T, sets PRI for interrupts only; interrupts taken between instructions. TRAP number read back from the instruction. Device-supplied vectors declined. Console key at level 7 enters the executive DDT. |
| 2026-10-26 | Status word settled. Right byte is the user's: C, V, ND at bits 0–2 matching JFCL's mask, T (trace) at bit 3, rest spare. Left byte is the kernel's: U (user mode) at 9, PRI (interrupt priority 0–7) at 10–12, UIO at 13, rest spare. A user-mode POP or RTI of ST loads only the right byte. Priority lives in ST, PDP-11 style, so RTI dismisses a level for free; traps leave PRI unchanged. ND replaces V as DIV's error flag, superseding today's MUL/DIV entry on that point. |
| 2026-10-26 | MUL and DIV settled on a register pair in the PDP-10 shape: MUL leaves the 36-bit product high in reg, low in reg+1; DIV takes the 36-bit dividend from the pair, quotient to reg, remainder to reg+1. Divide by zero or quotient overflow sets sticky V and leaves the pair unchanged. The full product is one DSP slice on a 7-series, so it costs nothing. aux stays free; MULU/DIVU and IMUL/IDIV are the first candidates for it. Entropy source moved to the I/O design. |
| 2026-10-26 | External memory restated as a lane-alignment rule: no chip may span bit 9. Candidates: FPGA block RAM (natively ×18, a 100T holds the whole space), the 18 Mbit ×18 sync SRAM, two ×16 async SRAMs one per halfword, or four ×8 DIPs at 8+1. The three-×8 6-bit layout is out. Still proposed. Housekeeping: five settled open-question items ticked. |
| 2026-10-25 | EXT/DEP recast as register field operations. reg holds the word and reg+1 the field; the operand is the descriptor (p in bits 11–6, s in bits 5–0, octal pp ss), usually immediate. EXT's aux gives EXTS (sign-extend) and EXTN (skip if nonzero). This replaces the descriptor register named by aux, which spent a register on what is nearly always a constant. |
| 2026-10-25 | Tidy-up: the mode + idx operand specifier, index 0 as an ordinary register, and the aux skip-condition field promoted from proposed to settled. Native disk format settled as the dense layout. Opcode budget recounted: 34 of 64 (24 settled, 2 proposed, 8 placeholders), 30 free. |
| 2026-10-25 | Result-skips on ADD, SUB, ADC and SBC: aux holds a condition tested on the result, so any step size can skip, not just AOS/AOJ's 1. The Boolean ops and shifts keep aux as their function select. The four arithmetic ops leave the aux reserve, which now covers MOVE, MOVEM, MUL, DIV, PUSHJ, JSP and JFCL. |
| 2026-10-25 | ROM low in memory with Forth and DDT; PC resets to 0 and runs linearly, Z80 style. Interrupt and trap vectors are fixed two-word ROM slots, each JUMPA @VEC+n through a RAM table the OS fills. The kernel runs unrelocated, so DDT stays reachable after boot. |
| 2026-10-25 | Byte addressing settled as B. C's char \* is one word, word address × 2 + half, the same byte index LDB takes in idx; byte data lives in the low 128K words of each process. Fat pointers rejected as the default: no base + byte-register mode, and void \*, malloc and memcpy would all turn fat. |
| 2026-10-12 | Naming rule: PDP-10 vocabulary on a PDP-11 skeleton. PDP-10 name where one with the same meaning exists, PDP-11 name where only it has one, new name only when neither does. Applied: JFL renamed JFCL (it already clears the flags it tests); SHIFT spelled LSH/ASH/ROT; BOOL spelled as its seven PDP-10 names; IO spelled DATAI/DATAO/CONI/CONO; every operand instruction gets an I-suffixed immediate alias. JRST, ADC/SBC, RTI kept with their shifted meanings. ST left as is; PS considered and not taken up. |
| 2026-10-11 | Unsigned compares: CAMU, one opcode, same aux condition table as CAM, CAIU by mode. Mnemonics put U after the condition: CAMLU, CAMLEU, CAMGU, CAMGEU, CAILU and so on. SKIP, JUMP, AOS/SOS and AOJ/SOJ stay signed only. Software sign flip and carry-flag sequences rejected as two to four instructions per pointer compare. Opcode budget 35 of 64 unchanged, CAMU moves from proposed to settled. |
| 2026-10-11 | Skip length: a taken skip reads the next instruction's first word and advances by its length (2 when an operand specifier has mode 6 or 7, or idx 7 with mode 2 or 3; else 1). One extra fetch on a taken skip. Any instruction may follow a skip. |
| 2026-10-11 | Mask layout: bit n = Rn, bit 7 = PC, bit 8 = ST. PUSH stores in descending bit order, POP loads in ascending order. Interrupt entry order changed to ST then PC (was PC then ST, 2026-10-04) so the hardware frame equals PUSH ISP, {ST, PC} and one POP restores and returns. |
| 2026-10-11 | PSH and PUL renamed PUSH and POP. The mask is the operand and a single register is a one-bit mask, so the PDP-10 spellings PUSH R6, R0 and POP R6, R0 are the same opcodes. POPJ is POP with only the PC bit; RTI is POP ISP, {ST, PC}. |
| 2026-10-11 | LDBN: the spare LDB aux bit means skip if the loaded byte is nonzero. Operand order: the register operand is always written first and the mnemonic gives the direction; MOVE loads, MOVEM stores, LDB loads, STB stores, DEP deposits into its operand. |
| 2026-10-11 | Stacks grow downward (pre-decrement push, post-increment pull). Mask is 8 bits plus a ninth for ST; push order PC, R6 … R0, ST. ISP resets to 0 and wraps to the top of memory; no stack has a fixed address otherwise. Interrupt pushes PC then ST; RTI = PUL ISP, {ST, PC}. R6 return stack, R5 second stack by convention. Overflow left to protection. |
| 2026-10-11 | Calls: PUSHJ and JSP are opcodes; POPJ, PUSH and POP are aliases over PUL and PSH masks. Skip return is AOS (R6) then POPJ, unchanged; no return-and-skip opcode. JRST is a one-word PC-relative jump with a 12-bit displacement, always one word; JUMPA is the long form. |
| 2026-10-11 | Register map: seven general registers R0–R6; PC and ISP dedicated, outside the file. idx code 7 denotes the PC in operand specifiers (modes 0, 1, 4, 5 with it trap); reg code 7 names ISP in stack instructions and is reserved elsewhere. No data instruction writes the PC. |
| 2026-10-11 | Byte width: LDB/STB take 8 or 9 bits, signed or unsigned, in two aux bits; an 8-bit store clears bit 8. Widths 6 and 7 dropped. EXT/DEP take p and s from a descriptor register named by aux; packed SIXBIT uses them. Spare LDB aux bit proposed as skip if nonzero. |
| 2026-10-11 | Bit numbering: 0 = LSB, 17 = MSB. Matches the PDP-11, the 6809, Verilog and C; big-endian byte order is unaffected. EXT/DEP positions count from the LSB, as the PDP-10's P field does. |
| 2026-10-04 | Carry: a status word with C and V (V sticky), set only by arithmetic; ADC/SBC; JFL jumps on flags and clears them. Interrupts push PC then status. Result-skips on ALU ops proposed. |
| 2026-10-04 | Condition order never E L LE always N GE G. aux 0 never skips, and bit 2 negates every condition. |
| 2026-10-04 | Byte addressing: B (word-addressed, byte index) is the recommendation. Devices use word-wide I/O registers. How C represents `char *` is still open. |
| 2026-10-04 | Registers: R0–R6 general, any of them a stack pointer; R7 = PC; ISP outside the eight. Replaces the fixed S and U registers. |
| 2026-10-04 | The indirect bit stays folded into the deferred modes; no separate I bit. |
| 2026-10-04 | Byte addressing left open between A and B; C (PDP-10 byte pointers) ruled out. |
| 2026-10-04 | Compare-and-skip instead of general condition flags. |
| 2026-10-04 | 6-bit opcode in a 6\|3\|3\|3\|3 layout, replacing the original 7-bit opcode with an I bit and 4 reserved bits. Mnemonics vary by mode. |
| 2026-10-04 | Stacks follow the 6809 model: S and U both usable at once. |
| 2026-10-04 | Base: 18-bit big-endian words, 9-bit bytes, two stacks at the top of memory. |
