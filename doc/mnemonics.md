# J18 mnemonics

Generated from isa/table.lisp by `write-mnemonic-table`; do not edit. A cell reads plain / immediate.

## One spelling

| Op | Spelling | Format | Reg | Aux |
| --- | --- | --- | --- | --- |
| 00 | ILLEGAL | none | ignored | reserved, zero |
| 01 | HALT | imm12 | ignored | reserved, zero |
| 02 | TRAP | imm12 | ignored | reserved, zero |
| 03 | JRST | imm12 | ignored | reserved, zero |
| 04 | JFCL | operand | mask | reserved, zero; reg is the flag mask |
| 05 | JSP | operand | register | reserved, zero |
| 06 | PUSHJ | operand | stack | reserved, zero |
| 15 | DEP / DEPI | operand | pair | reserved, zero |
| 16 | POP | mask | stack | reserved, zero |
| 17 | PUSH | mask | stack | reserved, zero |
| 41 | DMOVEM | operand | pair | reserved, zero |
| 45 | DMUL | operand | pair | reserved, zero |
| 70 | XCT, PXCT when aux is nonzero | operand | ignored | context bits: 1 reads, 2 writes |
| 71 | WAIT | none | ignored | reserved, zero |
| 72 | SPL | none | ignored | the level |

## Variant groups, by aux

| Op | Reg | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 10 | register | MOVE / MOVEI | MOVN / MOVNI | MOVM / MOVMI | SWAB / SWABI | EXCH | MOVEA |  |  |
| 11 | optional | MOVEM | SETZM | SETOM | MOVNS |  |  |  |  |
| 12 | register | LDB / LDBI | LDB8 / LDB8I | LDBS / LDBSI | LDB8S / LDB8SI | LDBN / LDBNI | LDB8N / LDB8NI | LDBSN / LDBSNI | LDB8SN / LDB8SNI |
| 13 | register | STB | STB8 |  |  |  |  |  |  |
| 14 | pair | EXT / EXTI | EXTS / EXTSI | EXTN / EXTNI | EXTSN / EXTSNI |  |  |  |  |
| 24 | register | MUL / MULI | IMUL / IMULI | MULU / MULUI |  |  |  |  |  |
| 25 | pair | DIV / DIVI | IDIV / IDIVI | DIVU / DIVUI | IDIVU / IDIVUI |  |  |  |  |
| 26 | register | AND / ANDI | IOR / IORI | XOR / XORI | EQV / EQVI | ANDCM / ANDCMI | ORCM / ORCMI | SETCM / SETCMI |  |
| 27 | register | LSH / LSHI | ASH / ASHI | ROT / ROTI | LSHC / LSHCI | ASHC / ASHCI | ROTC / ROTCI |  |  |
| 40 | pair | DMOVE | DMOVN |  |  |  |  |  |  |
| 42 | pair | BLT | BLTB |  |  |  |  |  |  |
| 46 | pair | DDIV | DMOD | DDIVU | DMODU |  |  |  |  |
| 52 | register | ANDM | IORM | XORM | EQVM | ANDCAM | ORCAM | SETCAM |  |

## Condition families, by condition

| Op | Reg | never | E | L | LE | A | N | GE | G |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 07 | register | JUMP | JUMPE | JUMPL | JUMPLE | JUMPA | JUMPN | JUMPGE | JUMPG |
| 20 | register | ADD / ADDI | ADDE / ADDIE | ADDL / ADDIL | ADDLE / ADDILE | ADDA / ADDIA | ADDN / ADDIN | ADDGE / ADDIGE | ADDG / ADDIG |
| 21 | register | SUB / SUBI | SUBE / SUBIE | SUBL / SUBIL | SUBLE / SUBILE | SUBA / SUBIA | SUBN / SUBIN | SUBGE / SUBIGE | SUBG / SUBIG |
| 22 | register | ADC / ADCI | ADCE / ADCIE | ADCL / ADCIL | ADCLE / ADCILE | ADCA / ADCIA | ADCN / ADCIN | ADCGE / ADCIGE | ADCG / ADCIG |
| 23 | register | SBC / SBCI | SBCE / SBCIE | SBCL / SBCIL | SBCLE / SBCILE | SBCA / SBCIA | SBCN / SBCIN | SBCGE / SBCIGE | SBCG / SBCIG |
| 30 | register | CAM / CAI | CAME / CAIE | CAML / CAIL | CAMLE / CAILE | CAMA / CAIA | CAMN / CAIN | CAMGE / CAIGE | CAMG / CAIG |
| 31 | register | CAMU / CAIU | CAMEU / CAIEU | CAMLU / CAILU | CAMLEU / CAILEU | CAMAU / CAIAU | CAMNU / CAINU | CAMGEU / CAIGEU | CAMGU / CAIGU |
| 32 | optional | SKIP / SKIPI | SKIPE / SKIPIE | SKIPL / SKIPIL | SKIPLE / SKIPILE | SKIPA / SKIPIA | SKIPN / SKIPIN | SKIPGE / SKIPIGE | SKIPG / SKIPIG |
| 33 | register | TDN / TRN | TDNE / TRNE | TDNL / TRNL | TDNLE / TRNLE | TDNA / TRNA | TDNN / TRNN | TDNGE / TRNGE | TDNG / TRNG |
| 34 | optional | AOS | AOSE | AOSL | AOSLE | AOSA | AOSN | AOSGE | AOSG |
| 35 | optional | SOS | SOSE | SOSL | SOSLE | SOSA | SOSN | SOSGE | SOSG |
| 36 | register | AOJ | AOJE | AOJL | AOJLE | AOJA | AOJN | AOJGE | AOJG |
| 37 | register | SOJ | SOJE | SOJL | SOJLE | SOJA | SOJN | SOJGE | SOJG |
| 43 | pair | DADD | DADDE | DADDL | DADDLE | DADDA | DADDN | DADDGE | DADDG |
| 44 | pair | DSUB | DSUBE | DSUBL | DSUBLE | DSUBA | DSUBN | DSUBGE | DSUBG |
| 50 | register | ADDM | ADDME | ADDML | ADDMLE | ADDMA | ADDMN | ADDMGE | ADDMG |
| 51 | register | SUBM | SUBME | SUBML | SUBMLE | SUBMA | SUBMN | SUBMGE | SUBMG |
| 60 | register | TDZ / TRZ | TDZE / TRZE | TDZL / TRZL | TDZLE / TRZLE | TDZA / TRZA | TDZN / TRZN | TDZGE / TRZGE | TDZG / TRZG |
| 61 | register | TDO / TRO | TDOE / TROE | TDOL / TROL | TDOLE / TROLE | TDOA / TROA | TDON / TRON | TDOGE / TROGE | TDOG / TROG |
| 62 | register | TDC / TRC | TDCE / TRCE | TDCL / TRCL | TDCLE / TRCLE | TDCA / TRCA | TDCN / TRCN | TDCGE / TRCGE | TDCG / TRCG |

360 spellings in all.
