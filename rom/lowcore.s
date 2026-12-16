	.ORG 0
	JUMPA COLD

; Keyboard interrupt setup
KYCSR=10020
KYTAKE=10021

; Some setup for the UART
URCSR=10040	; Receiver status: READY at 17
URBUF=10041	; The character, readable any number of times
URTAKE=10042	; Written: Consume
UXCSR=10060	; Transmitter status: READY at 17
UXBUF=10061	; Written: Send

; ROM low-level disk routine setup
DKCSR=10100
DKCMD=10101
DKBLK=10102
DKADDR=10104
DKCNT=10105
DKERR=10106
DKSIZE=10107

; Clock device setup
CKCSR=10120
CKTAKE=10121

; Network device setup: the receiver
NRCSR=10200	; READY at 17 = a finished frame waits, ERROR at 16
NRTAKE=10201	; Written: drop READY
NRBASE=10202	; The ring's first word
NRLEN=10203	; Descriptors in the ring; 0 receives nothing
NRPOS=10204	; The device's place in the ring, read-only
NRERR=10205	; 1 ring, 2 buffer past MEMTOP, read-only
NRMISS=10206	; Frames that found no descriptor, read-only
NRADR=10207	; Station address, 10207-10211
NRBAD=10212	; Bad checks and runts, read-only

; Network device setup: the transmitter
NXCSR=10220	; READY at 17 = nothing left to send, ERROR at 16
NXGO=10221	; Written: look at the ring
NXBASE=10222	; The ring's first word
NXLEN=10223	; Descriptors in the ring
NXPOS=10224	; The device's place in the ring, read-only
NXERR=10225	; 1 ring, 2 buffer past MEMTOP, read-only

; The scratch page, at addresses the OS and DDT know
;
; The console table is the console, whoever owns it: RAM, so DDT or an
; OS repoints an entry by storing a new routine's address into it. Cold
; start fills it from ICONS with the ROM's fixed entries, REMIT, RKEY,
; RKEYQ, and RBLOCK at 110-116, never their routines' private labels, so
; an OS restores the ROM console by storing those addresses back. Any
; routine installed here keeps the ROM entry rule: arguments and result
; in R0 and R1 as listed, those two clobbered and nothing else, entered
; by PUSHJ R6 through the entry, left by POPJ R6. The ROM's UART itself,
; independent of this table, is REMIT at 110.
CONTAB=30000
CKEY=CONTAB+0	; PUSHJ R6,@CKEY	: Character in R0
CKEYQ=CONTAB+1	; PUSHJ R6,@CKEYQ	: R0 = -1 if a character waits, else 0
CEMIT=CONTAB+2	; PUSHJ R6,@CEMIT	: Character from R0
CBLOCK=CONTAB+3	; PUSHJ R6,@CBLOCK	: Block # in R0, buffer addr in R1;
		;			: R0 = 0 if read, else nonzero
CRESUM=CONTAB+4	; PUSHJ R6,@CRESUM	: DDT's proceed
MEMTOP=CONTAB+5
DDTRAM=CONTAB+6
VEC=CONTAB+10
DDTSAV=CONTAB+25

SCKEY=CONTAB+36		; Saved last target of CKEY
SCEMIT=CONTAB+37	; Saved last target of CEMIT
SCRESM=CONTAB+40	; Saved last target of CRESUM

	.ORG 40
	JUMPA @VEC+0
	JUMPA @VEC+1
	JUMPA @VEC+2
	JUMPA @VEC+3
	JUMPA @VEC+4
	JUMPA @VEC+5
	JUMPA @VEC+6
	JUMPA @VEC+7
	JUMPA @VEC+10
	JUMPA @VEC+11
	JUMPA @VEC+12
	JUMPA @VEC+13
	JUMPA @VEC+14

	.ORG 100
PK6WRD:	JUMPA PACK6

	.ORG 102
UP6WRD:	JUMPA UPACK6

	.ORG 104
