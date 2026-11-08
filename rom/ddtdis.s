; Each OPDESC word in ddtops.s is a recipe for spelling its opcode's
; instructions, not an instruction: the instruction word supplies aux,
; mode, index and register, and the descriptor says how to spell them.
; ADD's, 010072, splits as format 0 (operand), aux kind 1 (condition),
; reg rule 0 (print), imm rule 0 (accepted) and slot 072 (ADD). So the
; words 201270 000005, ADD with aux 0 and the immediate specifier, spell
; ADD, then the letters in condition slot 0 (none), the register, and the
; immediate, ADD R1,#5.

	.INCLUDE "ddtops.s"

KINDTB:	.WORD DVAR,DCOND,DCOND,DCTX,DLVL,DPLN,NINS,NINS

DESC=R2
IWORD=R3
IADDR=R4
TYPOUT:	MOVEM P,TYPSP(RBP)	; For stack reset later
	MOVE IADDR,R0
	MOVE IWORD,(IADDR)
	MOVE R0,IWORD
	LSH R0,#-14
	MOVE DESC,OPDESC(R0)

	MOVE R1,DESC
	LSH R1,#-14
	AND R1,#7

; KINDTB determines where we jump on AUX kind.
	JUMPA @KINDTB(R1)


; Recall that a complete SIXBIT name takes two words.
; However, we don't print zeroes, and the mnemonic name
; is zero-padded.
;
; We receive the slot in R0 here.
PRNAME:	LSH R0,#1
	ADD R0,#OPNAME
	PUSH P,R0
	MOVE R0,(R0)
	PUSHJ P,SIXWRD
	POP P,R1
	MOVE R0,1(R1)
	JRST SIXWRD

GETSLT:	MOVE R0,DESC
	AND R0,#377
	POPJ P


DVAR:	PUSHJ P,GETSLT	; DVAR is slot+aux with empty check
	MOVE R1,IWORD
	AND R1,#7
	ADD R0,R1
	MOVE R1,R0	; Copy to R1 to multiply it, R0 unaffected
	LSH R1,#1
	MOVE R1,OPNAME(R1)
	JUMPE R1,NINS
	JRST PRNAME

DCOND:	PUSHJ P,GETSLT
	PUSHJ P,PRNAME
	MOVE R0,IWORD
	AND R0,#7
	LSH R0,#1
	MOVE R0,OPCOND(R0)
	PUSHJ P,SIXWRD
	MOVE R1,DESC
	LSH R1,#-14
	AND R1,#7
	CAIE R1,#2	; 2 indicates "unsigned" qualifier
	 JRST DCONDE
	MOVE R0,#"U"
	PUSHJ P,DDTEMT
DCONDE:	POPJ P

DCTX:	PUSHJ P,GETSLT
	MOVE R1,IWORD
	AND R1,#7
	SKIPE R1
	 AOS R0
	JRST PRNAME

DLVL:	PUSHJ P,GETSLT
	JRST PRNAME

DPLN:	PUSHJ P,GETSLT
	MOVE R1,DESC
	LSH R1,#-17
	JUMPN R1,PRNAME
	MOVE R1,IWORD
	AND R1,#7
	JUMPN R1,NINS
	JRST PRNAME


NINS:	MOVE P,TYPSP(RBP)
	PUSH P,{R2,R3,R4}
	MOVE R2,IWORD
	MOVE R3,#6
	SETZM R4	; The "must print" flag

OCTZE:	ROT R2,#3
	MOVE R0,R2
	AND R0,#7

	CAIN R3,#1	; "Must print" if it's the last number
	 SETOM R4
	SKIPE R0	; Set the flag on any non-zero
	 SETOM R4
	SKIPN R4	; Otherwise, leading zero, skip it
	 JRST DECLP
	ADD R0,#"0"
	PUSHJ P,DDTEMT

DECLP:	SOJG R3,OCTZE
	POP P,{R2,R3,R4}

; Because of the earlier MOVE P,TYPSP(RBP), this will pop us out
; of TYPOUT altogether.
	POPJ P


; Clobbers R0 and R1!
RCNT=R2		; Rotation count
NMWRD=R3	; The name word, arrives in R0
SIXWRD:	PUSH P,{R2,R3}
	MOVE NMWRD,R0
	MOVE RCNT,#3
SIXLTR:	ROT NMWRD,#6
	MOVE R0,NMWRD
	AND R0,#77
	JUMPE R0,LTROUT
	ADD R0,#40
	PUSHJ P,DDTEMT
	SOJG RCNT,SIXLTR
LTROUT:	POP P,{R2,R3}
	POPJ P
