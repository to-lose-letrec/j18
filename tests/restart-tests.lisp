(in-package #:j18/tests)

;;;; A fault can be restarted: the PC saved is the instruction's start, the
;;;; registers and the flags are as they stood when it began, and a skip
;;;; whose next instruction cannot be read is not lost and not taken twice.
;;;; A trace owed is kept the same way, as TP in ST, so that the trace trap
;;;; is never an entry made on top of another.
;;;; Source of truth: doc/design.md "Interrupts and traps".

(def-suite restart-tests :in all-tests)
(in-suite restart-tests)

(defun user-cpu (limit)
  "User mode at PRI 0, a low segment of LIMIT words at base 0, PC 1000."
  (let ((cpu (fresh-cpu :st (dpb 1 +st-u+ 0))))
    (setf (llim cpu) limit)
    cpu))

(defun saved-pc (cpu) (aref (memory cpu) (isp cpu)))
(defun saved-st (cpu) (aref (memory cpu) (1+ (isp cpu))))

(defun return-from-fault (cpu limit)
  "What a handler does that cures a bounds fault: widen the segment and RTI."
  (setf (llim cpu) limit)
  (load-words cpu #o64 +rti+)
  (cycle cpu))

;;; The saved PC.

(test every-fault-saves-the-start-of-the-instruction
  (flet ((saved (slot &rest words)
           (let ((cpu (user-cpu #o2000)))
             (apply #'load-words cpu #o1000 words)
             (load-words cpu #o1010 (w #o10 1 3 7 0) #o5000)   ; MOVE R1, @#5000
             (cycle cpu)
             (is (= slot (pc cpu)))
             (saved-pc cpu))))
    (is (= #o1000 (saved #o60 (w #o53 1 6 7 0) 5)) "illegal, two words")
    (is (= #o1000 (saved #o62 (halt 0))) "privileged")
    (is (= #o1000 (saved #o64 (w #o10 1 3 7 0) #o5000)) "bounds, two words")
    (is (= #o1000 (saved #o64 (w #o70 0 3 7 0) #o1010)) "bounds under XCT: the XCT")))

;;; The registers.

(test a-fault-puts-a-stepped-register-back
  (flet ((r2-after (mode r2)
           (let ((cpu (user-cpu #o2000)))
             (setf (reg cpu 2) r2)
             (load-words cpu #o1500 #o5000 #o5000)
             (load-words cpu #o1000 (w #o10 1 mode 2 0))       ; MOVE R1, ...
             (cycle cpu)
             (is (= #o64 (pc cpu)))
             (reg cpu 2))))
    (is (= #o3000 (r2-after 2 #o3000)) "(R2)+")
    (is (= #o3001 (r2-after 4 #o3001)) "-(R2)")
    (is (= #o1500 (r2-after 3 #o1500)) "@(R2)+")
    (is (= #o1501 (r2-after 5 #o1501)) "@-(R2)")))

(test a-faulting-pop-puts-the-pointer-and-the-loaded-registers-back
  (let ((cpu (user-cpu #o2000)))
    (setf (reg cpu 6) #o1777 (reg cpu 0) 7 (reg cpu 1) 7)
    (load-words cpu #o1777 55)
    (load-words cpu #o1000 (maskw #o16 6 #o003))               ; POP R6, {R0, R1}
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (is (equal '(7 7 #o1777) (list (reg cpu 0) (reg cpu 1) (reg cpu 6))))
    (load-words cpu #o2000 66)
    (return-from-fault cpu #o4000)
    (cycle cpu)
    (is (equal '(55 66 #o2001) (list (reg cpu 0) (reg cpu 1) (reg cpu 6))))))

(test a-faulting-pushj-puts-both-registers-back
  (let ((cpu (user-cpu #o2000)))
    (setf (reg cpu 6) #o2002 (reg cpu 2) #o1500)
    (load-words cpu #o1500 #o1200)
    (load-words cpu #o1000 (w #o06 6 3 2 0))                   ; PUSHJ R6, @(R2)+
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (is (= #o1000 (saved-pc cpu)))
    (is (equal '(#o2002 #o1500) (list (reg cpu 6) (reg cpu 2))))
    (return-from-fault cpu #o4000)
    (cycle cpu)
    (is (= #o1200 (pc cpu)))
    (is (equal '(#o2001 #o1501) (list (reg cpu 6) (reg cpu 2))))
    (is (= #o1001 (aref (memory cpu) #o2001)))))

(test a-fault-on-the-interrupt-stack-puts-isp-back
  ;; In exec mode the one fault a push can take is memory that is not
  ;; there. The entry then halts, since its own frame would land there too.
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :rom nil :memory-words #o40000))))
    (setf (pc cpu) #o1000 (isp cpu) #o40001)
    (load-words cpu #o1000 (maskw #o17 7 #o001))               ; PUSH ISP, {R0}
    (cycle cpu)
    (is (eq :halted (state cpu)))
    (is (= #o40001 (isp cpu)))))

;;; The flags.

(test a-faulting-store-puts-the-flags-back
  (let ((cpu (user-cpu #o2000)))
    (setf (hbase cpu) #o4000 (hlim cpu) #o100 (hprot cpu) t (reg cpu 1) 1)
    (load-words cpu #o4000 #o777777)
    (load-words cpu #o1000 (w #o50 1 3 7 0) #o400000)          ; ADDM R1, @#400000
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (is (eq :protected (fault-kind cpu)))
    (is (= (dpb 1 +st-u+ 0) (saved-st cpu)) "C is not in the ST the handler sees")))

;;; BLT is its own case: the pair is its progress and stays where it got to.

(test blt-keeps-its-pair-at-a-fault-and-finishes-when-restarted
  (let ((cpu (user-cpu #o3002)))
    (load-words cpu #o2000 11 12 13 14)
    (set-pair cpu 0 #o2000 #o3000)
    (setf (reg cpu 2) #o3003)
    (load-words cpu #o1000 (w #o42 0 1 2 0))                   ; BLT R0, (R2)
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (is (= #o1000 (saved-pc cpu)))
    (is (equal '(#o2002 #o3002) (pair-of cpu 0)))
    (return-from-fault cpu #o4000)
    (cycle cpu)
    (is (= #o1001 (pc cpu)))
    (is (equal '(11 12 13 14) (loop for a from #o3000 to #o3003 collect (aref (memory cpu) a))))
    (is (equal '(#o2004 #o3004) (pair-of cpu 0)))))

;;; The whole of it.

(test a-restarted-instruction-runs-once
  (let ((cpu (user-cpu #o2000)))
    (setf (reg cpu 2) #o3000)
    (load-words cpu #o3000 55)
    (load-words cpu #o1000 (w #o10 1 2 2 0))                   ; MOVE R1, (R2)+
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (return-from-fault cpu #o4000)
    (cycle cpu)
    (is (equal '(#o1001 55 #o3001) (list (pc cpu) (reg cpu 1) (reg cpu 2))))))

;;; The skip. The instruction is the last word of the segment, so the word
;;; after it, which a skip must read to learn its length, cannot be read.
;;; Once the segment is widened the skip is taken: the two-word MOVE at
;;; 1001 does not run, and the instruction's own work was done once.

(defun skip-at-the-edge (word setup)
  "WORD at 1000 in a segment that ends there; MOVE R4, #1 after it and
TRAP 0 after that. Runs to the fault, cures it, and runs to the TRAP.
Returns the processor, or nil if either was not reached."
  (let ((cpu (user-cpu #o1001)))
    (funcall setup cpu)
    (load-words cpu #o1000 word (w #o10 4 2 7 0) 1 (imm12 #o02 0))
    (flet ((reaches (slot)
             (loop for n from 1 to 8
                   do (cycle cpu)
                   thereis (= slot (pc cpu)))))
      (when (reaches #o64)
        (return-from-fault cpu #o2000)
        (when (reaches #o40)
          cpu)))))

(defmacro skips-once (name word (&rest setup) &body checks)
  `(let ((cpu (skip-at-the-edge ,word (lambda (cpu) (declare (ignorable cpu)) ,@setup))))
     (is (not (null cpu)) "~A: the fault, then the TRAP" ,name)
     (when cpu
       (is (= 0 (reg cpu 4)) "~A: the instruction after was skipped" ,name)
       (is (= #o1004 (saved-pc cpu)) "~A: and the TRAP after that ran" ,name)
       ,@checks)))

(test a-skip-that-cannot-read-the-next-instruction-is-taken-once
  (skips-once "AOSA" (w #o34 7 1 2 4)                          ; AOSA R7, (R2)
      ((setf (reg cpu 2) #o500) (load-words cpu #o500 10))
    (is (= 11 (aref (memory cpu) #o500))))
  (skips-once "SOSA" (w #o35 7 1 2 4)                          ; SOSA R7, (R2)
      ((setf (reg cpu 2) #o500) (load-words cpu #o500 10))
    (is (= 9 (aref (memory cpu) #o500))))
  (skips-once "ADDMA" (w #o50 1 1 2 4)                         ; ADDMA R1, (R2)
      ((setf (reg cpu 1) 1 (reg cpu 2) #o500) (load-words cpu #o500 10))
    (is (= 11 (aref (memory cpu) #o500))))
  (skips-once "ADDA" (w #o20 1 0 3 4)                          ; ADDA R1, R3
      ((setf (reg cpu 1) 5 (reg cpu 3) 3))
    (is (= 8 (reg cpu 1))))
  (skips-once "ADCA" (w #o22 1 0 3 4)                          ; ADCA R1, R3 with C set
      ((setf (reg cpu 1) 5 (reg cpu 3) 3 (ldb +st-c+ (st cpu)) 1))
    (is (= 9 (reg cpu 1))))
  (skips-once "DADDA" (w #o43 0 0 2 4)                         ; DADDA R0, R2
      ((set-pair cpu 0 0 5) (set-pair cpu 2 0 3))
    (is (equal '(0 8) (pair-of cpu 0))))
  (skips-once "TDCA" (w #o62 1 0 3 4)                          ; TDCA R1, R3
      ((setf (reg cpu 1) #o70 (reg cpu 3) #o7))
    (is (= #o77 (reg cpu 1))))
  (skips-once "TDZN" (w #o60 1 0 3 5)                          ; TDZN R1, R3
      ((setf (reg cpu 1) #o77 (reg cpu 3) #o7))
    (is (= #o70 (reg cpu 1))))
  (skips-once "TDOE" (w #o61 1 0 3 1)                          ; TDOE R1, R3
      ((setf (reg cpu 1) #o70 (reg cpu 3) #o7))
    (is (= #o77 (reg cpu 1)))))

;;; A skip that is owed is in ST, so whatever comes between an instruction
;;; and the one it skips carries it.

(test an-interrupt-before-a-skip-is-paid-saves-it-and-rti-pays-it
  (let ((cpu (fresh-cpu :st 0)))
    (setf (reg cpu 2) #o500)
    (load-words cpu #o1000 (w #o34 7 1 2 4)                    ; AOSA R7, (R2)
                           (w #o10 4 2 7 0) 1                  ; MOVE R4, #1, skipped
                           (halt 0))
    (load-words cpu (level-slot 3) (w #o10 5 2 7 0) 1 +rti+)   ; MOVE R5, #1; RTI
    (setf (irq cpu) (ash 1 3))
    (cycle cpu)
    (is (= (level-slot 3) (pc cpu)))
    (is (= #o1001 (saved-pc cpu)))
    (is (= 1 (ldb +st-skip+ (saved-st cpu))) "the skip is in the ST saved")
    (is (= 0 (ldb +st-skip+ (st cpu))) "and not in the handler's")
    (setf (irq cpu) 0)
    (is (eq :halted (run cpu :budget 10)))
    (is (equal '(0 1) (list (reg cpu 4) (reg cpu 5))) "the handler's first instruction ran; the MOVE did not")
    (is (= 1 (aref (memory cpu) #o500)))))

(test a-blt-after-a-skip-resumes-at-the-blt
  (let ((cpu (fresh-cpu :st 0)))
    (load-words cpu #o2000 11 12 13)
    (set-pair cpu 0 #o2000 #o3000)
    (setf (reg cpu 2) #o3002 (reg cpu 3) #o500)
    (load-words cpu #o1000 (w #o34 7 1 3 4)                    ; AOSA R7, (R3)
                           (w #o10 4 2 7 0) 1                  ; MOVE R4, #1, skipped
                           (w #o42 0 1 2 0)                    ; BLT R0, (R2)
                           (halt 0))
    (load-words cpu (level-slot 3) +rti+)
    (cycle cpu)                                                ; the AOSA
    (setf (irq cpu) (ash 1 3))
    (cycle cpu)                                                ; the skip, one word of the BLT, the interrupt
    (is (= (level-slot 3) (pc cpu)))
    (is (= #o1003 (saved-pc cpu)) "the BLT, not the instruction skipped")
    (is (= 0 (ldb +st-skip+ (saved-st cpu))))
    (setf (irq cpu) 0)
    (is (eq :halted (run cpu :budget 10)))
    (is (= 0 (reg cpu 4)))
    (is (equal '(11 12 13) (loop for a from #o3000 to #o3002 collect (aref (memory cpu) a))))))

(test a-fault-after-a-skip-does-not-skip-again
  (let ((cpu (user-cpu #o2000)))
    (setf (reg cpu 2) #o500 (reg cpu 3) #o3000)
    (load-words cpu #o3000 55)
    (load-words cpu #o1000 (w #o34 7 1 2 4)                    ; AOSA R7, (R2)
                           (w #o10 4 2 7 0) 1                  ; MOVE R4, #1, skipped
                           (w #o10 1 1 3 0))                   ; MOVE R1, (R3): faults
    (cycle cpu)
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (is (= #o1003 (saved-pc cpu)))
    (is (= 0 (ldb +st-skip+ (saved-st cpu))))
    (return-from-fault cpu #o4000)
    (cycle cpu)
    (is (equal '(#o1004 55 0) (list (pc cpu) (reg cpu 1) (reg cpu 4))))))

;;; The trace pending. A traced instruction that completes leaves TP set,
;;; and the next cycle takes the trace trap in place of fetching.

(defun traced-cpu ()
  "Exec mode at PRI 0 with T set, PC 1000."
  (fresh-cpu :st (dpb 1 +st-t+ 0)))

(defun flags-of (st) (list (ldb +st-t+ st) (ldb +st-tp+ st)))

(test a-traced-instruction-leaves-the-trace-pending-and-the-next-cycle-takes-it
  (let ((cpu (traced-cpu)))
    (load-words cpu #o1000 +nop+ (halt 0))
    (cycle cpu)
    (is (= #o1001 (pc cpu)))
    (is (equal '(1 1) (flags-of (st cpu))))
    (is (= #o700 (isp cpu)) "no entry yet")
    (cycle cpu)
    (is (= #o66 (pc cpu)))
    (is (= #o1001 (saved-pc cpu)))
    (is (equal '(1 0) (flags-of (saved-st cpu))) "T as it stood, and the debt paid")
    (is (equal '(0 0) (flags-of (st cpu))))
    (is (eq :running (state cpu)) "the HALT was not run")))

(test a-traced-trap-carries-the-trace-in-its-frame
  (let ((cpu (traced-cpu)))
    (load-words cpu #o1000 (imm12 #o02 5) (halt 0))            ; TRAP 5
    (load-words cpu +trap-slot+ +rti+)
    (cycle cpu)
    (is (= +trap-slot+ (pc cpu)))
    (is (= #o676 (isp cpu)) "one entry and not two")
    (is (= #o1001 (saved-pc cpu)))
    (is (equal '(1 1) (flags-of (saved-st cpu))) "the trace is owed by the caller")
    (is (equal '(0 0) (flags-of (st cpu))) "and not by the handler")
    (cycle cpu)                                                ; the handler's RTI
    (is (= #o1001 (pc cpu)))
    (is (equal '(1 1) (flags-of (st cpu))))
    (cycle cpu)
    (is (= #o66 (pc cpu)) "the trap comes before the caller's next instruction")
    (is (= #o1001 (saved-pc cpu)))
    (is (equal '(1 0) (flags-of (saved-st cpu))))
    (is (eq :running (state cpu)))))

(test a-traced-instruction-that-faults-owes-nothing
  (let ((cpu (user-cpu #o2000)))
    (setf (ldb +st-t+ (st cpu)) 1
          (reg cpu 3) #o3000)
    (load-words cpu #o3000 55)
    (load-words cpu #o1000 (w #o10 1 1 3 0) (halt 0))          ; MOVE R1, (R3): faults
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (is (= #o676 (isp cpu)) "one entry and not two")
    (is (= #o1000 (saved-pc cpu)))
    (is (equal '(1 0) (flags-of (saved-st cpu))))
    (return-from-fault cpu #o4000)
    (cycle cpu)                                                ; the MOVE again, traced as if for the first time
    (is (equal '(#o1001 55) (list (pc cpu) (reg cpu 1))))
    (is (equal '(1 1) (flags-of (st cpu))))
    (cycle cpu)
    (is (= #o66 (pc cpu)))
    (is (= #o1001 (saved-pc cpu)))))

(test an-interrupt-after-a-traced-instruction-carries-the-trace
  (let ((cpu (traced-cpu)))
    (load-words cpu #o1000 +nop+ (halt 0))
    (load-words cpu (level-slot 3) +rti+)
    (setf (irq cpu) (ash 1 3))
    (cycle cpu)
    (is (= (level-slot 3) (pc cpu)))
    (is (= #o1001 (saved-pc cpu)))
    (is (equal '(1 1) (flags-of (saved-st cpu))))
    (is (equal '(0 0) (flags-of (st cpu))))
    (setf (irq cpu) 0)
    (cycle cpu)                                                ; the handler's RTI
    (cycle cpu)
    (is (= #o66 (pc cpu)))
    (is (= #o1001 (saved-pc cpu)))
    (is (equal '(1 0) (flags-of (saved-st cpu))))))

(test a-traced-push-of-st-saves-the-trace-clear
  (let ((cpu (traced-cpu)))
    (setf (reg cpu 6) #o3000)
    (load-words cpu #o1000 (maskw #o17 6 #o400))               ; PUSH R6, {ST}
    (cycle cpu)
    (is (equal '(1 0) (flags-of (aref (memory cpu) (reg cpu 6)))) "the instruction never sees its own debt")
    (is (equal '(1 1) (flags-of (st cpu))))))

(test the-trace-is-taken-before-a-skip-is-paid
  (let ((cpu (traced-cpu)))
    (setf (reg cpu 2) #o500)
    (load-words cpu #o1000 (w #o34 7 1 2 4)                    ; AOSA R7, (R2)
                           (w #o10 4 2 7 0) 1                  ; MOVE R4, #1, skipped
                           (halt 0))
    (load-words cpu #o66 +rti+)
    (cycle cpu)
    (cycle cpu)
    (is (= #o66 (pc cpu)))
    (is (= #o1001 (saved-pc cpu)) "the instruction to be passed over, not yet passed")
    (is (= 1 (ldb +st-skip+ (saved-st cpu))))
    (is (equal '(1 0) (flags-of (saved-st cpu))))
    (is (eq :halted (run cpu :budget 10)))
    (is (= 0 (reg cpu 4)) "the skip was paid after the return")))

(test a-traced-return-to-an-untraced-context-still-traps
  "A debugger stepping through an RTI keeps the machine: the instruction
was traced, whatever ST it loaded."
  (let ((cpu (traced-cpu)))
    (setf (isp cpu) #o676)
    (load-words cpu #o676 #o2000 0)                            ; a frame: PC 2000, ST 0
    (load-words cpu #o1000 +rti+)
    (load-words cpu #o2000 (halt 0))
    (cycle cpu)
    (is (= #o2000 (pc cpu)))
    (is (equal '(0 1) (flags-of (st cpu))))
    (cycle cpu)
    (is (= #o66 (pc cpu)))
    (is (= #o2000 (saved-pc cpu)))
    (is (equal '(0 0) (flags-of (saved-st cpu))))))
