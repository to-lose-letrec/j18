; hello340.s -- the first J18 program for the display: "J18 TYPE 340"
; and a box that bounces under it. No ROM and no interrupts: it polls
; the clock for its sixty steps a second and the display for READY.
; Assembled image: rom/hello340.img. Run with --display, then p7sim.
; Numbers are octal.

CKCSR=10120                     ; clock: READY at bit 17 on a tick
CKTAKE=10121                    ; written with anything, takes the tick
DPCSR=10240                     ; display: READY at bit 17 while idle
DPGO=10241                      ; 1 starts a list
DPADDR=10242                    ; the list's address
DPCNT=10243                     ; the most words it may fetch

        .ORG    30100           ; in memory: 0-7777 is ROM, and this stores
START:  MOVEM   R0, @#CKTAKE    ; begin from a fresh tick

; One step a tick. An edge turns the box round and costs it that step.
STEP:   SKIPL   @#CKCSR         ; a tick?
        JRST    STEP
        MOVEM   R0, @#CKTAKE

        MOVE    R0, @#X
        ADD     R0, @#DX
        CAML    R0, @#LO        ; skips when left of the low edge
        CAMLE   R0, @#XHI       ; skips when not right of the high one
        JRST    XTURN
        MOVEM   R0, @#X
        JRST    YSTEP
XTURN:  MOVNS   @#DX

YSTEP:  MOVE    R0, @#Y
        ADD     R0, @#DY
        CAML    R0, @#LO
        CAMLE   R0, @#YHI
        JRST    YTURN
        MOVEM   R0, @#Y
        JRST    PLACE
YTURN:  MOVNS   @#DY

; The list is changed only while the display is idle, so it never
; fetches a half-moved box.
PLACE:  SKIPL   @#DPCSR         ; the last list done?
        JRST    PLACE
        MOVE    R0, @#Y
        ADD     R0, @#YWORD
        MOVEM   R0, @#BOXY
        MOVE    R0, @#X
        ADD     R0, @#XWORD
        MOVEM   R0, @#BOXX

; A list is drawn once and the phosphor fades, so every list done is
; started again until the next tick.
DRAW:   MOVE    R0, @#LISTAT
        MOVEM   R0, @#DPADDR
        MOVE    R0, @#ROOM
        MOVEM   R0, @#DPCNT
        MOVE    R0, @#ONE
        MOVEM   R0, @#DPGO
AGAIN:  SKIPGE  @#CKCSR         ; a tick: go and move the box
        JRST    STEP
        SKIPL   @#DPCSR
        JRST    AGAIN
        JRST    DRAW

X:      100                     ; the box's lower left
Y:      200
DX:     3
DY:     2
LO:     20                      ; 16
XHI:    1663                    ; 1023 - 16 - the box's side of 60
YHI:    1440                    ; 800, under the title
YWORD:  220000                  ; a point word for y, the next in point mode
XWORD:  100000                  ; a point word for x, the next in vector mode
LISTAT: LIST
ROOM:   100
ONE:    1

; Parameter words: 2000 stops, 100 sets the scale from bits 5-4, 10 the
; brightness from bits 2-0, and bits 15-13 are the next word's mode.
LIST:   000017                  ; brightness 7
        020140                  ; scale 2, then a point
        221604                  ; y 900, unlit
        060560                  ; x 368, unlit, then characters
        126170                  ; J18    three six-bit codes a word:
        402431                  ;  TY    a letter is its ASCII less 100,
        200540                  ; PE     the rest are ASCII
        636460                  ; 340
        373737                  ; 37 escapes to parameter mode
        020100                  ; scale 0, then a point
BOXY:   220000                  ; y, unlit
BOXX:   100000                  ; x, unlit, then vectors
        200074                  ; lit, 60 right: 200000 lit, y in 14-8,
        236000                  ; lit, 60 up     x in 6-0, sign at 15 and 7
        200274                  ; lit, 60 left
        736000                  ; lit, 60 down, and 400000 escapes
        002000                  ; stop
        .END
