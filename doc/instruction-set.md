# Instruction set

Oct 26, 2026

The reference card: every number the emulator, the assembler and the disassembler need, drawn from the decisions on the design tab. The opcode map is settled 2026-10-26; the entries below it are being written family by family.

## Opcode map

The first octal digit of the opcode is the class and the second is the instruction. Opcode 00 is illegal on purpose, so zeroed memory traps rather than running, as on the PDP-10. 4x holds the pair and block operations and 5x the memory-destination twins of 2x, in 2x's order and packed from 50 so the live slots are contiguous: ADDM, SUBM, the Boolean group. In 1x and 4x the low bit is the direction: even toward registers, odd toward memory. 6x is test-and-modify, opened by TDZ. 7x, the top of the space, is the system class: XCT, WAIT, SPL, so an opcode with both high bits set is a system instruction. 47 is held for CMPB, a byte-string compare in BLT's shape, should C's memcmp prove hot enough. The remaining slots are unassigned.

| Octal | 0x: control | 1x: move | 2x: arithmetic | 3x: test, skip, jump |
| --- | --- | --- | --- | --- |
| x0 | 00 illegal | 10 MOVE | 20 ADD | 30 CAM |
| x1 | 01 HALT | 11 MOVEM | 21 SUB | 31 CAMU |
| x2 | 02 TRAP | 12 LDB | 22 ADC | 32 SKIP |
| x3 | 03 JRST | 13 STB | 23 SBC | 33 TDN |
| x4 | 04 JFCL | 14 EXT | 24 MUL | 34 AOS |
| x5 | 05 JSP | 15 DEP | 25 DIV | 35 SOS |
| x6 | 06 PUSHJ | 16 POP | 26 Boolean | 36 AOJ |
| x7 | 07 JUMP | 17 PUSH | 27 shifts | 37 SOJ |

An instruction word reads as six octal digits: opcode, reg, mode, idx, aux. The mask form (PUSH, POP) uses the last three digits as the register mask; the 12-bit form (JRST, TRAP) uses the last four as the displacement or trap number.

| Octal | 4x: pairs and blocks | 5x: memory twins of 2x |
| --- | --- | --- |
| x0 | 40 DMOVE | 50 ADDM |
| x1 | 41 DMOVEM | 51 SUBM |
| x2 | 42 BLT | 52 Boolean to memory |
| x3 | 43 DADD |  |
| x4 | 44 DSUB |  |
| x5 | 45 DMUL |  |
| x6 | 46 DDIV |  |
| x7 | 47 held for CMPB |  |

| Octal | 6x: test and modify | 7x: system |
| --- | --- | --- |
| x0 | 60 TDZ | 70 XCT, with PXCT by aux |
| x1 | 61 TDO | 71 WAIT |
| x2 | 62 TDC | 72 SPL |
| x3–x7 | unassigned | unassigned |

## Conventions

Settled 2026-10-26. These rules apply to every entry below unless the entry says otherwise.

**Entry shape.** Opcode in octal; format (operand, mask or 12-bit); the operation in one line; the aux table; flags written; traps raised; corner cases. In the operation line `op` is the operand's value and `addr` its address, so a load reads `op` and a store writes `addr`; for jumps and calls the operand is `addr`, the target, as E is on the PDP-10. `R` is the register named by reg. Arithmetic is modulo 2^18 and signed means two's complement.

**ST.** ST is the status word, an 18-bit register and the ninth name a PUSH or POP mask can carry. Its layout is defined once, on the design tab under Status word: C, V and ND at bits 0–2, T (trace) at bit 3, SKIP (a skip is owed) at bit 4, TP (a trace is pending) at bit 5, U (user mode) at bit 9, PRI (interrupt priority) at bits 10–12, everything else spare. The right byte, bits 0–8, belongs to the user and the left byte to the kernel, so a user-mode load of ST writes only the right byte. Everything on this tab that names ST, the flags, Reset, TRAP, JFCL, PUSH, POP and SPL, means that register and that layout.

**Flags.** Exactly nine instructions write flags. ADD, SUB, ADC, SBC, ADDM, SUBM, DADD and DSUB write C and V; DIV writes ND. Nothing else touches a flag: not AOS, SOS, AOJ or SOJ, not MUL, not the shifts or the Boolean group. C after SUB or SBC is the borrow, 1 when the subtraction went below zero, and SBC subtracts C as a borrow, so a multiword chain is ADD, ADC, ADC and SUB, SBC, SBC with nothing inverted. C is not sticky: each of the eight sets or clears it. V and ND are sticky, set but never cleared except by JFCL or a load of ST. No skip or jump reads a flag; only JFCL, ADC and SBC consume them.

**Reset.** PC 0. ISP 0, so the first push lands at 777777. ST all zero except PRI, which is 7 so nothing interrupts until the ROM lowers it: exec mode, T clear, flags clear. R0–R6 and RAM are undefined, which the emulator renders as zero. Every device resets with its interrupt enable clear.

**reg code 7.** Names ISP in PUSH, POP and PUSHJ, and so in the aliases POPJ and RTI. Means "no register" in SKIP, AOS and SOS, which then test or modify memory alone. Is illegal in every other instruction and traps to 60. The register-pair instructions EXT, DEP, MUL and DIV also trap on reg 6, since there is no R7 to pair with.

**idx code 7.** Names the PC in modes 2, 3, 6 and 7: immediate, absolute, relative and relative deferred. Modes 0, 1, 4 and 5 with idx 7 trap to 60. PC-relative means relative to the address of the next instruction, after any extension word, and JRST's 12-bit displacement is measured the same way, so the assembler and the disassembler share one subtraction.

