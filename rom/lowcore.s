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

; Interrupt slots go through here until a driver, DDT,
; or an operating system says otherwise.
IVEC:	XTRAP	; 40: A DDT breakpoint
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
