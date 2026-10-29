; kernel.s - The machine Forth which also acts as a boot program
; and early execution environment for the j18.

; These are general-purpose scratch registers.
;
; The one contract they must honor is that they are "dead" between
; words, that is, Forth words do not pass values by using these.
SCR1=R0
SCR2=R1
SCR3=R2

TOS=R3	; Cached TOS
IP=R4	; The instruction pointer
DSP=R5	; Data stack pointer
RSP=R6	; Return stack pointer

; Forth's stack depths
DSTKL=100
RSTKL=100

; The interrupt stack depth, not uniquely for Forth
ISTKL=100

LINK=0
.DEFINE HEADER  NAME,FLAGS=0
	FLAGS+[.LENGTH NAME]
	LINK
LINK=.-2
	.NAME NAME
.TERMIN

BODY=R0
.DEFINE CFA  ADDR
       JSP BODY, @#ADDR
 .TERMIN

.DEFINE DEFW  NAME,LBL,CA,FLAGS=0
	HEADER NAME,FLAGS
LBL:	CFA CA
.TERMIN

; CODE words are simple - set up the header, and
; the next address is straight into machine code.
.DEFINE CODE  NAME,LBL
	HEADER NAME
LBL:
.TERMIN

.DEFINE COLON  NAME,LBL,FLAGS=0
	DEFW NAME,LBL,DOCOL
.TERMIN

.DEFINE IMMCOL  NAME,LBL
	DEFW NAME,LBL,DOCOL,400000
.TERMIN

.DEFINE ALIAS  NAME,LBL,TARGET
	DEFW NAME,LBL,TARGET
.TERMIN

.DEFINE CONST  NAME,LBL
	DEFW NAME,LBL,DOCON
.TERMIN

.DEFINE VAR  NAME,LBL,INITV
	DEFW NAME,LBL,DOVAR
	; Don't misread! This is the cell the table entry fills,
	; not a restatement of INITE-INITS
	RAMVARS+[INITV-INITS]
.TERMIN

.DEFINE NEXT
	JUMPA @(IP)+
.TERMIN

; Setup for interrupts, resets, and the UART are handled
; in lowcore.s, keeping Forth content here.
.INCLUDE "lowcore.s"
	
ICON:	UKEY
	UKEYQ
	UEMIT
	UBLOCK
	URESUM
ICONE:	
	
; The ROM's console routines: polled, SCR1 in and out, SCR1-SCR3 theirs
UKEY:	SKIPL URCSR	; Got a char?
	 JRST UKEY	; Not yet.
	MOVE SCR1,URBUF
	MOVEM SCR1,URTAKE	; Consume char
	POPJ RSP

UKEYQ:	SETZ SCR1
	SKIPGE URCSR	; Char waiting?
	 SETO SCR1
	POPJ RSP

UEMIT:	SKIPL UXCSR	; Transmitter free?
	 JRST UEMIT
	MOVEM SCR1,UXBUF
	POPJ RSP

UBLOCK:	HALT 3		; No disk setup yet
URESUM:	HALT 4		; No DDT yet, either

COLD:	MOVE SCR1,#ICON		; The console table
	MOVE SCR2,#CONTAB
	BLT SCR1,CONTAB+[ICONE-ICON]-1
	MOVE SCR1,#IVEC
	MOVE SCR2,#VEC
	BLT SCR1,VEC+[IVECE-IVEC]-1
	MOVE SCR1,[APR+6]	; The top of memory
	MOVEM SCR1,MEMTOP
	MOVEM SCR1,[PI+1]	; ISP: Interrupt stack starts at the top
	SUB SCR1,#ISTKL
	MOVEM SCR1,[PI+2]	; ISPLIM, a margin below it
	MOVE DSP,SCR1		; DSP starts where the margin ends
	MOVEA RSP,-DSTKL(DSP)	; Return stack starts below the data stack
	SPL 0
	JUMPA QUIT
	

RAMP=20100	; First free word after console table
RTIB=RAMP
RAMP=RAMP+120	; TIB is 80 cells

RAMVARS=RAMP

; Initial value block for variables that will need to be in RAM later
INITS:
ITIB:	RTIB
INTIB:	0
ITOIN:	0
IBASE:	10	; Note: Octal value. This is base 8, the default.
INITE:

RAMP=RAMVARS+[INITE-INITS]


DOCOL:	PUSH RSP,IP
	MOVE IP,BODY
	NEXT

DOCON:	PUSH DSP,TOS
	MOVE TOS,(BODY)		; The value cell is the body
	NEXT

DOVAR:	PUSH DSP,TOS
	MOVE TOS,(BODY)		; Its address
	NEXT

; Any case of 'JSP DTHRD,DODOES' is going here, and R1
; refers to the DOES> thread.
DTHRD=R1

DODOES:	PUSH RSP,IP
	MOVE IP,DTHRD		; The DOES> thread, right after the parent's JSP
	PUSH DSP,TOS
	MOVE TOS,BODY		; The child's body, right after its JSP
	NEXT

QUIT:	HALT 0

	VAR |TIB|,XTIB,ITIB
	VAR |#TIB|,XNTIB,INTIB
	VAR |>IN|,XTOIN,ITOIN
	VAR |BASE|,XBASE,IBASE