OCTEMT:	JUMPA OCTPT6

	.ORG 106
SIXEMT:	JUMPA SIXPT3

	.ORG 110
REMIT:	JUMPA UTXC

	.ORG 112
RKEY:	JUMPA URXC

	.ORG 114
RKEYQ:	JUMPA URXQ

	.ORG 116
RBLOCK:	JUMPA ROMBLK

	.ORG 120
RCLK:	JUMPA RTICKS

	.ORG 122
RICOPY:	JUMPA RCPIMG

; Interrupt slots go through here until a driver, DDT,
; or an operating system says otherwise.
IVECS:	TRPENT	; 40: Entered from a TRAP, heedless of number
	DISMIS	; 42: Levels, dismissed until something claims them
	DISMIS	; 44
	DISMIS	; 46
	DISMIS	; 50
	DISMIS	; 52
	DISMIS	; 54
	KEYENT	; 56: The console key for DDT
	XILLEG	; 60
	XPRIV	; 62
	XBND	; 64
	TRCENT	; 66: Trace, for DDT's single step
	XSTK	; 70
IVECE:

DISMIS:	RTI	; No one has claimed this level: back to the interrupted code

XILLEG:	SPL 6
	HALT 60

XPRIV:	SPL 6
	HALT 62

XBND:	SPL 6
	HALT 64

XSTK:	HALT 70

; Regarding why KEYENT is here while other DDT entry stubs are over in ddt.s:
;
; KEYENT has to "know" a lot more about lowcore and kernel so that C-z works
; from Forth or anywhere else we might want it.
;
; By contrast, TRCENT and TRPENT are only DDT's concern.
KEYENT:	MOVEM R0,KYTAKE
	PUSH ISP,{R0..R6}

; There are cases where we don't know what an operating system pointed these
; subroutines at, at the time we enter DDT.
;
; Now, it's rude and unhelpful to just obliterate and re-point things, so let's
; be good citizens.
	MOVE R0,@#CKEY
	MOVEM R0,@#SCKEY
	MOVE R0,@#CEMIT
	MOVEM R0,@#SCEMIT
	MOVE R0,@#CRESUM
	MOVEM R0,@#SCRESM

	MOVEA R0,RKEY
	MOVEM R0,@#CKEY
	MOVEA R0,REMIT
	MOVEM R0,@#CEMIT
	MOVEA R0,KEYRST
	MOVEM R0,@#CRESUM

	MOVE R3,#56
	JUMPA DDTENT

KEYRST:	MOVE R0,@#SCKEY
	MOVEM R0,@#CKEY
	MOVE R0,@#SCEMIT
	MOVEM R0,@#CEMIT
	MOVE R0,@#SCRESM
	MOVEM R0,@#CRESUM
	JUMPA (R0)

; Primitive system calls begin here.

; PK6WRD: Pack SIXBIT characters into an 18-bit machine word.
;
; The ASCII side is bytes, as everywhere on the machine; the SIXBIT
; side is three characters to a word, two words to a name. The two
; are different formats, not one at two widths.
;
; Args:
; 	R0: Character pointer. Byte address (word x 2 + half) of the
; 	    first of up to 3 ASCII characters.
; 	R1: Character count. 0 or negative means no (more) characters.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ, left by POPJ, net zero.
; 
; Clobbers:
; 	R1
; Preserves:
; 	All other registers.
; 
; Reads:
; 	Only the bytes `count` numbers, up to 3.
; Writes:
; 	None.
; 
; Returns:
; 	Three characters at bit positions 12, 6, and 0, in R0. 
; 	All upper case, 40 subtracted, 0 in every position past count. 
; 	0 is a SIXBIT "space".

CP=R0
CLEN=R1
CCHR=R2
CACC=R3
RSP=R6

