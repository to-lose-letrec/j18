The 8K-word ROM in two banks: low core and a machine Forth at 0-7777, DDT
and its symbol table at 20000-27777. ddtops.s, DDT's instruction tables,
is generated from the opcode table in isa/ by bin/j18ops and is not edited
by hand. The inline assembler is loadable, not in ROM.
