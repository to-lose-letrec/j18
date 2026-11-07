; rom/ddtops.s -- DDT's instruction tables, generated from isa/table.lisp
; by isa/ddt-tables.lisp. Do not edit: change the instruction table and
; regenerate with bin/j18ops, and the test suite checks that this file
; is current.
;
; OPDESC, one word per opcode, each field an index:
;   17-15  format    0 operand, 1 mask, 2 12-bit number (HALT, TRAP),
;                    3 12-bit target (JRST), 4 none
;   14-12  aux kind  0 variant, 1 condition, 2 condition then U,
;                    3 context (XCT/PXCT), 4 level (SPL), 5 plain,
;                    7 not an instruction
;   11-10  reg rule  0 print it, 1 omit it when 7, 2 never, 3 as a number
;    9-8   imm rule  0 no I form, 1 name then I, 2 the stem in the next slot
;    7-0   slot      the first name, at OPNAME + 2*slot
;
; A variant's name is slot + aux; a reserved variant is a slot of zeros.
; Slots 0-7 are the condition letters, by aux, at OPCOND. Opcode 0 is
; not an instruction here: a word below 10000 prints as a number. Only
; the operand format has an aux field: in the others the low bits are a
; mask or a number, so aux counts as 0 there, except as SPL's level, and
; nothing outside the operand format is an immediate.
; Each OPDESC word is a recipe for spelling its opcode's instructions,
; not an instruction: the instruction word supplies aux, mode, index and
; register, and the descriptor says how to spell them. ADD's, 010472,
; splits as format 0 (operand), aux kind 1 (condition), reg rule 0
; (print), imm rule 1 (name then I) and slot 072 (ADD). So the words
; 201270 000005, ADD with aux 0 and the immediate specifier, spell ADD,
; then I, then the letters in condition slot 0 (none), the register,
; and the immediate bare, since the name carries its I: ADDI R1, 5.
; OPNORG lists opcode*8+aux where the register is not written (JUMPA,
; SETZM, SETOM); OPNOIM where the immediate form is refused (EXCHI,
; MOVEAI). Each ends in a zero word.

OPDESC:
	070000	; 00 -
	254010	; 01 HALT
	254011	; 02 TRAP
	354012	; 03 JRST
	056013	; 04 JFCL
	050014	; 05 JSP
	050015	; 06 PUSHJ
	010016	; 07 JUMP
	000417	; 10 MOVE
	002027	; 11 MOVEM
	000437	; 12 LDB
	000047	; 13 STB
	000457	; 14 EXT
	050467	; 15 DEP
	150070	; 16 POP
	150071	; 17 PUSH
	010472	; 20 ADD
	010473	; 21 SUB
	010474	; 22 ADC
	010475	; 23 SBC
	000476	; 24 MUL
	000506	; 25 DIV
	000516	; 26 AND
	000526	; 27 LSH
	011136	; 30 CAM
	021136	; 31 CAM
	012540	; 32 SKIP
	011141	; 33 TDN
	012143	; 34 AOS
	012144	; 35 SOS
	010145	; 36 AOJ
	010146	; 37 SOJ
	000147	; 40 DMOVE
	050157	; 41 DMOVEM
	000160	; 42 BLT
	010170	; 43 DADD
	010171	; 44 DSUB
	050172	; 45 DMUL
	000173	; 46 DDIV
	070000	; 47 -
	010203	; 50 ADDM
	010204	; 51 SUBM
	000205	; 52 ANDM
	070000	; 53 -
	070000	; 54 -
	070000	; 55 -
	070000	; 56 -
	070000	; 57 -
	011215	; 60 TDZ
	011217	; 61 TDO
	011221	; 62 TDC
	070000	; 63 -
	070000	; 64 -
	070000	; 65 -
	070000	; 66 -
	070000	; 67 -
	034223	; 70 XCT
	454225	; 71 WAIT
	444226	; 72 SPL
	070000	; 73 -
	070000	; 74 -
	070000	; 75 -
	070000	; 76 -
	070000	; 77 -