PACK6:	PUSH RSP,{R2,R3}
CPACK3:	PUSHJ RSP,CPACK
	PUSHJ RSP,CPACK
	PUSHJ RSP,CPACK
	MOVE R0,CACC
	POP RSP,{R2,R3}
	POPJ RSP

CPACK:	SOSGE CLEN
	 JRST CZERO
	LDB CCHR,(CP)+
	CAIL CCHR,#141		; Skip if C < "a"
	 CAILE CCHR,#172	; Skip if C <= "z"
	  SKIPA R0
	XOR CCHR,#40
	SUB CCHR,#40
	LSH CACC,#6
	IOR CACC,CCHR
	POPJ RSP

CZERO:	LSH CACC,#6
	POPJ RSP

; UP6WRD: Unpack SIXBIT characters from an 18-bit machine word.
;
; The SIXBIT side is one word of three characters; the ASCII side is
; bytes, as everywhere on the machine.
;
; Args:
; 	R0: A machine word containing 3 SIXBIT characters.
; 	R1: Byte address (word x 2 + half) of the first of 3 bytes.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ, left by POPJ, net zero.
; 
; Clobbers:
; 	R0
; 	R1
; Preserves:
; 	All other registers.
; 
; Reads:
; 	None.
; Writes:
; 	Only the 3 bytes at R1, 9 bits each.
; 	Writes 3 characters, high to low, as ASCII with 40 added.
; 	0 is written as a "space" character.
; 
; Returns:
; 	None.

CWORD=R0
CADDR=R1
CLTR=R2

UPACK6: PUSH RSP,R2
CUPAK3:	PUSHJ RSP,CUPAK
	PUSHJ RSP,CUPAK
	PUSHJ RSP,CUPAK
	POP RSP,R2
	POPJ RSP

CUPAK:	MOVE CLTR,CWORD
	LSH CLTR,#-14
	ADD CLTR,#40
	LSH CWORD,#6
	STB CLTR,(CADDR)+
	POPJ RSP

; OCTEMT: Print one machine word as six octal digits.
;
; The fixed entry at 104. Always six digits, zero-padded, high digit
; first: no sign, no spaces, and BASE plays no part. Output goes
; through CEMIT, so it reaches the console, whoever owns it.
;
; Args:
; 	R0: The word to print.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ RSP,OCTEMT, left by POPJ, net zero.
;
; Clobbers:
; 	R0, R1, by the ROM entry rule, as CEMIT may.
; Preserves:
; 	All other registers.
;
; Reads:
; 	None.
; Writes:
; 	None, beyond the six characters sent to CEMIT.
;
; Blocks:
; 	As CEMIT does, once per digit.
;
; Returns:
; 	None.

OCTPT6:	PUSH RSP,R2
	MOVE R2,R0
	PUSHJ RSP,OCTPT
	PUSHJ RSP,OCTPT
	PUSHJ RSP,OCTPT
	PUSHJ RSP,OCTPT
	PUSHJ RSP,OCTPT
	PUSHJ RSP,OCTPT
	POP RSP,R2
	POPJ RSP

OCTPT:	ROT R2,#3
	MOVE R0,R2
	AND R0,#7
	ADD R0,#"0"
	PUSHJ RSP,@CEMIT
	POPJ RSP

; SIXEMT: Print one machine word as three SIXBIT characters.
;
; The fixed entry at 106. OCTEMT's partner: the same word, read as
; three characters at bit positions 12, 6 and 0 instead of six digits.
; Each prints as its ASCII form, 40 added, high to low; 0 prints as a
; space, so a short name keeps its padding. All three always print.
; Output goes through CEMIT, so it reaches the console, whoever owns it.
;
; Args:
; 	R0: The word to print.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ RSP,SIXEMT, left by POPJ, net zero.
;
; Clobbers:
; 	R0, R1, by the ROM entry rule, as CEMIT may.
; Preserves:
; 	All other registers.
;
; Reads:
; 	None.
; Writes:
; 	None, beyond the three characters sent to CEMIT.
;
; Blocks:
; 	As CEMIT does, once per character.
;
; Returns:
; 	None.

