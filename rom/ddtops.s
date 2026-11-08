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
;    9-8   imm rule  0 accepted, 1 refused (a target or a pair)
;    7-0   slot      the first name, at OPNAME + 2*slot
;
; A variant's name is slot + aux; a reserved variant is a slot of zeros.
; Slots 0-7 are the condition letters, by aux, at OPCOND. An immediate
; types out as #, never as an I-form, so only plain names are here; a
; refused immediate prints as a number. Opcode 0 is not an instruction
; here: a word below 10000 prints as a number. Only the operand format
; has an aux field: in the others the low bits are a mask or a number,
; so aux counts as 0 there, except as SPL's level, and nothing outside
; the operand format is an immediate.
; OPNORG lists opcode*8+aux where the register is not written (JUMPA,
; SETZM, SETOM), and ends in a zero word.

OPDESC:
	070000	; 00 -
	254010	; 01 HALT
	254011	; 02 TRAP
	354012	; 03 JRST
	056413	; 04 JFCL
	050414	; 05 JSP
	050415	; 06 PUSHJ
	010416	; 07 JUMP
	000017	; 10 MOVE
	002027	; 11 MOVEM
	000037	; 12 LDB
	000047	; 13 STB
	000057	; 14 EXT
	050067	; 15 DEP
	150070	; 16 POP
	150071	; 17 PUSH
	010072	; 20 ADD
	010073	; 21 SUB
	010074	; 22 ADC
	010075	; 23 SBC
	000076	; 24 MUL
	000106	; 25 DIV
	000116	; 26 AND
	000126	; 27 LSH
	010136	; 30 CAM
	020136	; 31 CAM
	012137	; 32 SKIP
	010140	; 33 TDN
	012141	; 34 AOS
	012142	; 35 SOS
	010543	; 36 AOJ
	010544	; 37 SOJ
	000545	; 40 DMOVE
	050555	; 41 DMOVEM
	000556	; 42 BLT
	010566	; 43 DADD
	010567	; 44 DSUB
	050570	; 45 DMUL
	000571	; 46 DDIV
	070000	; 47 -
	010201	; 50 ADDM
	010202	; 51 SUBM
	000203	; 52 ANDM
	070000	; 53 -
	070000	; 54 -
	070000	; 55 -
	070000	; 56 -
	070000	; 57 -
	010213	; 60 TDZ
	010214	; 61 TDO
	010215	; 62 TDC
	070000	; 63 -
	070000	; 64 -
	070000	; 65 -
	070000	; 66 -
	070000	; 67 -
	034616	; 70 XCT
	454220	; 71 WAIT
	444221	; 72 SPL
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
	.NAME "SKIP"	; 137
	.NAME "TDN"	; 140
	.NAME "AOS"	; 141
	.NAME "SOS"	; 142
	.NAME "AOJ"	; 143
	.NAME "SOJ"	; 144
	.NAME "DMOVE"	; 145
	.NAME "DMOVN"	; 146
	.NAME ""	; 147
	.NAME ""	; 150
	.NAME ""	; 151
	.NAME ""	; 152
	.NAME ""	; 153
	.NAME ""	; 154
	.NAME "DMOVEM"	; 155
	.NAME "BLT"	; 156
	.NAME "BLTB"	; 157
	.NAME ""	; 160
	.NAME ""	; 161
	.NAME ""	; 162
	.NAME ""	; 163
	.NAME ""	; 164
	.NAME ""	; 165
	.NAME "DADD"	; 166
	.NAME "DSUB"	; 167
	.NAME "DMUL"	; 170
	.NAME "DDIV"	; 171
	.NAME "DMOD"	; 172
	.NAME "DDIVU"	; 173
	.NAME "DMODU"	; 174
	.NAME ""	; 175
	.NAME ""	; 176
	.NAME ""	; 177
	.NAME ""	; 200
	.NAME "ADDM"	; 201
	.NAME "SUBM"	; 202
	.NAME "ANDM"	; 203
	.NAME "IORM"	; 204
	.NAME "XORM"	; 205
	.NAME "EQVM"	; 206
	.NAME "ANDCAM"	; 207
	.NAME "ORCAM"	; 210
	.NAME "SETCAM"	; 211
	.NAME ""	; 212
	.NAME "TDZ"	; 213
	.NAME "TDO"	; 214
	.NAME "TDC"	; 215
	.NAME "XCT"	; 216
	.NAME "PXCT"	; 217
	.NAME "WAIT"	; 220
	.NAME "SPL"	; 221

OPNORG:
	74
	111
	112
	0
