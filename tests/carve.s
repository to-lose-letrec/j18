; tests/carve.s -- interrupt handlers that call ordinary R6-stack code.
; ENTER and LEAVE are assigned by tests/handler-tests.lisp: KENTER and
; KLEAVE, the carve (doc/design.md, "Handlers that call ordinary code"),
; or NENTER and NLEAVE, the naive U-bit check the carve replaces, kept as
; the control that shows the sweep can see the race.
;
; An entry is at PRI 7. H4 and H6 lower PRI to their own levels as their
; second instruction, before ENTER, so a higher level can arrive at every
; boundary from there on: the carve must survive that placement, and the
; naive check is safe only with the SPL after its switch of R6.

PI=17740
APR=17760
TOP=200000		; ISP's top: the process's kernel stack
BASLIM=160000		; ISPLIM when nothing is carved
GAP=100			; words reserved above R6 for nested ISP frames
KSP=140000		; the naive scheme's separate kernel R6 stack
UBASE=40000		; the user segment, physical
D4=20			; F's depth for level 4: 16.
S4=210			; 1+...+16 = 136.
D6=12			; F's depth for level 6: 10.
S6=67			; 1+...+10 = 55.
D7=6			; F's depth for level 7: 6.
S7=25			; 1+...+6 = 21.

	.ORG 50
	JUMPA H4		; level 4
	.ORG 54
	JUMPA H6		; level 6
	JUMPA H7		; level 7
	.ORG 70
	HALT 70			; stack trap: ISP crossed ISPLIM

	.ORG 1000
START:	MOVE R0,#TOP
	MOVEM R0,[PI+1]		; ISP
	MOVE R0,#BASLIM
	MOVEM R0,[PI+2]		; ISPLIM
	MOVE R0,#376
	MOVEM R0,[PI]		; enable levels 1-7
	MOVE R0,#UBASE
	MOVEM R0,[APR+2]	; LBASE
	MOVE R0,#100
	MOVEM R0,[APR+3]	; LLIM
	SETZM [APR+5]		; HLIM: no high segment
	MOVE R6,#50		; the user's R6: a virtual address
	MOVE R2,#0
	MOVE R0,#0		; user PC
	MOVE R1,#1000		; user ST: U set, PRI 0
	PUSH ISP,{R0,R1}	; ST deeper, PC on top
	RTI

; F(n) = 1+...+n by recursion, C ABI, frame checked on the way out.
F:	PUSH R6,{R2,R5}
	MOVE R5,R6
	SUB R6,#2
	MOVEM R0,-1(R5)
	MOVE R2,R0
	XOR R2,#525252
	MOVEM R2,-2(R5)
	JUMPE R0,FCHK
	SUB R0,#1
	PUSHJ R6,F
	ADD R0,-1(R5)
FCHK:	MOVE R2,-1(R5)
	XOR R2,#525252
	CAME R2,-2(R5)
	 HALT 1			; a frame was overwritten
	MOVE R6,R5
	POP R6,{R2,R5,PC}

H4:	PUSH ISP,{R0,R1,R2,R3,R4,R5,R6}
	SPL 4
	PUSHJ ISP,ENTER
	MOVE R0,#D4
	PUSHJ R6,F
	CAME R0,#S4
	 HALT 2
	AOS N4
	PUSHJ ISP,LEAVE
	POP ISP,{R0,R1,R2,R3,R4,R5,R6,ST,PC}

H6:	PUSH ISP,{R0,R1,R2,R3,R4,R5,R6}
	SPL 6
	PUSHJ ISP,ENTER
	MOVE R0,#D6
	PUSHJ R6,F
	CAME R0,#S6
	 HALT 3
	AOS N6
	PUSHJ ISP,LEAVE
	POP ISP,{R0,R1,R2,R3,R4,R5,R6,ST,PC}

H7:	PUSH ISP,{R0,R1,R2,R3,R4,R5,R6}
	PUSHJ ISP,ENTER
	MOVE R0,#D7
	PUSHJ R6,F
	CAME R0,#S7
	 HALT 4
	AOS N7
	PUSHJ ISP,LEAVE
	POP ISP,{R0,R1,R2,R3,R4,R5,R6,ST,PC}

; The carve. Called by PUSHJ ISP with the handler's registers saved.
KENTER:	MOVE R0,[PI+1]		; ISP
	MOVE R1,R0
	SUB R1,[PI+2]		; ISP - ISPLIM
	CAMLEU R1,#GAP		; skip if already carved: R6 is a kernel stack
	 JRST KCARVE
	MOVE R1,[PI+2]
	PUSH R6,{R1}		; ISPLIM as it is, for KLEAVE
	POPJ ISP
KCARVE:	MOVE R1,[PI+2]		; the old ISPLIM
	SUB R0,#GAP
	MOVE R6,R0		; R6 below the gap, nothing pushed yet
	MOVEM R0,[PI+2]		; ISPLIM raised to the gap's floor
	PUSH R6,{R1}		; the old ISPLIM, for KLEAVE
	POPJ ISP

KLEAVE:	POP R6,{R1}
	MOVEM R1,[PI+2]		; ISPLIM back
	POPJ ISP

; The naive scheme: trust saved ST's U bit. The frame above the return
; address: R0-R6 at +1..+7, PC at +10, ST at +11.
NENTER:	MOVE R0,[PI+1]
	MOVE R1,11(R0)		; the saved ST
	TDNN R1,#1000		; skip if U was set
	 POPJ ISP		; exec: assume R6 is a kernel stack
	MOVE R6,#KSP
	POPJ ISP
NLEAVE:	POPJ ISP		; the handler's POP restores R6

N4:	0
N6:	0
N7:	0

	.ORG UBASE		; the user program, virtual 0
ULOOP:	AOS R2
	JRST ULOOP