SIXPT3:	PUSH RSP,R2
	MOVE R2,R0
	PUSHJ RSP,SIXPT
	PUSHJ RSP,SIXPT
	PUSHJ RSP,SIXPT
	POP RSP,R2
	POPJ RSP

SIXPT:	ROT R2,#6
	MOVE R0,R2
	AND R0,#77
	ADD R0,#40
	PUSHJ RSP,@CEMIT
	POPJ RSP

; REMIT: Send one character through the ROM's console UART.
;
; The fixed entry at 110, never repointed: the ROM's UART, whoever owns
; the console. CEMIT is the console, whoever owns it; cold start loads
; REMIT into it, so the two are one entry until DDT or an OS takes
; CEMIT over. An OS calls REMIT before its own console driver is
; up, or after that driver has failed.
;
; Args:
; 	R0: The character, right-justified. The UART sends the low 8 bits.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ RSP,REMIT, left by POPJ, net zero.
;
; Clobbers:
; 	R0, R1, by the ROM entry rule. UTXC changes neither today,
; 	but a caller may not count on that.
; Preserves:
; 	All other registers.
;
; Blocks:
; 	Until the transmitter is ready. Polls UXCSR; no timeout.
; Interrupts:
; 	Leaves the UART's interrupt enables alone and does not coordinate
; 	with an interrupt-driven driver: called while one is transmitting,
; 	the output interleaves with its output. Fit for a panic path, not
; 	a second console.
;
; Returns:
; 	None.

UTXC:	SKIPL UXCSR	; Transmitter free? Bit 17 will be set if so.
	 JRST UTXC
	MOVEM R0,UXBUF
	POPJ RSP

; RKEY: Receive one character through the ROM's console UART.
;
; The fixed entry at 112, never repointed: the ROM's UART, whoever owns
; the console. CKEY is the console, whoever owns it; cold start loads
; RKEY into it, so the two are one entry until DDT or an OS takes
; CKEY over. An OS calls RKEY before its own console driver is
; up, or after that driver has failed.
;
; Args:
; 	None.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ RSP,RKEY, left by POPJ, net zero.
;
; Clobbers:
; 	R0, R1, by the ROM entry rule. URXC changes only R0 today,
; 	but a caller may not count on that.
; Preserves:
; 	All other registers.
;
; Reads:
; 	URCSR until READY, then URBUF.
; Writes:
; 	URTAKE, which consumes the character and clears the receiver's
; 	ERROR bit; an overrun before the call is cleared, not reported.
;
; Blocks:
; 	Until a character arrives. Polls URCSR; no timeout.
; Interrupts:
; 	Leaves the UART's interrupt enables alone and does not coordinate
; 	with an interrupt-driven driver: called while one owns the
; 	receiver, the two race for each character and whichever takes it
; 	first is the only one that sees it. Fit for a panic path, not a
; 	second console.
;
; Returns:
; 	The character in R0, the low 8 bits, bits 8-17 zero.

URXC:	SKIPL URCSR
	 JRST URXC
	MOVE R0,URBUF
	MOVEM R0,URTAKE
	POPJ RSP

; RKEYQ: Ask whether a character waits at the ROM's console UART.
;
; The fixed entry at 114, never repointed: the ROM's UART, whoever owns
; the console. CKEYQ is the console, whoever owns it; cold start loads
; RKEYQ into it, so the two are one entry until DDT or an OS takes
; CKEYQ over. Pairs with RKEY: a -1 here means the next RKEY returns
; without waiting.
;
; Args:
; 	None.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ RSP,RKEYQ, left by POPJ, net zero.
;
; Clobbers:
; 	R0, R1, by the ROM entry rule. URXQ changes only R0 today,
; 	but a caller may not count on that.
; Preserves:
; 	All other registers.
;
; Reads:
; 	URCSR, once.
; Writes:
; 	None. The character stays where it is, for RKEY to take.
;
; Blocks:
; 	Never.
; Interrupts:
; 	Leaves the UART's interrupt enables alone. With an interrupt-driven
; 	driver owning the receiver, a -1 can go stale before the caller
; 	acts on it, if the driver takes the character first.
;
; Returns:
; 	R0 = -1 if a character waits, else 0.

