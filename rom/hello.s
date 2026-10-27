; hello.s -- the first J18 program: a polled transmit loop at 0.
; Assembled image: rom/hello.img. Run from reset with the UART at 10060.

UXCSR=10060                     ; transmitter status: READY at bit 17
UXBUF=10061                     ; transmitter data

        MOVEI   R1, STR*2       ; byte index of the string
LOOP:   LDB     R0, (R1)+
        JUMPE   R0, @#DONE
POLL:   SKIPL   @#UXCSR         ; transmitter ready?
        JRST    POLL
        MOVEM   R0, @#UXBUF
        JRST    LOOP
DONE:   HALT    0
STR:    .ASCIZ  "Hello, world!\n"
        .END
