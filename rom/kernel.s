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

LINK=0
.DEFINE HEADER  NAME,FLAGS=0
	FLAGS+.LENGTH NAME
	LINK
LINK=.-2
	.NAME NAME
.TERMIN

LNK=R0
.DEFINE CFA  ADDR
       JSP LNK, @#ADDR
 .TERMIN

.DEFINE COLON  NAME,LBL,FLAGS=0
	HEADER NAME,FLAGS
LBL:	CFA DOCOL
.TERMIN

.DEFINE NEXT
	JUMPA @(IP)+
.TERMIN