**Assembler syntax.** PDP-10 mnemonics over PDP-11 operand notation, which is the naming rule applied to operands: `Rn` is mode 0, `(Rn)` 1, `(Rn)+` 2, `@(Rn)+` 3, `-(Rn)` 4, `@-(Rn)` 5, `X(Rn)` 6 and `@X(Rn)` 7. With the PC as index, `#X` is immediate (27), `@#X` absolute (37), a bare `X` PC-relative (67) and `@X` relative deferred (77); the assembler computes the displacement for a bare `X`, so `MOVE R1, 1000` and `MOVE R1, @#1000` reach the same word, the first position-independent. `@` always means one more level of deferral and nothing else. The I suffix is sugar for `#`: `MOVEI R1, 7` assembles to the same word as `MOVE R1, #7`. Since `@#X` is the deferred form of `#X`, `MOVEI R1, @1000` is `MOVE R1, @#1000` and loads the word at 1000, which is what the spelling does on a PDP-10 too, except that the J18 takes the whole word and stops after one level. An I-form takes a bare expression, optionally with `@`, and nothing else; a redundant # is accepted, so CAIE R0, #5 is CAIE R0, 5 (settled 2026-10-29): `MOVEI R1, (R2)` and `MOVEI R1, 4(R2)` have no immediate-mode encoding, and the assembler rejects them naming the non-I form. Two I-forms that the rule would spell name instructions that always trap, EXCHI by the store rule and MOVEAI because an immediate has no address; the assembler rejects both by name and the mnemonic table does not list them, so there are 360 spellings. The DDT disassembles 27 as `#` and 37 as `@#`, never as an I-form. Register masks are the brace lists below. Settled 2026-10-26.

**Which spelling.** Several spellings load the same value, and the spelling says what it is. `MOVEA R, X` is the address of something in the image, PC-relative so it travels with the code: `MOVEA SCR1, ICONS`. `MOVEA R, n(Rm)` is the word address n from Rm: `MOVEA RSP, -DSTKL(DSP)`, `MOVEA T, 4(H)`. The 6809's LEA is the ancestor, `LEAX MSG,PCR` and `LEAX 4,Y`, without its limit to the index registers or its Z flag. `#X` is a value fixed at assembly: a constant, a character, a count, an address known by number such as CONTAB or a device register, or a byte address in the image, `#STR*2`, which ties the code to its origin. Byte pointers step with ADD and SUB; MOVEA names words. The PDP-10's MOVEI is both the immediate load and the address load. The J18 gives the second to MOVEA, so MOVEI is only `MOVE #`, accepted for the hand that types it from habit; the I-forms of other instructions are unaffected, since in CAI and its kin the letter fills the operand slot of the name, before the condition. Settled 2026-11-02.

**Assembler symbols.** Symbols are case-insensitive everywhere: the assembler folds every identifier to upper case at symbol-table lookup, not in the lexer, so listings and diagnostics show what was written. C89 permits an implementation to ignore case in external identifiers, and the Minix 2 tree never distinguishes two names by case (780 functions and 254 globals checked), so compiler output assembles as-is. Mnemonics are case-insensitive as well. Length is what the build mode controls. The default mode takes names of any length, which the pcc back end needs: 62 families of Minix function names collide at six characters (`clock_handler`, `clock_stop`, `clock_task`, `clock_time`; `dev_io`, `dev_ioctl`). Strict mode, which the ROM build turns on with a switch or a directive at the top of the file, requires at most six characters from the SIXBIT set and errors on anything longer or outside it, never truncating; every mnemonic already fits (the longest are six: `SETCAM`, `ANDCAM`, `LDB8SN`, `CAMLEU`, `EXTSNI`). DDT's symbol table holds each name as two SIXBIT words and a value word, three words per entry at a fixed stride, and the Forth dictionary packs names the same way. The assembler converts to SIXBIT only when it writes that table (`.SYMTAB`, below), and refuses there, naming both, any two names that collide after truncation, so a C-compiled program reaches DDT with its ambiguities listed before the session rather than discovered during it. Settled 2026-10-27.

**Assembler dialect.** `;` opens a comment that runs to the end of the line. Numbers are octal; a trailing dot makes them decimal, so `17.` is seventeen, and there is no `^D` or `^O`. Pseudo-ops carry MACRO-11's dot names: `.WORD`, `.BYTE`, `.BLKW`, `.ASCII`, `.ASCIZ`, `.SIXBIT`; `=` assigns a symbol and `.` is the location counter. A pseudo-op is not a symbol, so `.SIXBIT` at seven characters is outside the strict rule. A string is delimited by a pair of `"` or a pair of `|`, each literal inside the other, which keeps most of what MIDAS's arbitrary delimiters gave (FOURTH writes `CODE |?STACK|`) while the lexer recognizes a string anywhere without the parser's help. Backslash escapes are `\n`, `\t`, `\\`, the delimiter, and `\nnn` octal up to `\777`, so the pcc back end can emit any C string through `.ASCIZ`. A one-character string is a value in an expression, `MOVEI R0, "A"`, so there is no separate character-constant syntax. Settled 2026-10-27.

**Assembler decisions from the build.** Four points the build of asm/ settled, 2026-10-27. Expressions have two priorities, `* / &` above `+ - !`, all left-associative, as a C programmer and the pcc back end expect; MACRO-11's strict left-to-right was declined because `BUF+N*2` would be a trap for no gain. Strict mode is turned on by `.STRICT` at the top of a file or by the assembler's `:strict` switch, and since every character the lexer admits in an identifier folds into SIXBIT, length is its whole check. PXCT is written `PXCT bits, target`, the context bits first as SPL's level is, so `PXCT 1, (R1)` reads the user context and `PXCT 3, (R1)` reads and writes it; `PXCT 0` is refused, being XCT. The byte index of a label is written `STR*2`: no operator was added, since the multiplication says what is meant and pcc emits it for every char pointer anyway. The first program, rom/hello.s, assembles to the image that had been packed by hand, byte for byte.

**.LENGTH.** Added 2026-10-27 for the Forth kernel's header macro. `.LENGTH` followed by a string is an expression primary whose value is the string's character count, so FOURTH's `FLAGS+.LENGTH NAME` carries over as written, inline or through a macro parameter. Anything but a string after it is a syntax error naming the operator. It is the one MIDAS string operator the kernel needs; the rest of the header is `.NAME`.

**.ASCIC.** Added 2026-11-02 for the Forth kernel's messages. `.ASCIC` followed by a string lays down a counted string: the count in the first byte, then the text, two bytes to a word with the last padded, the form COUNT reads. The name is VAX MACRO-32's. The count is one 9-bit byte, so a string longer than 511 characters is an error. `.BYTE` and `.ASCII` each begin a new word, so the two together cannot build one.