OPCOND=OPNAME
OPNAME:
	.NAME ""	; 000
	.NAME "E"	; 001
	.NAME "L"	; 002
	.NAME "LE"	; 003
	.NAME "A"	; 004
	.NAME "N"	; 005
	.NAME "GE"	; 006
	.NAME "G"	; 007
	.NAME "HALT"	; 010
	.NAME "TRAP"	; 011
	.NAME "JRST"	; 012
	.NAME "JFCL"	; 013
	.NAME "JSP"	; 014
	.NAME "PUSHJ"	; 015
	.NAME "JUMP"	; 016
	.NAME "MOVE"	; 017
	.NAME "MOVN"	; 020
	.NAME "MOVM"	; 021
	.NAME "SWAB"	; 022
	.NAME "EXCH"	; 023
	.NAME "MOVEA"	; 024
	.NAME ""	; 025
	.NAME ""	; 026
	.NAME "MOVEM"	; 027
	.NAME "SETZM"	; 030
	.NAME "SETOM"	; 031
	.NAME "MOVNS"	; 032
	.NAME ""	; 033
	.NAME ""	; 034
	.NAME ""	; 035
	.NAME ""	; 036
	.NAME "LDB"	; 037
	.NAME "LDB8"	; 040
	.NAME "LDBS"	; 041
	.NAME "LDB8S"	; 042
	.NAME "LDBN"	; 043
	.NAME "LDB8N"	; 044
	.NAME "LDBSN"	; 045
	.NAME "LDB8SN"	; 046
	.NAME "STB"	; 047
	.NAME "STB8"	; 050
	.NAME ""	; 051
	.NAME ""	; 052
	.NAME ""	; 053
	.NAME ""	; 054
	.NAME ""	; 055
	.NAME ""	; 056
	.NAME "EXT"	; 057
	.NAME "EXTS"	; 060
	.NAME "EXTN"	; 061
	.NAME "EXTSN"	; 062
	.NAME ""	; 063
	.NAME ""	; 064
	.NAME ""	; 065
	.NAME ""	; 066
	.NAME "DEP"	; 067
	.NAME "POP"	; 070
	.NAME "PUSH"	; 071
	.NAME "ADD"	; 072
	.NAME "SUB"	; 073
	.NAME "ADC"	; 074
	.NAME "SBC"	; 075
	.NAME "MUL"	; 076
	.NAME "IMUL"	; 077
	.NAME "MULU"	; 100
	.NAME ""	; 101
	.NAME ""	; 102
	.NAME ""	; 103
	.NAME ""	; 104
	.NAME ""	; 105
	.NAME "DIV"	; 106
	.NAME "IDIV"	; 107
	.NAME "DIVU"	; 110
	.NAME "IDIVU"	; 111
	.NAME ""	; 112
	.NAME ""	; 113
	.NAME ""	; 114
	.NAME ""	; 115
	.NAME "AND"	; 116
	.NAME "IOR"	; 117
	.NAME "XOR"	; 120
	.NAME "EQV"	; 121
	.NAME "ANDCM"	; 122
	.NAME "ORCM"	; 123
	.NAME "SETCM"	; 124
	.NAME ""	; 125
	.NAME "LSH"	; 126
	.NAME "ASH"	; 127
	.NAME "ROT"	; 130
	.NAME "LSHC"	; 131
	.NAME "ASHC"	; 132
	.NAME "ROTC"	; 133
	.NAME ""	; 134
	.NAME ""	; 135
	.NAME "CAM"	; 136
	.NAME "CAI"	; 137
	.NAME "SKIP"	; 140
	.NAME "TDN"	; 141
	.NAME "TRN"	; 142
	.NAME "AOS"	; 143
	.NAME "SOS"	; 144
	.NAME "AOJ"	; 145
	.NAME "SOJ"	; 146
	.NAME "DMOVE"	; 147
	.NAME "DMOVN"	; 150
	.NAME ""	; 151
	.NAME ""	; 152
	.NAME ""	; 153
	.NAME ""	; 154
	.NAME ""	; 155
	.NAME ""	; 156
	.NAME "DMOVEM"	; 157
	.NAME "BLT"	; 160
	.NAME "BLTB"	; 161
	.NAME ""	; 162
	.NAME ""	; 163
	.NAME ""	; 164
	.NAME ""	; 165
	.NAME ""	; 166
	.NAME ""	; 167
	.NAME "DADD"	; 170
	.NAME "DSUB"	; 171
	.NAME "DMUL"	; 172
	.NAME "DDIV"	; 173
	.NAME "DMOD"	; 174
	.NAME "DDIVU"	; 175
	.NAME "DMODU"	; 176
	.NAME ""	; 177
	.NAME ""	; 200
	.NAME ""	; 201
	.NAME ""	; 202
	.NAME "ADDM"	; 203
	.NAME "SUBM"	; 204
	.NAME "ANDM"	; 205
	.NAME "IORM"	; 206
	.NAME "XORM"	; 207
	.NAME "EQVM"	; 210
	.NAME "ANDCAM"	; 211
	.NAME "ORCAM"	; 212
	.NAME "SETCAM"	; 213
	.NAME ""	; 214
	.NAME "TDZ"	; 215
	.NAME "TRZ"	; 216
	.NAME "TDO"	; 217
	.NAME "TRO"	; 220
	.NAME "TDC"	; 221
	.NAME "TRC"	; 222
	.NAME "XCT"	; 223
	.NAME "PXCT"	; 224
	.NAME "WAIT"	; 225
	.NAME "SPL"	; 226

OPNORG:
	74
	111
	112
	0

OPNOIM:
	104
	105
	0