URXQ:	SETZ R0
	SKIPGE URCSR	; Char waiting
	 SETO R0
	POPJ RSP

; RBLOCK: Read one disk block into memory.
;
; The fixed entry at 116, never repointed: the ROM's disk, whoever owns
; it. CBLOCK is the console's block, whoever owns it; cold start loads
; RBLOCK into it, so the two are one entry until an OS takes CBLOCK
; over. Read only; writing a block is not a console entry.
;
; Args:
; 	R0 = the block number.
; 	R1 = the buffer's address. A whole block, 2048 words, lands at
; 	R1 through R1+3777.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ RSP,RBLOCK, left by POPJ, net zero.
;
; Clobbers:
; 	R0, R1, by the ROM entry rule.
; Preserves:
; 	All other registers.
;
; Reads:
; 	DKCSR until READY, then DKERR.
; Writes:
; 	DKBLK, DKADDR, DKCNT (always 4000, a whole block), then 1 to
; 	DKCMD. Never DKCSR. The three keep what was asked after the
; 	transfer, so DDT shows it.
;
; Checks:
; 	Nothing itself. The controller refuses a bad command and says why
; 	in DKERR: no medium (1), block past DKSIZE (2), buffer past
; 	MEMTOP (7). So there is no separate test of PRESENT.
;
; Blocks:
; 	Until READY returns. Polls DKCSR; no timeout. A controller that
; 	never sets READY hangs it, and the console key still gets out.
; Interrupts:
; 	Leaves the disk's enable and level alone, and PRI too. Not
; 	reentrant: no interrupt handler may call it.
;
; Returns:
; 	R0 = 0 if the block was read, else the DKERR code, 1-7. DKERR is
; 	the result as it stands, since a command clears it and success
; 	leaves it 0. After an error the buffer's contents are undefined.

ROMBLK:	SKIPL DKCSR
	 JRST ROMBLK
	MOVEM R0,DKBLK
	MOVEM R1,DKADDR
	MOVE R0,#4000
	MOVEM R0,DKCNT
	MOVE R0,#1
	MOVEM R0,DKCMD
WAITRD:	SKIPL DKCSR
	 JRST WAITRD
	MOVE R0,DKERR
	POPJ RSP

; RCLK: Wait for the clock's next tick.
;
; The fixed entry at 120, never repointed: the ROM's clock, polled. It
; has no entry in the console table, the clock being no part of the
; console. A tick is a sixtieth of a second, so sixty calls are a
; second. READY may have stood since some earlier tick, and then the
; call returns at once: a caller timing an interval calls once to
; discard that tick and counts from the next. Ticks that pass between
; calls are one tick, so this waits and does not tell the time.
;
; Args:
; 	None.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ RSP,RCLK, left by POPJ, net zero.
;
; Clobbers:
; 	R0, R1, by the ROM entry rule. RTICKS changes neither today,
; 	but a caller may not count on that.
; Preserves:
; 	All other registers.
;
; Reads:
; 	CKCSR until READY.
; Writes:
; 	CKTAKE, which takes the tick. What is stored is whatever R0
; 	holds; the clock acts on the write and ignores the value.
;
; Blocks:
; 	Until a tick, a sixtieth of a second at most. Polls CKCSR; no
; 	timeout. A machine with no clock reads CKCSR as zero and hangs
; 	it, and the console key still gets out.
; Interrupts:
; 	Wants the clock's enable clear, as reset and cold start leave
; 	it, and leaves it alone: READY needs no enable. Called while a
; 	handler owns level 6, the two race for each tick, and the handler
; 	wins as long as PRI is below 6, so this may never return.
;
; Returns:
; 	Nothing. R0 is not a result.

