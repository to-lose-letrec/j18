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
REGTB:	.WORD DPREG,DOMIT7,DNPRT,DOCTP
OPRTB:	.WORD DOPR,DMASK,D12NUM,D12TGT,DNOPR

REGNM:	.SIXBIT "R0"
	.SIXBIT "R1"
	.SIXBIT "R2"
	.SIXBIT "R3"
	.SIXBIT "R4"
	.SIXBIT "R5"
	.SIXBIT "R6"
	.SIXBIT "ISP"

MASKNM:	.SIXBIT "R0"
	.SIXBIT "R1"
	.SIXBIT "R2"
	.SIXBIT "R3"
	.SIXBIT "R4"
	.SIXBIT "R5"
	.SIXBIT "R6"
	.SIXBIT "PC"
	.SIXBIT "ST"

DESC=R2
IWORD=R3
IADDR=R4
TYPOUT:	MOVEM P,TYPSP(RBP)	; For stack reset later
	SETZM PARTF(RBP)	; Clear the "part" flag
	MOVE IADDR,R0
	MOVE IWORD,(IADDR)
	MOVE R0,IWORD
	LSH R0,#-14
	MOVE DESC,OPDESC(R0)

	PUSHJ P,CHKOPR
	PUSHJ P,MNEMON
	PUSHJ P,REGPH
	PUSHJ P,OPRAND

	POPJ P


CHKOPR:	MOVE R1,DESC
	LSH R1,#-17
	JUMPN R1,CHKOUT		; Only format 0 has a specifier,
				; all others skip checks below
	MOVE R1,IWORD
	LSH R1,#-3
	AND R1,#7
	CAIE R1,#7		; Index 7 is required for next checks
	 JRST CHKOUT

	MOVE R1,IWORD
	LSH R1,#-6
	AND R1,#7
	TDNN R1,#2		; Skip if mode has bit 1 set
	 JRST NINS		; Reserved

	CAIE R1,#2		; Only mode 2 is immediate
	 JRST CHKOUT

	TDNE DESC,#400		; Skip if immediate is accepted
	 JRST NINS

CHKOUT:	POPJ P


; KINDTB determines where we jump on AUX kind.
MNEMON:	MOVE R1,DESC
	LSH R1,#-14
	AND R1,#7
	JUMPA @KINDTB(R1)

; REGTB determines where we jump based on reg rule bits.
REGSTR:	MOVE R1,DESC
	LSH R1,#-12
	AND R1,#3
	JUMPA @REGTB(R1)

; OPRTB determines where we jump based on format bits.
OPRAND:	MOVE R1,DESC
	LSH R1,#-17
	JUMPA @OPRTB(R1)


; First, we need to determine whether we should be emitting
; a register and, if so, how.
;
; If (Opcode*8)+AUX appears in OPNORG, the answer is "no",
; and other cases have their own rules to follow.
REGPH:	MOVE R0,IWORD
	MOVE R1,R0
	LSH R0,#-11
	AND R0,#770	; Opcode*8
	AND R1,#7
	ADD R0,R1	; (Opcode*8)+AUX

	MOVEA R1,OPNORG
RNLOOP:	SKIPN (R1)
	 JRST REGSTR	; Got all the way to the end without matching
	CAME R0,(R1)+	; On any match...
	 JRST RNLOOP
	POPJ P		; ... do not emit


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

GETAUX:	MOVE R1,IWORD
	AND R1,#7
	POPJ P

DCTX:	PUSHJ P,GETSLT
	PUSHJ P,GETAUX
	JUMPE R1,PRNAME
	AOS R0
	PUSHJ P,PRNAME
CTXTL:	MOVE R0,#" "
	PUSHJ P,DDTEMT
	PUSHJ P,GETAUX
	MOVE R0,R1
	ADD R0,#"0"
	SETOM PARTF(RBP)
	JRST DDTEMT

DLVL:	PUSHJ P,GETSLT
	PUSHJ P,PRNAME
	JRST CTXTL

DPLN:	PUSHJ P,GETSLT
	MOVE R1,DESC
	LSH R1,#-17
	JUMPN R1,PRNAME
	MOVE R1,IWORD
	AND R1,#7
	JUMPN R1,NINS
	JRST PRNAME

NINS:	MOVE P,TYPSP(RBP)
	MOVE R0,IWORD
; Because of the earlier MOVE P,TYPSP(RBP), this will pop us out
; of TYPOUT altogether.
	JRST OCTZE


GETREG:	MOVE R0,IWORD
	LSH R0,#-11
	AND R0,#7
	POPJ P

DPREG:	MOVE R0,#" "
	PUSHJ P,DDTEMT
	PUSHJ P,GETREG
	MOVE R0,REGNM(R0)
	SETOM PARTF(RBP)
	JRST SIXWRD

DOMIT7:	PUSHJ P,GETREG
	CAIE R0,#7
	 JRST DPREG
DNPRT:	POPJ P

DOCTP:	MOVE R0,#" "
	PUSHJ P,DDTEMT
	PUSHJ P,GETREG
	ADD R0,#"0"
	SETOM PARTF(RBP)
	JRST DDTEMT


PRSEP:	MOVE R0,#" "
SEPNS:	SKIPE PARTF(RBP)
	 MOVE R0,#","
	JRST DDTEMT

DOPR:	PUSHJ P,PRSEP
	POPJ P

MSKWRD=R2
MSKCTR=R3
DMASK:	PUSHJ P,PRSEP
	MOVE MSKWRD,IWORD
	AND MSKWRD,#777
	SETZM MSKCTR
	SETZM PARTF(RBP)

	MOVE R0,#"{"
DMLOOP:	TDNE MSKWRD,#1
	 PUSHJ P,REGPTQ

	LSH MSKWRD,#-1
	AOS MSKCTR

	CAIE MSKCTR,#11
	 JRST DMLOOP

	SKIPN PARTF(RBP)
	 PUSHJ P,DDTEMT
	MOVE R0,#"}"
	JRST DDTEMT

REGPTQ:	PUSHJ P,SEPNS
	MOVE R0,MASKNM(MSKCTR)
	PUSHJ P,SIXWRD
	SETOM PARTF(RBP)
	POPJ P

D12NUM:	PUSHJ P,PRSEP
	MOVE R0,IWORD
	AND R0,#7777
	JRST OCTZE

D12TGT:	PUSHJ P,PRSEP
	MOVE R0,IWORD
	AND R0,#7777
	LSH R0,#6	; Sign extension: Left shift by 6...
	ASH R0,#-6	; Then (arithmetic) right-shift by 6
	ADD R0,IADDR	; Add IADDR...
	AOS R0		; +1
	JRST OCTZE

DNOPR:	POPJ P

; Clobbers R0 and R1
OCTZE:	PUSH P,{R2,R3,R4}
	MOVE R2,R0
	MOVE R3,#6
	SETZM R4	; The "must print" flag

OCTLP:	ROT R2,#3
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

DECLP:	SOJG R3,OCTLP
	POP P,{R2,R3,R4}
	POPJ P

; Also clobbers R0 and R1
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