**Register aliases.** A name assigned exactly a register name, TOS=R3, is that register everywhere a register may stand: the reg field, (Rn) and d(Rn) modes, @(Rn)+, and register lists. It is never a symbol with a value, since a value in an operand position means an address; FOURTH could write TOS=3 only because a PDP-10 accumulator field is a number. The rule is MACRO-11's R0=%0 with the % spelling dropped, as the right side already names a register. A name already in use as a symbol is refused, an alias may be reassigned like any = symbol, PC and ST cannot be renamed. Added 2026-10-28 for the kernel's SCR1=R0, TOS=R3, IP=R4, DSP=R5, RSP=R6.

**Collisions.** A word placed at an address an earlier statement already filled is an error naming both lines (address 101 already holds a word placed at line 3). .ORG may move backward: the slot block is laid at 40 below a ROM assembled from 100, and filling a gap left on purpose is normal. Only landing on an occupied word is a mistake, and before this rule the assembler overwrote it in silence, which made a stray .ORG in an included file a hazard. Added 2026-10-28, ahead of .INCLUDE.

**.INCLUDE.** .INCLUDE "file" (or |file|) puts the file's text where the line was, as C's #include does and nothing more: macros, symbols and the location counter flow across the boundary as if the text were one, and a .END inside the file ends the assembly. Paths are relative to the including file; nesting is capped at 32. The splice is made on the token stream before pass one, so every token keeps the file and line it came from, and an error inside an included file is reported as that file, its line and column, not the includer's. A file that cannot be opened, or an operand that is not a string, is an error at the directive. Added 2026-10-28, after the collision rule, so a stray .ORG in an included file is caught rather than silently overwriting. Its first use is the ROM build: the kernel and DDT in separate files, and the low core (reset word, slots, console routines) in a file the kernel includes if James prefers it out of the Forth's way.

**.SYMTAB.** Added 2026-11-06. `.SYMTAB HK, END` lays down DDT's symbol table where it stands, conventionally after a label naming its start: three words an entry, the name's first six characters as two SIXBIT words, space-padded, then the value. Labels come first, sorted by value and then by name, so typeout can scan for the nearest label at or below an address; HK labels the first of the equates, the symbols set by `=` with the predefined APR and PI among them, sorted by name; END labels the word after the table. DDT reads every entry on input and prints only labels, ITS's half-killing done by place in the table rather than by a flag, so a constant such as DSTK=50 never appears where 50 is typed out. Register aliases are not symbols and have no entry; nor have the private `$` names of macro expansions. Its size depends on every symbol, so it is set at the end of pass one, and its words at the end of pass two, when every value is final, an equate set from a later symbol included. It must therefore end the image: a word or a label after it is an error, and only assignments may follow; a second `.SYMTAB` is an error. Two names that agree in their first six characters are an error naming both.

