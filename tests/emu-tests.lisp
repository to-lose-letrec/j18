(in-package #:j18/tests)

(def-suite emu-tests :in all-tests)
(in-suite emu-tests)

(test reset-leaves-st-at-pri-7
  ;; The one reset value that is a convention rather than a zero.
  (is (= #o16000 (st (cpu-reset (make-instance 'j18-cpu))))))

;;; Operands.

(defun scratch-cpu ()
  "Exec mode. The instruction is at 1000 and PC has stepped past it to
1001, where the extension word 5 sits; R2 = 2000 and memory 2000.. =
100, 101, ...; 5 holds 300; 1007 (next PC + 5) holds 400; 400 holds 77."
  (let ((cpu (cpu-reset (make-instance 'j18-cpu))))
    (with-cpu (cpu)
      (setf pc #o1001
            (reg cpu 2) #o2000
            (aref memory #o1001) 5
            (aref memory 5) #o300
            (aref memory #o1007) #o400
            (aref memory #o400) #o77)
      (loop for i from 0 below 8
            do (setf (aref memory (+ #o2000 i)) (+ #o100 i))))
    cpu))

(defun specifier (mode idx)
  "MOVE R0 with the given mode and idx."
  (dpb mode +mode-field+ (dpb idx +idx-field+ #o100000)))

(test evaluator-agrees-with-instruction-length
  (dotimes (mode 8)
    (dotimes (idx 8)
      (let* ((cpu (scratch-cpu))
             (word (specifier mode idx))
             (extra (1- (instruction-length word))))
        (handler-case
            (progn (evaluate-operand cpu word :word)
                   (is (= extra (- (pc cpu) #o1001)) "mode ~D idx ~D" mode idx))
          (machine-trap (c)
            (is (and (= idx 7) (member mode '(0 1 4 5)))
                "mode ~D idx ~D raised ~A" mode idx c)))))))

(test autoincrement-and-autodecrement-step-by-width
  (loop for (width step) in '((:byte 1) (:word 1) (:pair 2))
        do (let ((cpu (scratch-cpu)))
             (evaluate-operand cpu (specifier 2 2) width)        ; (R2)+
             (is (= (+ #o2000 step) (reg cpu 2)) "~A (R2)+" width)
             (evaluate-operand cpu (specifier 4 2) width)        ; -(R2)
             (is (= #o2000 (reg cpu 2)) "~A -(R2)" width)))
  ;; Deferred modes step one word whatever the width: R2 points at a pointer.
  (let ((cpu (scratch-cpu)))
    (evaluate-operand cpu (specifier 3 2) :pair)                 ; @(R2)+
    (is (= #o2001 (reg cpu 2)))))

(test pc-forms-measure-from-the-next-instruction
  (let ((cpu (scratch-cpu)))                                     ; #5
    (is (= 5 (operand-value (evaluate-operand cpu (specifier 2 7) :word)))))
  (let ((cpu (scratch-cpu)))                                     ; @#5
    (is (= #o300 (operand-value (evaluate-operand cpu (specifier 3 7) :word)))))
  (let* ((cpu (scratch-cpu))                                     ; 5, relative: 1002 + 5
         (op (evaluate-operand cpu (specifier 6 7) :word)))
    (is (= #o1007 (operand-address op)))
    (is (= #o400 (operand-value op))))
  (let ((cpu (scratch-cpu)))                                     ; @5, relative deferred
    (is (= #o77 (operand-value (evaluate-operand cpu (specifier 7 7) :word))))))

(test immediate-and-register-rules
  (let ((cpu (scratch-cpu)))
    (signals machine-trap
      (setf (operand-value (evaluate-operand cpu (specifier 2 7) :word)) 1)))
  (let ((cpu (scratch-cpu)))
    (signals machine-trap (evaluate-operand cpu (specifier 0 2) :word :target t)))
  (let ((cpu (scratch-cpu)))
    (signals machine-trap (evaluate-operand cpu (specifier 2 7) :word :target t))))

(test byte-index-zero-is-the-high-byte
  (let ((cpu (scratch-cpu)))
    ;; Nine bits are three octal digits, so a word reads as its two bytes.
    (setf (aref (memory cpu) #o2000) #o123456)
    (setf (reg cpu 2) #o4000)                                    ; byte 0 of word 2000
    (is (= #o123 (operand-value (evaluate-operand cpu (specifier 1 2) :byte))))
    (setf (reg cpu 2) #o4001)                                    ; byte 1
    (let ((op (evaluate-operand cpu (specifier 1 2) :byte)))
      (is (= #o456 (operand-value op)))
      (setf (operand-value op) 0)
      (is (= #o123000 (aref (memory cpu) #o2000)) "the other byte is untouched"))))

(test user-context-checks-and-relocates
  (let ((cpu (scratch-cpu)))
    (with-cpu (cpu)
      (setf st (dpb 1 +st-u+ st)
            lbase #o20000 llim #o100 hbase #o30000 hlim #o10 hprot t
            (aref memory #o20050) #o777))
    (setf (reg cpu 2) #o50)
    (is (= #o777 (operand-value (evaluate-operand cpu (specifier 1 2) :word))))
    (setf (reg cpu 2) #o100)
    (signals machine-trap (operand-value (evaluate-operand cpu (specifier 1 2) :word)))
    (is (= #o100 (fault-addr cpu)))
    (is (eq :read (fault-kind cpu)))
    (setf (reg cpu 2) #o400005)
    (let ((op (evaluate-operand cpu (specifier 1 2) :word)))
      (is (= 0 (operand-value op)) "the high segment reads")
      (signals machine-trap (setf (operand-value op) 1))
      (is (eq :protected (fault-kind cpu)))))
  ;; PXCT: exec mode, but reads go through the user's low segment.
  (let ((cpu (scratch-cpu)))
    (with-cpu (cpu)
      (setf lbase #o20000 llim #o100 (aref memory #o20050) #o777))
    (setf (reg cpu 2) #o50)
    (let ((*pxct-reads* t))
      (is (= #o777 (operand-value (evaluate-operand cpu (specifier 1 2) :word)))))
    (is (= 0 (operand-value (evaluate-operand cpu (specifier 1 2) :word)))
        "exec mode is unrelocated")))

;;; The cycle loop. Words are built by hand until the assembler exists.

(defun w (opcode &optional (reg 0) (mode 0) (idx 0) (aux 0))
  (logior (ash opcode 12) (ash reg 9) (ash mode 6) (ash idx 3) aux))
(defun imm12 (opcode n) (logior (ash opcode 12) (& n #o7777)))
(defun maskw (opcode reg mask) (logior (ash opcode 12) (ash reg 9) mask))

(defparameter +nop+ (w #o07 0 1 0 0))          ; JUMP never, (R0)
(defparameter +rti+ (maskw #o16 7 #o600))      ; POP ISP, {ST, PC}
(defun halt (n) (imm12 #o01 n))

(defun load-words (cpu address &rest words)
  (loop for word in words
        for a from address
        do (setf (aref (memory cpu) a) word)))

(defun fresh-cpu (&key (st (dpb 7 +st-pri+ 0)))
  "Exec mode at PRI 7 unless ST says otherwise, PC 1000, ISP 700, every level enabled."
  (let ((cpu (cpu-reset (make-instance 'j18-cpu))))
    (setf (pc cpu) #o1000 (st cpu) st (isp cpu) #o700 (pi-enable cpu) #xff)
    cpu))

(test trap-entry-saves-the-pc-past-the-whole-instruction
  "A user-mode decode trap on a two-word instruction: ST then PC pushed,
PC past both words though the extension was never fetched, U cleared,
PRI kept, the slot fetched."
  (let* ((old-st (dpb 1 +st-u+ (dpb 3 +st-pri+ 0)))
         (cpu (fresh-cpu :st old-st)))
    (setf (llim cpu) #o2000)
    (load-words cpu #o1000 (w #o53 1 6 7 0) 5)     ; unassigned opcode, index mode
    (cycle cpu)
    (is (= #o60 (pc cpu)))
    (is (= #o676 (isp cpu)))
    (is (= #o1002 (aref (memory cpu) #o676)))
    (is (= old-st (aref (memory cpu) #o677)))
    (is (= (dpb 3 +st-pri+ 0) (st cpu)))))

(test interrupt-sets-pri-and-rti-restores-it
  (let ((cpu (fresh-cpu :st (dpb 2 +st-pri+ 0))))
    (load-words cpu #o1000 +nop+ (halt 1))
    (load-words cpu (level-slot 5) +rti+)
    (setf (irq cpu) (ash 1 5))
    (cycle cpu)                                   ; NOP, then the interrupt
    (is (= (level-slot 5) (pc cpu)))
    (is (= 5 (ldb +st-pri+ (st cpu))))
    (is (= #o1001 (aref (memory cpu) (isp cpu))))
    (setf (irq cpu) (ash 1 2))                    ; the handler cleared 5; 2 is at PRI
    (cycle cpu)                                   ; RTI
    (is (= #o1001 (pc cpu)))
    (is (= 2 (ldb +st-pri+ (st cpu))))
    (cycle cpu)                                   ; HALT, level 2 held off
    (is (eq :halted (state cpu)))
    (is (= #o1002 (pc cpu)))))

(test halt-wakes-only-on-level-7-and-wait-on-any-level-above-pri
  (let ((cpu (fresh-cpu :st 0)))
    (load-words cpu #o1000 (halt #o42) (w #o71) +nop+ (halt 0))
    (load-words cpu (level-slot 6) +rti+)
    (load-words cpu (level-slot 7) +rti+)
    (is (eq :halted (run cpu)))
    (is (= #o42 (halt-code cpu)))
    (setf (irq cpu) (ash 1 6))
    (is (eq :halted (run cpu)))
    (setf (irq cpu) (ash 1 7))
    (is (eq :running (run cpu :budget 0)))
    (is (= (level-slot 7) (pc cpu)))
    (setf (irq cpu) 0)
    (is (eq :waiting (run cpu)))                  ; RTI, then WAIT
    (is (= #o1002 (pc cpu)))
    (setf (irq cpu) (ash 1 6))
    (is (eq :running (run cpu :budget 0)))
    (setf (irq cpu) 0)
    (is (eq :halted (run cpu)))                   ; RTI continues after the WAIT
    (is (= 0 (halt-code cpu)))))

(test skip-steps-over-a-two-word-instruction
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o1000 (w #o32 1 2 7 0) #o77      ; SKIP never R1, #77: a load
                           (w #o32 7 2 7 4) 0         ; SKIPA R7, #0
                           (w #o32 0 2 7 0) #o123     ; skipped, R0 stays 0
                           (halt 1))
    (run cpu)
    (is (= #o1007 (pc cpu)))
    (is (= #o77 (reg cpu 1)))
    (is (= 0 (reg cpu 0)))))

(test xct-runs-in-place-and-continues-after-itself
  "A skip by the executed instruction skips the word after the XCT; its
PC-relative operand measures from its own next word."
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o1000 (w #o70 0 3 7 0) #o2000    ; XCT @#2000
                           (w #o32 0 2 7 0) #o123     ; skipped
                           (w #o70 0 3 7 0) #o2002    ; XCT @#2002
                           (halt 1))
    (load-words cpu #o2000 (w #o32 7 2 7 4) 0         ; SKIPA R7, #0
                           (w #o32 1 6 7 0) 2)        ; SKIP never R1, 2(PC): 2004 + 2
    (load-words cpu #o2006 #o555)
    (run cpu)
    (is (= #o1007 (pc cpu)))
    (is (= 0 (reg cpu 0)))
    (is (= #o555 (reg cpu 1)))))

(test traps-under-xct-save-the-pc-after-the-xct
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o1000 (w #o70 0 3 7 0) #o2000)
    (load-words cpu #o2000 (w #o53))
    (cycle cpu)
    (is (= #o60 (pc cpu)))
    (is (= #o1002 (aref (memory cpu) (isp cpu))))
    (is (= #o2000 (fault-addr cpu))))
  (let ((cpu (fresh-cpu)))                            ; XCT of itself: five deep traps
    (load-words cpu #o1000 (w #o70 0 3 7 0) #o1000)
    (cycle cpu)
    (is (= #o60 (pc cpu))))
  (let ((cpu (fresh-cpu :st (dpb 1 +st-u+ 0))))       ; PXCT is exec-only
    (setf (llim cpu) #o4000)
    (load-words cpu #o1000 (w #o70 0 3 7 1) #o2000)
    (cycle cpu)
    (is (= #o62 (pc cpu)))))

(test push-and-pop-lay-the-frame-out-by-register-number
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 0) 10 (reg cpu 1) 11 (reg cpu 6) #o3000)
    (load-words cpu #o1000 (maskw #o17 6 #o603)       ; PUSH R6, {R0, R1, PC, ST}
                           (maskw #o16 6 #o003)       ; POP R6, {R0, R1}
                           (maskw #o17 6 #o100))      ; PUSH R6, {R6}: traps
    (cycle cpu)
    (is (= #o2774 (reg cpu 6)))
    (is (equal (list 10 11 #o1001 (st cpu))
               (loop for i below 4 collect (aref (memory cpu) (+ #o2774 i)))))
    (setf (reg cpu 0) 0 (reg cpu 1) 0)
    (cycle cpu)
    (is (= 10 (reg cpu 0)))
    (is (= #o2776 (reg cpu 6)))
    (cycle cpu)
    (is (= #o60 (pc cpu)))
    (is (= #o2776 (reg cpu 6))))
  (let ((cpu (fresh-cpu :st (dpb 1 +st-u+ (dpb 3 +st-pri+ 0)))))   ; user POP of ST: right byte only
    (setf (llim cpu) #o4000 (reg cpu 6) #o3000)
    (load-words cpu #o3000 #o777777)
    (load-words cpu #o1000 (maskw #o16 6 #o400))
    (cycle cpu)
    (is (= (dpb 1 +st-u+ (dpb 3 +st-pri+ #o777)) (st cpu)))))

(test trace-traps-after-the-instruction-that-follows-the-load-of-t
  (let ((cpu (fresh-cpu :st (dpb 3 +st-pri+ 0))))
    (setf (reg cpu 6) #o3000)
    (load-words cpu #o3000 (dpb 1 +st-t+ (dpb 3 +st-pri+ 0)))
    (load-words cpu #o1000 (maskw #o16 6 #o400) +nop+)   ; POP R6, {ST} sets T
    (cycle cpu)
    (is (= #o1001 (pc cpu)))
    (cycle cpu)
    (is (= #o66 (pc cpu)))
    (is (= #o1002 (aref (memory cpu) (isp cpu))))
    (is (= 0 (ldb +st-t+ (st cpu))))))

(test decode-traps-have-no-side-effects-but-memory-faults-keep-theirs
  (let ((cpu (fresh-cpu)))                            ; MOVE aux 6 is reserved
    (setf (reg cpu 2) #o2000)
    (load-words cpu #o1000 (w #o10 1 2 2 6))          ; MOVE R1, (R2)+ with aux 6
    (cycle cpu)
    (is (= #o60 (pc cpu)))
    (is (= #o2000 (reg cpu 2))))
  (let ((cpu (fresh-cpu :st (dpb 1 +st-u+ 0))))       ; SKIP R7, (R2)+ past the limit
    (setf (llim cpu) #o2000 (reg cpu 2) #o3000)
    (load-words cpu #o1000 (w #o32 7 2 2 0))
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (is (= #o3001 (reg cpu 2)))
    (is (= #o3000 (fault-addr cpu)))))

(test calls-return-past-the-whole-instruction
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 6) #o3000)
    (load-words cpu #o1000 (w #o06 6 3 7 0) #o2000    ; PUSHJ R6, @#2000
                           (w #o05 1 3 7 0) #o2001    ; JSP R1, @#2001
                           (halt 0))
    (load-words cpu #o2000 (maskw #o16 6 #o200)       ; POPJ R6
                           (w #o07 1 1 1 4))          ; JUMPA (R1)
    (run cpu)
    (is (= #o1005 (pc cpu)))
    (is (= #o1004 (reg cpu 1)))
    (is (= #o3000 (reg cpu 6)))))

(test jrst-jfcl-and-jump-take-their-conditions
  (let ((cpu (fresh-cpu :st (dpb 7 +st-pri+ #b011))))   ; C and V set
    (setf (reg cpu 0) #o777777)
    (load-words cpu #o1000 (imm12 #o03 2) (halt 1) (halt 2)
                           (w #o04 2 3 7 0) #o1010        ; JFCL V, @#1010: V set, jump and clear
                           (halt 3))
    (load-words cpu #o1010 (w #o07 0 3 7 2) #o1020        ; JUMPL R0, @#1020: -1 < 0
                           (halt 4))
    (load-words cpu #o1020 (w #o04 2 3 7 0) #o1000        ; JFCL V again: clear now, no jump
                           (imm12 #o03 6))                ; JRST +6 -> 1031
    (load-words cpu #o1026 (halt 5))
    (load-words cpu #o1031 (imm12 #o03 -4))               ; JRST -4 -> 1026
    (run cpu)
    (is (= 5 (halt-code cpu)))
    (is (= 1 (ldb +st-c+ (st cpu))))
    (is (= 0 (ldb +st-v+ (st cpu))))))

(test interrupt-stack-crossing-traps-once-and-a-further-entry-halts
  (let ((cpu (fresh-cpu :st 0)))
    (setf (isp cpu) #o601 (isplim cpu) #o600)
    (load-words cpu #o1000 +nop+)
    (load-words cpu (level-slot 3) +nop+)
    (load-words cpu #o70 (w #o53))                  ; the panic handler itself traps
    (setf (irq cpu) (ash 1 3))
    (cycle cpu)                                     ; NOP; the entry crosses; stack trap on top
    (is (= #o70 (pc cpu)))
    (is (= 7 (ldb +st-pri+ (st cpu))))
    (is (= #o575 (isp cpu)))
    (is (= (level-slot 3) (aref (memory cpu) #o575)))   ; the handler never ran
    (is (= #o1001 (aref (memory cpu) #o577)))           ; the interrupt's frame beneath
    (cycle cpu)                                     ; an entry below the limit
    (is (eq :halted (state cpu)))
    (is (= +stack-halt+ (halt-code cpu)))
    (is (= #o575 (isp cpu))))
  (let ((cpu (fresh-cpu)))                          ; a software push crosses after its instruction
    (setf (isp cpu) #o600 (isplim cpu) #o600)
    (load-words cpu #o1000 (maskw #o17 7 #o001))    ; PUSH ISP, {R0}
    (cycle cpu)
    (is (= #o70 (pc cpu)))
    (is (= #o575 (isp cpu)))))

(test isplim-zero-checks-nothing
  (let ((cpu (fresh-cpu :st 0)))
    (setf (isp cpu) 1)
    (load-words cpu #o1000 +nop+)
    (setf (irq cpu) (ash 1 3))
    (cycle cpu)
    (is (= (level-slot 3) (pc cpu)))
    (is (= #o777777 (isp cpu)))))

(test any-use-of-isp-in-user-mode-is-privileged
  (let ((cpu (fresh-cpu :st (dpb 1 +st-u+ 0))))
    (setf (llim cpu) #o4000)
    (load-words cpu #o1000 (maskw #o16 7 #o200))    ; POPJ ISP
    (cycle cpu)
    (is (= #o62 (pc cpu)))))