RTICKS:	SKIPL CKCSR
	 JRST RTICKS
	MOVEM R0,CKTAKE
	POPJ RSP

; RICOPY: Copy a run of words from the disk to memory.
;
; The fixed entry at 122, never repointed. The run is given as it lies
; in an image, which here means only blocks that follow one another on
; the disk: so many words, starting so far in, counted from the image's
; first block. The run may begin and end anywhere in a block. What an
; image holds and where its parts belong is the caller's to know; this
; knows that a block is 4000 words and nothing more.
;
; Args:
; 	R0 = the address of an argument block:
;
;	     +--------------+
;	 +0  | first block  |  of the image, a disk block number
;	 +1  | offset       |  of the run's first word, from the image's
;	 +2  | count        |  words in the run
;	 +3  | destination  |  address of the run's first word in memory
;	 +4  | buffer       |  address of 4000 words this may use
;	     +--------------+
;
; 	The block is read and never written. The buffer must lie clear
; 	of the destination's count words.
; Stack:
; 	R6 holds the stack pointer. Entered by PUSHJ RSP,RICOPY, left by
; 	POPJ, net zero. Takes five words below the return address.
;
; Clobbers:
; 	R0, R1, by the ROM entry rule.
; Preserves:
; 	All other registers.
;
; Reads:
; 	The disk, through RBLOCK: each block the run touches, once, in
; 	order, whole, into the buffer. The disk block read is the first
; 	block plus the offset's block; that sum is the one place that
; 	says an image's blocks are consecutive.
; Writes:
; 	The buffer, and the destination's count words and no others.
;
; Checks:
; 	Nothing itself. A run that leaves the disk, or a buffer past
; 	MEMTOP, is RBLOCK's error. A destination past MEMTOP is a bounds
; 	trap. A count of zero reads nothing and returns 0.
;
; Blocks:
; 	As RBLOCK, once for each block read.
; Interrupts:
; 	As RBLOCK. The copy out of the buffer is a BLT and can be
; 	interrupted. Not reentrant: no interrupt handler may call it.
;
; Returns:
; 	R0 = 0 if every word was copied, else RBLOCK's code, 1-7. After
; 	an error the words from the blocks before the failing one are in
; 	place, the rest of the destination is as it was, and the buffer's
; 	contents are undefined.

IMGOFF=R2	; Image offset
IMGWCT=R3	; Image word count
IMGDST=R4	; Image destination address
RCPIMG:	PUSH RSP,{R2,R3,R4,R5}
	MOVE R5,R0	; R0 contains the arg block pointer
	MOVE IMGOFF,1(R5)
	MOVE IMGWCT,2(R5)
	MOVE IMGDST,3(R5)
	JUMPE IMGWCT,RCERLY

RCPLP:	MOVE R0,IMGOFF
	LSH R0,#-13	; Offset in words -> blocks in image
	ADD R0,(R5)	; + the image's first block = disk block
	MOVE R1,4(R5)
	PUSHJ RSP,RBLOCK
	JUMPN R0,RCPOUT

	MOVE R0,IMGOFF
	AND R0,#3777
	MOVE R1,#4000
	SUB R1,R0
	CAMLEU R1,IMGWCT	; Either R1's value or IMGWCT,
	 MOVE R1,IMGWCT		; whichever is smaller
	ADD R0,4(R5)

	SUB IMGWCT,R1
	ADD IMGOFF,R1
	ADD R1,IMGDST		; R1 = old dest + take-count
	EXCH R1,IMGDST		; swap: R1 = old dest, IMGDST = new
	BLT R0,-1(IMGDST)
	JUMPN IMGWCT,RCPLP

RCERLY:	SETZ R0
RCPOUT:	POP RSP,{R2,R3,R4,R5}
	POPJ RSP