**Macros.** Settled 2026-10-27: MIDAS's facility under dot names, since the FOURTH kernel is written in it and nobody suffered for its spelling. `.DEFINE NAME PARAM, PARAM=default` opens a definition and `.TERMIN` closes it; the body is kept as raw tokens and parsed only when expanded, so it may contain anything a line may, including other macro calls. Arguments are positional, each the tokens to the next comma at bracket depth zero, a string passing whole, so `COLON |(NAME)|,XPNAME` reads as it did. A missing argument takes its default, and a missing default is an error. Expansion splices the body into the token stream in pass one, every token stamped with the invocation's line, so the two passes are untouched and sizing stays syntactic; a label on the invocation line names the expansion's first word. A symbol in a body whose name ends in `$` is private to one expansion, renamed with the expansion's serial, so a macro may hold a loop label; the author never numbers them. A definition precedes its use, a name may not be redefined, and an expansion nested thirty-two deep is refused as a macro calling itself. `.NAME "DUP"` lays down exactly two SIXBIT words, space-padded, keeping the first six characters of a longer name (changed 2026-10-28 from an error: a Forth header matches on the length word and these two words, so 0BRANCH is legal and FOURTH's longer names carry over), the shape both the Forth dictionary and DDT's symbol table use; with it the kernel's header idiom carries over unchanged, `.WORD FLAGS!LINK` then `LINK=.-1` then `.NAME NAME`, the chain threaded by reassigning one symbol. Not yet: conditional assembly, `IRP` and `IRPC`; `.ASCIZ` replaces the one `IRPC` FOURTH uses. Added 2026-10-29: MACRO-10's apostrophe. Inside a body ' is deleted and the text on either side becomes one token, read again by the lexer, so I'CELL with CELL passed as TOIN is the symbol ITOIN and R'N with N=3 is the register R3; the join runs after parameter substitution and before $ symbols are made private, so a joined name ending in $ is private like any other. A ' not between two names, or one that reaches a parsed line outside a body, is an error naming it. Built for the kernel's VAR, which takes the cell name and derives its init-table label from it, so the table stays the one place the I-names are spelled.

**Units and sections.** Added 2026-11-23, for the C compiler's output. `j18as` takes several sources and makes one image of them. Each source named on the command line is a unit, together with whatever it .INCLUDEs. A name a unit defines, by a label or by `=`, is private to that unit unless the unit says `.GLOBL name`; a name a unit uses and does not define is whichever unit's global that is, so an external needs no directive, and one that no unit defines is reported as undefined. A global defined in two units is "already defined", as within one file. `.TEXT`, `.DATA` and `.BSS` name the section of the lines after them, text until one is given, and the image holds every unit's text, then every unit's data, then every unit's bss, units in the order given, laid out by the one location counter; an `.ORG` therefore belongs at the head of the first unit. `.END` ends its own unit, and the first one that names an entry gives the image's. All four directives fold like everything else. Both features are rearrangements of the token stream ahead of pass one, as .INCLUDE's splice is, so pass one still sees one stream, one namespace and one location counter: private names are told apart by a mark the lexer cannot produce, which no message, listing or symbol file shows, and the word a statement begins with is left alone, so a private label may be spelled like a mnemonic. None of the four directives is ever required, and one source that uses none of them is handed to pass one untouched: the ROM's image, symbol file and listing are the same bytes as before. A private name is left out of .SYMTAB, as a macro's `$` names are; the `-s` symbol file lists it as written. Not done: a label made by a macro expansion in an assembly of several units is global unless it is a `$` name, since expansion comes after the units are arranged; and there is no way to give text and data separate origins in an image that holds both, which a user process under an OS will need.

**Brackets, .ORG and .END.** Settled 2026-10-27. `[` and `]` group in an expression exactly as parentheses do, each closer matching its own opener; they exist because `(` means a register in operand position, so `#[A+B]` cannot be misread where `#(A+B)` can. They carry no literal pool: a bracketed literal placed in a pool and yielding its address, MIDAS's meaning, waits for the one instruction that would want it, DMOVE of a two-word constant, and can then be added without disturbing the grouping. `.ORG expr` is the readable spelling of `.=expr`, both legal. `.END entry` names the entry point, defaulting to the origin when bare, and stops the assembly: nothing after it is read, so a file may carry trailing notes. A magic entry label, MIDAS's GO habit, was declined as a name made special silently. The listing ends with the origin, the entry and the word count, enough to load and start an image by hand; the raw image carries neither, since for the ROM the bytes are the ROM and a header would be the object format decided by accident. The entry and origin travel in the listing now, in the DDT symbol file when it exists, and in the object format when pcc forces one. `.INCLUDE` deferred.

**A bare line is a row of cells.** Settled 2026-10-27, MIDAS's rule: a line that is only expressions assembles them as words, one per line or several across, separated by whitespace or commas, and a label on the line names the first. A colon definition's thread therefore translates from kernel.midas line for line, `XOVER` on a line being a cell and `XOVER XADD XOVER` three, which is what makes a branching definition readable: labels inside the body are ordinary labels and the branch cells sit beneath them. The branch targets lose FOURTH's `-1`, since `0BRANCH` reads its cell with `(IP)+` and stores the target as the next address to fetch. Because the lexer never hands the parser whitespace, an operator always joins: `XLIT -5` is one expression, `XLIT` minus 5, and two cells are written `XLIT, -5`. A mistyped mnemonic stays a mnemonic error: an unknown name followed by a register, `#` or `@` is reported as not a mnemonic rather than becoming a cell and an undefined symbol. `.WORD` remains for a row that wants to say so.

**Byte operands.** LDB and STB take the operand specifier as a byte index: (R) is the byte at the index in R, (R)+ steps by one byte, X(R) adds X bytes, and absolute is a byte index in the extension word. When the operand is a word rather than an index, mode 0 or immediate, the byte is the word's low byte, bits 0–8: `LDB R0, R1` loads R1's low byte into R0, extended per aux, which makes an 8-bit mask one instruction, and `STB R0, R1` replaces R1's low byte and leaves the high byte alone.

**Register masks and the brace notation.** PUSH and POP take no operand specifier. The nine bits that would be mode, idx and aux are instead a mask: bit n for Rn, bit 7 for PC, bit 8 for ST, filling the three octal digits after reg. In assembly the mask is written as a list in braces, `PUSH R6, {R2, R3}` or `POP ISP, {R0, R1, ST, PC}`, and the braces mean "these registers, as one mask": the assembler sets the bit for each name, in any order written, with `R0..R6` as the range form, and the listing shows the octal it produced. The order of transfer never comes from the list; PUSH stores in descending bit order and POP loads in ascending order, so the memory image is the same whichever way the list is written. Why a mask at all: a subroutine prologue, an interrupt entry and a whole context switch are each one instruction instead of a run of seven, and the hardware's own interrupt frame is `PUSH ISP, {ST, PC}`, so software and hardware frames have the same shape and one POP both restores and returns. Why braces rather than the octal: a reader sees which registers move without decoding bits, and the aliases stop being magic numbers, since `{PC}` is 200 and so POPJ is `POP R, {PC}`, and `{ST, PC}` is 600 and so RTI is `POP ISP, {ST, PC}`. The 6809's PSHS and PULS are the ancestor; the brace spelling is ARM's LDM and STM. A single register is a one-bit mask, so `PUSH R6, R0` and `POP R6, R0`, the PDP-10 spellings, are accepted and mean the same as `{R0}`.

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

**Side effects.** An operand specifier's auto-increment or decrement happens before the instruction's result is written, and the result write wins: `MOVE R1, (R1)+` leaves R1 holding the loaded word. A two-word instruction and a multi-register PUSH or POP are atomic with respect to interrupts. A skip is not: the instruction that skips sets SKIP in ST and the next cycle passes over the instruction at PC, so an interrupt may come between the two and its return pays the skip (2026-12-29).

**Faults.** An instruction that faults is undone: R0–R6, ISP and ST are as they were when it began, whatever its operand specifier or its stack pointer had stepped, and the saved PC is its first word, so it can be run again. BLT alone keeps its registers, at the word where it stopped. Words already stored stay stored. The rule is on the design tab under Protection and privilege.

**Illegal encodings.** Opcode 00 is illegal by design. Unassigned opcodes, the empty slots of 4x through 7x, are not permanently illegal: they trap to 60 until an entry claims them. A reserved aux bit or reserved reg code in an assigned opcode also traps to 60 rather than being ignored, so a future variant can never have been silently misused by old code. In every case the saved PC is the address of the instruction's first word, as at every fault since 2026-12-29, so a handler finds the offending word at the saved PC; TRAP, which is not a fault, still saves the PC past itself.

## Control: opcodes 00–07

Settled 2026-10-26. POPJ is listed here beside PUSHJ as its mirror, though it is encoded as a POP.

**Jump targets.** For JFCL, JSP, PUSHJ and JUMP the operand is an address: mode 1 `(R)` jumps to the address in R, modes 2–7 follow the usual rules, and `@(R)+` is the direct-threaded NEXT. Two modes have no meaning as a target and trap to 60: mode 0, since a register is not an address, and immediate, mode 2 with idx 7, since the target would be the extension word itself. This is the PDP-11's rule for JMP.

**00 illegal.** Any word with opcode 00 traps to 60, the saved PC that of the word. Exists so that zeroed memory stops.

**01 HALT n.** 12-bit form; n is a halt code. Privileged: traps to 62 in user mode. In exec mode the processor stops fetching with PC at the next instruction and n displayed, on the panel or in the emulator's report, as the KA10 showed the address of a JRST 4. A halted processor still takes the level-7 console interrupt, which is how it resumes into the executive DDT; other levels stay pending. Under the emulator HALT sets a halted flag and the cycle loop returns to its caller with n, so the REPL can examine the machine and continue at PC. Flags: none.

**02 TRAP n.** 12-bit form. Pushes ST, then the PC of the next instruction, to ISP; clears U and T; sets PRI to 7, as every entry does (2026-11-25; it left PRI alone before); jumps through slot 40. Legal in both modes: the system call in user mode, the kernel's own entry to DDT in exec mode. The handler reads n from the word at the saved PC minus one. Flags: none.

**03 JRST disp.** 12-bit form, signed: PC ← next + disp, reaching 2048 words back and 2047 forward from the next instruction. Always one word, which the skip-return idiom relies on. The assembler errors out of range rather than widening; JUMPA is the long form. Flags: none.

**04 JFCL mask, addr.** Operand form, but reg is a flag mask, not a register: bit 0 C, bit 1 V, bit 2 ND, matching ST bits 0–2. The masked flags are cleared, and if any of them was set, PC ← addr. aux is free and reserved. reg 7 is the mask 7, all three flags, the one legal use of reg 7 outside the stack instructions. JFCL 0 clears nothing and never jumps. Flags: clears the masked ones.

**05 JSP R, addr.** R ← address of the next instruction, after any extension word; PC ← addr. The leaf call: a routine entered by JSP returns with `JUMPA (R)`, the PDP-10's JRST (AC). reg 7 traps. Flags: none.

**06 PUSHJ R, addr.** R ← R − 1; memory\[R\] ← address of the next instruction; PC ← addr. reg 7 names ISP. The target is evaluated before the push, by the side-effect rule, so `PUSHJ R6, (R6)` jumps to what R6 pointed at before the decrement. No bounds check: a stack is as safe as its segment limit. Flags: none.

**POPJ R.** PUSHJ's mirror in every respect: PC ← memory\[R\]; R ← R + 1. reg 7 names ISP. The popped word is taken as an address with no check, as PUSHJ pushes one with none, and the jump takes effect before the next fetch. Encoded as `POP R, {PC}`, opcode 16 with mask 200, so it has no target operand of its own and the jump-target rule does not arise. Flags: none.

**07 JUMP R, addr.** Operand form; aux is the condition on R: 0 never, 1 E, 2 L, 3 LE, 4 always, 5 N, 6 GE, 7 G, bit 2 negating. If the condition holds, PC ← addr. JUMPA is aux 4 with reg ignored and assembled as 0. reg 7 traps. NOP is JUMP never in mode 1 with idx R0, the word 070100: one word, no operand side effect, no memory reference; the assembler emits exactly that word so a disassembler can name it. Flags: none.

## Move: opcodes 10–17

Settled 2026-10-26. The low bit of the opcode is the direction: even toward registers (MOVE, LDB, EXT, POP), odd toward memory (MOVEM, STB, DEP, PUSH). A store to an immediate operand, mode 2 with idx 7, traps to 60 in every instruction of this class, since the target would be the extension word in the instruction stream.

**10 MOVE R, op.** R ← f(op) by aux. None of the variants writes a flag: MOVN of 400000 wraps silently, as the PDP-10's MOVN does with its flag ignored. EXCH on an immediate traps by the store rule; EXCH in mode 0 swaps two registers.

| aux | Name | R ← |
| --- | --- | --- |
| 0 | MOVE | op |
| 1 | MOVN | −op |
| 2 | MOVM | abs(op) |
| 3 | SWAB | op with its two bytes exchanged (the PDP-11 name: the halves here are bytes, not the PDP-10's address-sized halves, so MOVS would mislead) |
| 4 | EXCH | op, and addr ← the old R |
| 5 | MOVEA | addr, the operand's own address (the PDP-10's MOVEI-as-LEA); mode 0 and immediate trap, having none |
| 6–7 | reserved | trap to 60 |

**11 MOVEM R, addr.** addr ← f(R) by aux. Mode 0 is a register-to-register copy in the reverse direction, legal and pointless. MOVNS is a self operation like AOS and SOS and follows their reg rule. SETZ R and SETO R are the assembler's names for SETZM and SETOM in mode 0: a one-word clear or set of a register, where MOVEI R, 0 is two words.

| aux | Name | addr ← | R |
| --- | --- | --- | --- |
| 0 | MOVEM | R | unchanged |
| 1 | SETZM | 0 | ignored, assembled 0 |
| 2 | SETOM | 777777 | ignored, assembled 0 |
| 3 | MOVNS | −memory\[addr\] | the result too, unless reg is 7 |
| 4–7 | reserved |  | trap to 60 |

**12 LDB R, op.** The operand is a byte index; mode 0 and immediate take the word's low byte, per the conventions. All eight aux codes are meaningful and the mnemonic spells the bits: bit 0 width, bit 1 sign, bit 2 N. Flags: none.

| aux | Name | R ← |
| --- | --- | --- |
| 0 | LDB | the 9-bit byte, zero-extended |
| 1 | LDB8 | its low 8 bits, bit 8 ignored, zero-extended |
| 2 | LDBS | the 9-bit byte, sign from bit 8 |
| 3 | LDB8S | its low 8 bits, sign from bit 7 |
| 4–7 | LDBN, LDB8N, LDBSN, LDB8SN | the same, then skip if the byte is nonzero |

**13 STB R, addr.** Stores R's low 9 bits at the byte index; aux 1, STB8, stores its low 8 bits with the byte's bit 8 cleared. aux bits 1 and 2 are reserved and trap. R is unchanged. Mode 0 replaces the register's low byte and leaves its high byte alone. Flags: none.

**14 EXT R, desc.** Register pair: R holds the word and is unchanged; R+1 ← the field. The descriptor is the operand, usually immediate (EXTI): p in bits 11–6, s in bits 5–0. A descriptor with bits 17–12 nonzero, or with p + s over 18, traps to 60; s = 0 yields 0. aux bit 0 S sign-extends from bit s−1 of the field, bit 1 N skips if the field is nonzero, bit 2 is reserved: EXT, EXTS, EXTN, EXTSN. reg 6 traps. Flags: none.

**15 DEP R, desc.** Register pair: R's field (p, s) ← the low s bits of R+1; R+1 unchanged. Same descriptor rules as EXT. aux is reserved and nonzero traps. reg 6 traps. Flags: none.

**17 PUSH R, {mask}.** Mask form, the low 9 bits of the word: bit n is Rn for 0–6, bit 7 is PC, bit 8 is ST. For each set bit in descending order, ST, PC, R6 … R0: R ← R − 1, memory\[R\] ← the value, so R0 ends nearest the top. The PC pushed is the address of the next instruction. ST is pushed whole in either mode. reg 7 is ISP. An empty mask is a legal no-op; the pointer register's own bit set traps to 60. The hardware's interrupt and trap entry is this instruction on ISP with mask 600, which leaves PC at 0(ISP) and ST at 1(ISP). Flags: none.

**16 POP R, {mask}.** For each set bit in ascending order, R0 … R6, PC, ST: the value ← memory\[R\], R ← R + 1. A load of PC or ST takes effect after the instruction and before the next fetch; in user mode a load of ST writes only the right byte, bits 0–8. reg 7 is ISP. An empty mask is a no-op; the pointer register's own bit traps to 60. POPJ is mask 200 and RTI is mask 600. Flags: none, except as a load of ST sets them.

## Arithmetic: opcodes 20–27

Settled 2026-10-26.

**20 ADD, 21 SUB, 22 ADC, 23 SBC: R, op.** R ← R + op, R − op, R + op + C, R − op − C. These are the four flag writers: C is the carry out of bit 17 for ADD and ADC and the borrow for SUB and SBC; V is set, sticky, on signed overflow. aux is the result-skip condition, tested on the 18-bit result as a signed number: 0 never, 1 E, 2 L, 3 LE, 4 always, 5 N, 6 GE, 7 G. Mnemonics put the condition last and I before it: ADD, ADDE, ADDL, ADDI, ADDIL, SUBE, SBCN. The always forms exist because the table does; ADDA adds and skips, and the disassembler names it.

**24 MUL R, op.** Register pair: (R, R+1) ← R × op, signed, the full 36-bit product with the high word in R. reg 6 traps. Flags: none, since a 36-bit product cannot overflow. aux: 0 MUL as above; 1 IMUL, R ← the low 18 bits of the product with R+1 untouched, C's int multiply, overflow wrapping with no flag, and reg 6 legal since no pair is written; 2 MULU, the unsigned 36-bit product in the pair; 3–7 reserved and trap.

**25 DIV R, op.** Register pair: (R, R+1) ÷ op, signed, the 36-bit dividend with its high word in R; R ← quotient, R+1 ← remainder with the dividend's sign. A zero divisor or a quotient outside 18 bits sets ND and leaves the pair unchanged. reg 6 traps. aux: 0 DIV as above; 1 IDIV, a single-word dividend: R ← R ÷ op and R+1 ← the remainder, ND on a zero divisor or on −400000 ÷ −1, which is C's / and % without sign-extending into the pair; 2 DIVU, the unsigned 36-bit dividend; 3 IDIVU, the unsigned single-word form; 4–7 reserved and trap. All four write the pair, so reg 6 traps throughout.

**26 Boolean R, op.** R ← f(R, op), aux picks f. The complement is always on the operand side, as the PDP-10's CM suffix means. Mode 0 is register to register; the immediate forms ANDI, IORI, XORI, EQVI, ANDCMI, ORCMI and SETCMI follow the I rule and match the PDP-10's names. Flags: none. No skips: aux is the function.

| aux | Name | R ← | Use |
| --- | --- | --- | --- |
| 0 | AND | R ∧ op | mask |
| 1 | IOR | R ∨ op | set bits |
| 2 | XOR | R ⊕ op | toggle |
| 3 | EQV | ¬(R ⊕ op) | equivalence |
| 4 | ANDCM | R ∧ ¬op | clear bits: C's `&= ~m`, the PDP-11's BIC |
| 5 | ORCM | R ∨ ¬op |  |
| 6 | SETCM | ¬op | complement, NOT |
| 7 | reserved |  | traps to 60 |

**27 Shifts R, op.** aux picks the kind. The count is the operand's value as a signed number: positive shifts left, negative right, the PDP-10's convention. The single-word forms shift R; the pair forms, the PDP-10's C suffix for combined, shift the 36-bit pair (R, R+1) as one quantity with R the high word, and trap on reg 6. ASH keeps the sign bit where it is, as on the PDP-10: a left shift moves the magnitude beneath it, losing bits silently where the PDP-10 would set Overflow, and a right shift fills with the sign. A right count at or beyond the width leaves a logical shift all zeros and an arithmetic one all sign bits; a left one leaves zeros, or for ASH the sign over zeros; rotates take the count modulo the width. Flags: none, so a left ASH that loses significant bits sets nothing. Clarified 2026-10-27.

| aux | Name | Width | A right shift fills with |
| --- | --- | --- | --- |
| 0 | LSH | 18 | zeros |
| 1 | ASH | 18 | the sign |
| 2 | ROT | 18 | the bits leaving the other end |
| 3 | LSHC | 36 | zeros |
| 4 | ASHC | 36 | the sign |
| 5 | ROTC | 36 | the rotated bits |
| 6–7 | reserved |  | trap to 60 |

One deviation from PDP-10 habit: there `LSH AC, 3` shifts by three because E is the count. Here the count is the operand's value, so a constant count is `LSHI R0, 3` or `LSH R0, #3`, and a bare `LSH R0, 3` would shift by the contents of word 3. The assembler warns on a bare absolute operand to a shift, since it is almost always this mistake.

## Test, skip and jump: opcodes 30–37

Settled 2026-10-26. No instruction in this class short-circuits its operand fetch: CAM with aux 0 and SKIP with reg 7 and aux 0 still read the word, which matters only on the I/O page, where a read may have a side effect, and keeps operand evaluation in one place in the emulator.

**The condition table**, used by all eight: aux 0 never, 1 E, 2 L, 3 LE, 4 always, 5 N, 6 GE, 7 G, bit 2 negating. The mnemonic is the stem plus the condition letters, with I before the condition: CAIL, SKIPIE, TRNE.

**30 CAM R, op.** Compares R with op as signed numbers and skips if R stands in the relation to op: CAML skips if R < op, CAMGE if R ≥ op. R and op are unchanged. CAM with aux 0 never skips. reg 7 traps. The immediate forms are CAI and its conditions, as on the PDP-10. Flags: none.

**31 CAMU R, op.** The same with unsigned ordering: CAMLU, CAMLEU, CAMGEU, CAMGU, and CAILU and kin. The E, N, always and never forms duplicate CAM's and the assembler accepts either spelling.

**32 SKIP R, op.** Tests op against zero and skips if the condition holds. If reg is not 7, R ← op whether or not the skip is taken, the PDP-10's semantics: SKIPE R0, x is a load with a test and SKIPA R0, x is load-and-skip. With reg 7 it tests memory alone. Flags: none.

**33 TDN R, op.** ANDs R with op, skips on the condition tested on that result, E for all masked bits zero and N for any set, and stores nothing; R and op are unchanged. reg 7 traps. TRNE and its kin are the immediate forms, and TDNEI is also legal. Flags: none.

**34 AOS R, addr; 35 SOS R, addr.** memory\[addr\] ← memory\[addr\] ± 1, then skip if the new value meets the condition; if reg is not 7, R ← the new value. Mode 0 steps a register in place, so AOSE R7, R1 is a register increment with a skip. An immediate operand traps by the store rule. On the I/O page this is a read-modify-write of the device word. Flags: none.

**36 AOJ R, addr; 37 SOJ R, addr.** R ← R ± 1, then jump to addr if the new R meets the condition. The target follows the jump-target rule of the control class: mode 0 and immediate trap. SOJG R0, loop is the counted loop and AOJA the PDP-10's step-and-go. reg 7 traps. Flags: none.

## Pairs and blocks: opcodes 40–44

Settled 2026-10-26. The low bit is the direction where it applies: DMOVE even, DMOVEM odd. Every instruction here that names a pair traps on reg 6. A store to an immediate traps throughout.

**40 DMOVE R, addr.** R ← memory\[addr\], R+1 ← memory\[addr+1\]. **41 DMOVEM R, addr.** The mirror. The KL10's names. Mode 0 copies pair to pair and traps on an R6 source. Auto-increment and decrement step by two words, so `DMOVE R0, (R1)+` walks an array of longs. Immediate traps, since a two-word immediate would make a three-word instruction. Segment checks apply to both words. DMOVE's aux 1 is DMOVN, the KL10's: the pair ← the negated two-word operand, wrapping with no flag, which is C's unary minus on a long; aux 2–7 and all of DMOVEM's aux are reserved. Flags: none.

**42 BLT R, addr.** Copies words from the address in R to the address in R+1, ascending, while the destination is at or below addr, both pointers advancing; if R+1 is already past addr nothing is copied. On completion both pointers stand one past the last word moved. Interruptible: the pair is the live state, an interrupt between words backs the PC up to the BLT and it resumes where it was, and a bounds trap mid-way leaves the pair at the faulting word. The operand is an address under the jump-target rule: `BLT R0, (R2)` ends at the address in R2; mode 0 and immediate trap. Flags: none. Ascending order is defined, not merely typical, so the PDP-10's fill trick works: with R+1 = R + 1, BLT propagates the first word through the range, which is how ITS zeroed memory. An overlap with the destination above the source is therefore a fill, not a move; a downward overlapping move is a loop. aux 1 is BLTB, the same operation on byte indices, for C's memcpy and memmove, which are byte copies far more often than word copies. aux 2–7 reserved.

**43 DADD R, addr; 44 DSUB R, addr.** The pair (R, R+1) ← the pair plus or minus the two-word operand at addr and addr+1, high word first. The KL10's names. C and V are written from the high word's add or subtract, as ADD and SUB write them, so these are flag writers; C after DSUB is the borrow. aux is the result-skip condition tested on the 36-bit result's sign and zeroness. Auto-step by two words; immediate traps. One instruction where a long add was ADD then ADC across the pairs.

**45 DMUL R, addr.** The pair (R, R+1) ← the pair × the two-word operand at addr and addr+1, the low 36 bits, wrapping with no flag. One form only: the low bits of a product are the same signed or unsigned. The KL10's name with its meaning shifted from a 72-bit product to a 36-bit one, accepted knowingly, since a 72-bit result would want four registers and nothing here needs it; bignum code multiplies 18-bit limbs with MUL. reg 6 traps; auto-step by two; immediate traps. aux reserved.

**46 DDIV R, addr.** The pair (R, R+1) ← the pair ÷ the two-word operand, and aux chooses what comes back, which keeps the result in one pair: 0 DDIV, the quotient; 1 DMOD, the remainder, with the dividend's sign; 2 DDIVU and 3 DMODU, the unsigned forms; 4–7 reserved. ND on a zero divisor or a quotient that does not fit, pair unchanged. The KL10's name with the same shift as DMUL. C computes / and % as separate operations, and a program that wants both pays one extra divide. reg 6 traps; auto-step by two; immediate traps. In the fabric this is a sequential divider of about 36 cycles, as DIV already is.

## Memory twins of 2x: opcodes 50–52

Settled 2026-10-26. A 5x opcode is a 2x instruction with its destination moved to memory, in 2x's order and packed from 50 so that no live slot sits among trapping ones. Only three 2x instructions have twins: ADC and SBC chains run in registers, and MUL, DIV and the shifts have no memory form. 53–57 are unassigned. A store to an immediate traps throughout.

**50 ADDM R, addr.** memory\[addr\] ← memory\[addr\] + R; R unchanged, the PDP-10's definition. Writes C and V exactly as ADD does. aux is the result-skip condition on the new memory value, as on AOS. Mode 0 adds one register into another in place. reg 7 traps.

**51 SUBM R, addr.** memory\[addr\] ← memory\[addr\] − R; R unchanged. This is the sane meaning, not the PDP-10's, whose SUBM computed memory ← R − memory; the spelling is kept and the shift is accepted knowingly, as with JRST, ADC and SBC. Writes C as the borrow and V as SUB does. aux is the result-skip condition on the new memory value. Mode 0 subtracts one register from another in place. reg 7 traps.

**52 Boolean to memory, R, addr.** memory\[addr\] ← f(memory\[addr\], R), aux picking f. The memory group uses the PDP-10's CA forms, complement-the-register, where the register group used CM: in both the complement is on the operand side, the side that is not the destination, and every name is a real PDP-10 instruction with this meaning. Mode 0 is register to register with the destination second. Flags: none. No skips.

| aux | Name | memory ← | Use |
| --- | --- | --- | --- |
| 0 | ANDM | memory ∧ R |  |
| 1 | IORM | memory ∨ R | set bits: the PDP-11's BIS; a CSR re-arm in one instruction |
| 2 | XORM | memory ⊕ R |  |
| 3 | EQVM | ¬(memory ⊕ R) |  |
| 4 | ANDCAM | memory ∧ ¬R | clear bits: BIC |
| 5 | ORCAM | memory ∨ ¬R |  |
| 6 | SETCAM | ¬R |  |
| 7 | reserved |  | traps to 60 |

## System: opcodes 70–72

Settled 2026-10-26.

**70 XCT addr.** Executes the instruction at addr, with its extension word if any at addr+1, as if it stood there, then continues after the XCT. aux says which of the executed instruction's memory references go through the user context, mapped and bounds-checked by the user's segments: bit 0 its operand reads, bit 1 its operand writes, bit 2 reserved. aux 0 is plain XCT; any nonzero aux is PXCT, the KL10's previous-context execute, and is exec-only, trapping to 62 in user mode. The operand is an address under the jump-target rule: mode 0 and immediate trap.

Rules. A skip by the executed instruction skips the word after the XCT. A jump jumps. PC-relative operands in the executed instruction are relative to its own next word, addr plus its length, as if it were executed in place. XCT of XCT nests, and an executed XCT's context bits OR with the outer ones; a chain deeper than four traps to 60, so XCT of itself cannot lock out interrupts. The XCT and its chain are one instruction with respect to interrupts, except that BLT under XCT remains interruptible as BLT is. A trap raised by the executed instruction saves the PC after the XCT and records the executed instruction's address in the APR fault register, so a handler that decodes the trapping word looks there rather than at PC minus one. XCT of TRAP, HALT and the stack instructions is legal and means what it would in place.

What PXCT is for. It is the kernel's path to user memory: `PXCT [MOVE R0, (R1)]` with a user pointer in R1 fetches a system-call argument with the hardware doing the relocation and the limit check, and `PXCT` over a BLT with bit 0 set reads the source in the user's context and writes the destination in the kernel's, which is copyin of a whole buffer in one instruction, bounds-checked and interruptible; bit 1 is copyout. A user buffer that straddles its segment limit traps instead of reading the next process. MOVEA executed under PXCT yields the physical address of the user operand, checked as a write of it would be if bit 1 is set, so a protected high segment refuses, and as a read otherwise: this is the KL10's MAP, and it is how the kernel hands a user buffer's physical address to a DMA register. The hand method in the protection section, base and limit from APR with CAMLU, remains the fallback and the documentation of what the hardware does.

**71 WAIT.** Exec-only, trapping to 62 in user mode; the fields are ignored and assembled zero. The processor stops fetching until an interrupt above PRI arrives, takes it, and on RTI continues after the WAIT. The PDP-11's WAIT and the 6809's CWAI: every kernel and Forth idle loop, the FPGA's low-power state, and the emulator's way of not spinning a core to do nothing. Under the emulator, WAIT blocks the cycle loop until a device raises a request. Flags: none.

**72 SPL n.** Exec-only. PRI ← n, taken from aux, with the rest of the word zero. The PDP-11's Set Priority Level, the instruction behind Unix's spl0, splhigh and splx: `SPL 7` masks every level, `SPL 0` unmasks them all. Without it a change of priority is PUSH ISP with ST, modify, POP, three instructions and a memory round trip for a kernel's commonest critical section. Flags: none.

## Test and modify: opcodes 60–62

Settled 2026-10-26. The family of TDN with a side effect; it would sit in 3x if 3x had room. With TDZ, TDO and TDC it is the complete PDP-10 test family, one datapath with three function codes, each with its TR immediate form and the eight conditions.

**60 TDZ R, op.** The bits of R selected by op are tested, then cleared: skip on the condition applied to the selected bits as they were before clearing, E if all were zero, N if any was set; then R ← R ∧ ¬op. The PDP-10's TRZE and TRZN idiom: clear a flag and skip if it was already clear, which is a software semaphore on one processor and the shape of every flag poll. Otherwise two instructions with the same mask twice, TRNE then ANDCMI. The immediate form is TRZ with its conditions, as on the PDP-10. reg 7 traps. Flags: none.

**61 TDO R, op.** The bits of R selected by op are tested, then set: skip on the condition applied to the selected bits as they were, then R ← R ∨ op. TDZ's other half: `TRON R, BUSY` claims a resource and skips if it was already claimed, `TRZ R, BUSY` releases it, which is how PDP-10 drivers took ownership flags. Otherwise TRNE then IORI. The immediate form is TRO with its conditions. reg 7 traps. Flags: none.

**62 TDC R, op.** Tested, then complemented: skip on the selected bits as they were, then R ← R ⊕ op. A flip-flop that reports its old state in one instruction, and the alternating-buffer idiom. The third function of the same unit. The immediate form is TRC with its conditions. reg 7 traps. Flags: none.
