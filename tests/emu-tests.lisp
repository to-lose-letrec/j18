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
