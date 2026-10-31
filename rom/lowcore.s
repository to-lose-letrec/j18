	.ORG 0
	JUMPA COLD

; Some setup for the UART
URCSR=10040	; Receiver status: READY at 17
URBUF=10041	; The character, readable any number of times
URTAKE=10042	; Written: Consume
UXCSR=10060	; Transmitter status: READY at 17
UXBUF=10061	; Written: Send

; The scratch page, at addresses the OS and DDT know
CONTAB=20000
CKEY=CONTAB+0	; PUSHJ RSP,@CKEY	: Character in SCR1
CKEYQ=CONTAB+1	; PUSHJ RSP,@CKEYQ	: SCR1 = -1 if a character waits, else 0
CEMIT=CONTAB+2	; PUSHJ RSP,@CEMIT	: Character from SCR1
CBLOCK=CONTAB+3	; PUSHJ RSP,@CBLOCK	: Block # in SCR1, buffer addr in SCR2
CRESUM=CONTAB+4	; PUSHJ RSP,@CRESUM	: DDT's proceed
MEMTOP=CONTAB+5
VEC=CONTAB+10
	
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
REMIT:	JUMPA UTXC

; Interrupt slots go through here until a driver, DDT,
; or an operating system says otherwise.
IVECS:	XTRAP	; 40: A DDT breakpoint
	DISMIS	; 42: Levels, dismissed until something claims them
	DISMIS	; 44
	DISMIS	; 46
	DISMIS	; 50
	DISMIS	; 52
	DISMIS	; 54
	DISMIS	; 56: The console key for DDT, later
	XILLEG	; 60
	XPRIV	; 62
	XBND	; 64
	XTRC	; 66
	XSTK	; 70
IVECE:

DISMIS:	RTI	; No one has claimed this level: back to the interrupted code
XTRAP:	HALT 40
XILLEG:	HALT 60
XPRIV:	HALT 62
XBND:	HALT 64
XTRC:	HALT 66
XSTK:	HALT 70


; Primitive system calls begin here.

; PK6WRD: Pack SIXBIT characters into an 18-bit machine word.
;
; Args:
; 	R0: Character pointer. Address of the first of 3 characters, one per cell.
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
; 	Only the cells `count` numbers, up to 3.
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
	MOVE CCHR,(CP)+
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
; Args:
; 	R0: A machine word containing 3 SIXBIT characters.
; 	R1: Starting address of 3 cells.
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
; 	Only the 3 cells at R1.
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
	MOVEM CLTR,(CADDR)+
	POPJ RSP

; REMIT: Send one character through the ROM's console UART.
;
; The fixed entry at 104, never repointed: the ROM's UART, whoever owns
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
