(in-package #:j18/tests)

(def-suite emu-tests :in all-tests)
(in-suite emu-tests)

(test reset-leaves-st-at-pri-7
  ;; The one reset value that is a convention rather than a zero.
  (is (= #o16000 (st (cpu-reset (make-instance 'j18-cpu))))))

(test reset-zeroes-ram-and-leaves-the-rom
  ;; A reset is not a reprogramming: the two ROM banks keep what the
  ;; loader put there, whether the reset is the host's or APR's bit 8.
  (flet ((loaded (&rest initargs)
           (let ((cpu (cpu-reset (apply #'make-instance 'j18-cpu initargs))))
             (dolist (a '(0 #o7777 #o20000 #o27777 #o30000 #o40000))
               (setf (aref (memory cpu) a) #o123456))
             cpu))
         (words (cpu)
           (loop for a in '(0 #o7777 #o20000 #o27777 #o30000 #o40000)
                 collect (aref (memory cpu) a))))
    (is (equal '(#o123456 #o123456 #o123456 #o123456 0 0)
               (words (cpu-reset (loaded)))))
    (let ((cpu (loaded)))
      (write-word cpu #o17760 #o400)                             ; APR word 0, bit 8
      (is (equal '(#o123456 #o123456 #o123456 #o123456 0 0) (words cpu))))
    (is (equal '(0 0 0 0 0 0) (words (cpu-reset (loaded :rom nil))))
        "with no ROM the banks are RAM, and zeroed")
    (let ((cpu (cpu-reset (make-instance 'j18-cpu :memory-words #o4000))))
      (setf (aref (memory cpu) 0) #o123456)
      (is (= #o123456 (aref (memory (cpu-reset cpu)) 0)) "a machine smaller than the banks"))))

;;; Operands.

(defun scratch-cpu ()
  "Exec mode. The instruction is at 1000 and PC has stepped past it to
1001, where the extension word 5 sits; R2 = 2000 and memory 2000.. =
100, 101, ...; 5 holds 300; 1007 (next PC + 5) holds 400; 400 holds 77."
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :rom nil))))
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

(test nonexistent-memory-traps-bounds-in-either-mode
  ;; A machine of 64K words: a reference past the top traps as a bounds
  ;; fault of kind nonexistent, in exec mode (where nothing else traps) and
  ;; through a user segment whose base carries it past the top. APR word 0
  ;; reports the kind, word 1 the virtual address, word 6 the top of memory.
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :memory-words #o200000))))
    (setf (aref (memory cpu) #o177776) #o177776)
    (is (= #o177776 (read-word cpu #o177776)) "the last word exists")
    (signals machine-trap (read-word cpu #o200000))
    (is (eq :nonexistent (fault-kind cpu)))
    (is (= #o200000 (fault-addr cpu)))
    (is (= 5 (read-word cpu (+ +io-base+ (* 16 +apr-block+)))))
    (is (= #o177777 (read-word cpu (+ +io-base+ (* 16 +apr-block+) 6))))
    (with-cpu (cpu)
      (setf st (dpb 1 +st-u+ st) lbase #o170000 llim #o20000))
    (signals machine-trap (write-word cpu #o10000 1))      ; physical 200000
    (is (eq :nonexistent (fault-kind cpu)))
    (is (= #o10000 (fault-addr cpu)) "the virtual address, as for every fault")))

(test memory-above-natural-memory
  ;; A machine of 1M words: MEMTOP stays at the top of natural memory, the
  ;; 256K words an address reaches, and APR word 7 counts every page. Both
  ;; are read-only. Exec mode reaches all of natural memory and no more,
  ;; having no address for the rest.
  (flet ((apr (cpu word) (read-word cpu (+ +io-base+ (* 16 +apr-block+) word))))
    (let ((cpu (cpu-reset (make-instance 'j18-cpu :memory-words #o4000000))))
      (is (= #o4000000 (length (memory cpu))))
      (is (= #o777777 (apr cpu 6)) "MEMTOP is the top of natural memory")
      (is (= #o4000 (apr cpu 7)) "NPAGES counts all of it")
      (write-word cpu (+ +io-base+ (* 16 +apr-block+) 7) 1)
      (is (= #o4000 (apr cpu 7)) "NPAGES is read-only")
      (write-word cpu #o777777 #o123456)
      (is (= #o123456 (read-word cpu #o777777)) "the last natural word exists")
      (is (= #o123456 (aref (memory cpu) #o777777)))
      (is (= 0 (aref (memory cpu) #o1000000)) "and the word after it is not its neighbour"))
    (is (= #o1000 (apr (cpu-reset (make-instance 'j18-cpu)) 7)) "256K words is 1000 pages")
    (let ((cpu (cpu-reset (make-instance 'j18-cpu :memory-words #o200000))))
      (is (= #o200 (apr cpu 7)) "64K words is 200 pages")
      (is (= #o177777 (apr cpu 6))))
    (is (= #o20000 (apr (cpu-reset (make-instance 'j18-cpu :memory-words #o20000000)) 7))
        "4M words, the most a page number reaches")
    (signals error (make-instance 'j18-cpu :memory-words (1+ #o20000000)))))

(test mode-resets-to-segments-and-keeps-two-bits
  ;; APR word 8, MODE: bit 0 for the low half and bit 1 for the high. Both
  ;; are clear at reset, so the machine comes up segmented; the other bits
  ;; read zero; a reset by APR word 0 clears it with the rest.
  (let* ((cpu (cpu-reset (make-instance 'j18-cpu)))
         (apr (+ +io-base+ (* 16 +apr-block+))))
    (is (= 0 (read-word cpu (+ apr 8))) "segments at reset")
    (write-word cpu (+ apr 8) #o777777)
    (is (= 3 (read-word cpu (+ apr 8))) "two bits and no more")
    (write-word cpu (+ apr 8) 2)
    (is (= 2 (read-word cpu (+ apr 8))) "the high half alone")
    (is (= 2 (apr-mode cpu)))
    (write-word cpu apr (ash 1 8))
    (is (= 0 (read-word cpu (+ apr 8))) "the APR's reset clears it")
    (setf (apr-mode cpu) 3)
    (cpu-reset cpu)
    (is (= 0 (apr-mode cpu)))))

(defun paged-cpu ()
  "A machine of 1M words in user mode with both halves paged. The low
half's map is at 3000 and four pages long, the high half's at 3400 and two.
Low page 0 is physical page 21, page 1 is page 2001, above natural memory,
page 2 has no entry and page 3 is page 22. High page 400 is physical page
30 and page 401 is page 3777, the machine's last."
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :rom nil :memory-words #o4000000))))
    (with-cpu (cpu)
      (setf st (dpb 1 +st-u+ st)
            apr-mode 3
            lbase #o3000 llim 4
            hbase #o3400 hlim 2
            (aref memory #o3000) #o600021
            (aref memory #o3001) #o602001
            (aref memory #o3002) 0
            (aref memory #o3003) #o600022
            (aref memory #o3400) #o600030
            (aref memory #o3401) #o603777))
    cpu))

(test a-paged-half-translates-through-its-map
  ;; The entry's page number replaces the top three octal digits of the
  ;; address and the low three stand. A page may lie above natural memory,
  ;; where exec mode has no address for it.
  (let ((cpu (paged-cpu)))
    (setf (aref (memory cpu) #o21456) #o111
          (aref (memory cpu) #o2001456) #o222
          (aref (memory cpu) #o30007) #o333)
    (is (= #o111 (read-word cpu #o000456)) "low page 0 is physical page 21")
    (is (= #o222 (read-word cpu #o001456)) "low page 1 is above natural memory")
    (is (= #o333 (read-word cpu #o400007)) "the high half's map is indexed from zero")
    (write-word cpu #o003777 #o444)
    (is (= #o444 (aref (memory cpu) #o22777)) "a store goes where a fetch comes from")
    (write-word cpu #o401777 #o555)
    (is (= #o555 (aref (memory cpu) #o3777777)) "the last word of the machine")
    (is (= #o222 (read-word cpu #o001456 :fetch)) "a fetch is translated as a read is")
    ;; The map is in memory: a store to it changes the next reference.
    (setf (aref (memory cpu) #o3000) #o600022)
    (is (= #o444 (read-word cpu #o000777)) "the map is read on every reference"))
  ;; The note's example: in 123456 the page is 123 and the offset 456.
  (let ((cpu (paged-cpu)))
    (setf (llim cpu) #o124
          (aref (memory cpu) #o3123) #o601777
          (aref (memory cpu) #o1777456) #o707)
    (is (= #o707 (read-word cpu #o123456)))))

(test a-missing-page-faults-as-a-limit-does
  ;; Past the map's length, or an entry that is not valid: a bounds trap
  ;; with the kind fetch, read or write and the virtual address, exactly as
  ;; a reference past a segment's limit reports.
  (let ((cpu (paged-cpu)))
    (signals machine-trap (read-word cpu #o002005))
    (is (eq :read (fault-kind cpu)) "an entry that is not valid")
    (is (= #o002005 (fault-addr cpu)))
    (signals machine-trap (write-word cpu #o002005 1))
    (is (eq :write (fault-kind cpu)))
    (signals machine-trap (read-word cpu #o002005 :fetch))
    (is (eq :fetch (fault-kind cpu)))
    (signals machine-trap (read-word cpu #o004000))
    (is (eq :read (fault-kind cpu)) "the first page past the low map's length")
    (is (= #o004000 (fault-addr cpu)))
    (signals machine-trap (write-word cpu #o402000 1))
    (is (eq :write (fault-kind cpu)) "and past the high map's")
    (is (= #o402000 (fault-addr cpu)))
    (setf (llim cpu) 0)
    (signals machine-trap (read-word cpu 0))
    (is (eq :read (fault-kind cpu)) "a length of zero is no half at all")))

(test a-page-without-w-refuses-writes
  ;; W, bit 16 of the entry: clear, the page reads and fetches but a write
  ;; is a protected fault, kind 4, as for a protected high segment.
  (let ((cpu (paged-cpu))
        (apr (+ +io-base+ (* 16 +apr-block+))))
    (setf (aref (memory cpu) #o3000) #o400021
          (aref (memory cpu) #o21005) #o77)
    (is (= #o77 (read-word cpu 5)))
    (is (= #o77 (read-word cpu 5 :fetch)))
    (signals machine-trap (write-word cpu 5 1))
    (is (eq :protected (fault-kind cpu)))
    (is (= 5 (fault-addr cpu)))
    (is (= #o77 (aref (memory cpu) #o21005)) "nothing was stored")
    (setf (st cpu) (dpb 0 +st-u+ (st cpu)))
    (is (= 4 (read-word cpu apr)) "kind 4 in APR word 0")
    (setf (st cpu) (dpb 1 +st-u+ (st cpu)))
    (write-word cpu #o001005 1)
    (is (= 1 (aref (memory cpu) #o2001005)) "the next page has W and takes the store")))

(test a-bad-map-is-the-systems-error
  ;; Kind 6, bad map: a valid entry with bit 14 or 13 set, or naming a page
  ;; the machine does not have; or a map that is not in natural memory. The
  ;; kernel made the map, so the mistake is the kernel's, and the kind says
  ;; so where a missing page would blame the program.
  (let ((cpu (paged-cpu))
        (apr (+ +io-base+ (* 16 +apr-block+))))
    (flet ((bad (entry why)
             (setf (aref (memory cpu) #o3000) entry)
             (signals machine-trap (read-word cpu #o17))
             (is (eq :bad-map (fault-kind cpu)) why)
             (is (= #o17 (fault-addr cpu)))))
      (bad #o620021 "bit 13 set")
      (bad #o640021 "bit 14 set")
      (bad #o604000 "page 4000 on a machine of 4000 pages"))
    (setf (st cpu) (dpb 0 +st-u+ (st cpu)))
    (is (= 6 (read-word cpu apr)) "kind 6 in APR word 0")
    (setf (st cpu) (dpb 1 +st-u+ (st cpu)))
    ;; An entry that is not valid is looked at no further: its other bits
    ;; are the system's, and the fault is the program's.
    (setf (aref (memory cpu) #o3000) #o377777)
    (signals machine-trap (read-word cpu #o17))
    (is (eq :read (fault-kind cpu)) "not valid, whatever else it holds")
    ;; The system's bit 15 is ignored.
    (setf (aref (memory cpu) #o3000) #o700021 (aref (memory cpu) #o21017) #o65)
    (is (= #o65 (read-word cpu #o17)) "bit 15 is the system's")
    ;; A map in the I/O page, or running off the top of natural memory.
    (setf (lbase cpu) #o17760)
    (signals machine-trap (read-word cpu #o17))
    (is (eq :bad-map (fault-kind cpu)) "a map in the I/O page")
    (setf (lbase cpu) #o777777 (llim cpu) 4)
    (signals machine-trap (read-word cpu #o1017))
    (is (eq :bad-map (fault-kind cpu)) "a map that runs past 777777")
    (is (= #o1017 (fault-addr cpu)))
    (setf (aref (memory cpu) #o777777) #o600021)
    (is (= #o65 (read-word cpu #o17)) "though its last word inside is good"))
  ;; On a small machine the map may not lie past the top of memory.
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :rom nil :memory-words #o200000))))
    (with-cpu (cpu)
      (setf st (dpb 1 +st-u+ st) apr-mode 1 lbase #o200000 llim 1))
    (signals machine-trap (read-word cpu 0))
    (is (eq :bad-map (fault-kind cpu)) "a map past the top of a 64K machine")))

(test movea-under-pxct-is-the-entry-in-a-paged-half
  ;; MAP in a paged half: the map entry, flags and page number, where a
  ;; segment gives the physical address, which here might not fit a word.
  ;; The checks of a read or a write are made first, as for a segment.
  (flet ((movea-paged (aux r1 &optional (setup #'identity))
           (let ((cpu (paged-cpu)))
             (setf (st cpu) (dpb 0 +st-u+ (st cpu))
                   (pc cpu) #o1000
                   (reg cpu 1) r1)
             (funcall setup cpu)
             (load-words cpu #o1000 (w #o70 0 3 7 aux) #o2000)
             (load-words cpu #o2000 (w #o10 0 1 1 5))
             (cycle cpu)
             cpu)))
    (is (= #o602001 (reg (movea-paged 1 #o001456) 0)) "the entry for low page 1")
    (is (= #o602001 (reg (movea-paged 2 #o001456) 0)) "checked as a write, and W is set")
    (is (= #o603777 (reg (movea-paged 1 #o401000) 0)) "the high half")
    (is (= #o1002 (pc (movea-paged 1 #o001456))) "continues after the PXCT")
    (let ((cpu (movea-paged 1 #o002000)))               ; no page
      (is (= #o64 (pc cpu)))
      (is (= 0 (reg cpu 0)))
      (is (eq :read (fault-kind cpu))))
    (let ((cpu (movea-paged 2 #o000005                  ; a page without W
                            (lambda (cpu) (setf (aref (memory cpu) #o3000) #o400021)))))
      (is (= #o64 (pc cpu)))
      (is (eq :protected (fault-kind cpu))))
    (is (= #o400021 (reg (movea-paged 1 #o000005
                                      (lambda (cpu) (setf (aref (memory cpu) #o3000) #o400021)))
                         0))
        "but a read of it gives the entry, W clear")
    ;; The low half a segment and the high one paged: each answers in its own way.
    (flet ((mixed (cpu) (setf (apr-mode cpu) 2 (lbase cpu) #o20000 (llim cpu) #o100)))
      (is (= #o20050 (reg (movea-paged 1 #o50 #'mixed) 0)) "a segment gives the address")
      (is (= #o600030 (reg (movea-paged 1 #o400007 #'mixed) 0)) "a paged half the entry"))))

(test each-half-is-a-segment-or-a-map-by-its-own-bit
  ;; MODE bit 0 is the low half and bit 1 the high. With one set and the
  ;; other clear, a process has a paged half beside a word-exact segment.
  (let ((cpu (paged-cpu)))                  ; low paged, high a segment of 20 words at 40000
    (with-cpu (cpu)
      (setf apr-mode 1 hbase #o40000 hlim #o20 hprot nil
            (aref memory #o2001456) #o222
            (aref memory #o40017) #o333))
    (is (= #o222 (read-word cpu #o001456)) "the low half goes through its map")
    (is (= #o333 (read-word cpu #o400017)) "the high half is base plus offset")
    (write-word cpu #o400000 #o444)
    (is (= #o444 (aref (memory cpu) #o40000)))
    (signals machine-trap (read-word cpu #o400020))
    (is (eq :read (fault-kind cpu)) "one word past the segment's limit, not a page past")
    (signals machine-trap (read-word cpu #o002000))
    (is (eq :read (fault-kind cpu)) "and the low half still lacks its page 2")
    (setf (hprot cpu) t)
    (signals machine-trap (write-word cpu #o400000 1))
    (is (eq :protected (fault-kind cpu)) "the segment's protect bit holds for a segment"))
  (let ((cpu (paged-cpu)))                  ; low a segment of 100 words at 50000, high paged
    (with-cpu (cpu)
      (setf apr-mode 2 lbase #o50000 llim #o100 hprot t
            (aref memory #o50077) #o555
            (aref memory #o30007) #o666))
    (is (= #o555 (read-word cpu #o77)) "the low half is base plus offset")
    (signals machine-trap (read-word cpu #o100))
    (is (eq :read (fault-kind cpu)))
    (is (= #o666 (read-word cpu #o400007)) "the high half goes through its map")
    (write-word cpu #o400007 #o777)
    (is (= #o777 (aref (memory cpu) #o30007))
        "HLIM's protect bit means nothing to a paged half: the entry has W")))

(test blt-under-pxct-copies-between-two-maps
  ;; How a kernel copies from one process to another: the low half pointed
  ;; at the source's map, the high half at the destination's, and one BLT
  ;; under PXCT with both bits. Here the copy crosses a page boundary on
  ;; each side, into and out of pages above natural memory that exec mode
  ;; has no address for.
  (flet ((copy (from to end &optional (setup #'identity))
           (let ((cpu (paged-cpu)))
             (setf (st cpu) (dpb 0 +st-u+ (st cpu)) (pc cpu) #o1000)
             (set-pair cpu 0 from to)
             (setf (reg cpu 2) end)
             (setf (aref (memory cpu) #o21776) 11 (aref (memory cpu) #o21777) 12
                   (aref (memory cpu) #o2001000) 13 (aref (memory cpu) #o2001001) 14)
             (funcall setup cpu)
             (load-words cpu #o1000 (w #o70 0 3 7 3) #o2000)   ; PXCT 3, 2000
             (load-words cpu #o2000 (w #o42 0 1 2 0))          ; BLT R0, (R2)
             (cycle cpu)
             cpu)))
    (let ((cpu (copy #o000776 #o400776 #o401001)))
      (is (equal '(11 12 13 14)
                 (list (aref (memory cpu) #o30776) (aref (memory cpu) #o30777)
                       (aref (memory cpu) #o3777000) (aref (memory cpu) #o3777001))))
      (is (equal '(#o001002 #o401002) (pair-of cpu 0)) "the pair holds virtual addresses")
      (is (= #o1002 (pc cpu)))
      (is (= 0 (aref (memory cpu) #o776)) "nothing went to the exec address of that number"))
    ;; The destination runs off its map: the copy stops at the faulting
    ;; word with the pair there, as a BLT past a segment's limit does.
    (let ((cpu (copy #o000776 #o401776 #o402001)))
      (is (= #o64 (pc cpu)) "the bounds slot")
      (is (eq :write (fault-kind cpu)))
      (is (= #o402000 (fault-addr cpu)))
      (is (equal '(11 12) (list (aref (memory cpu) #o3777776) (aref (memory cpu) #o3777777)))
          "the words before the fault were copied")
      (is (equal '(#o001000 #o402000) (pair-of cpu 0))))
    ;; A segmented source and a paged destination, one of each kind.
    (let ((cpu (copy #o10 #o400776 #o401001
                     (lambda (cpu)
                       (setf (apr-mode cpu) 2 (lbase cpu) #o50000 (llim cpu) #o100)
                       (load-words cpu #o50010 21 22 23 24)))))
      (is (equal '(21 22 23 24)
                 (list (aref (memory cpu) #o30776) (aref (memory cpu) #o30777)
                       (aref (memory cpu) #o3777000) (aref (memory cpu) #o3777001)))))))

(test pxct-steps-an-autoincremented-register
  ;; A kernel's copy runs single instructions by PXCT, each standing
  ;; elsewhere under a label. An operand such as (R2)+ must step its
  ;; register as it would in place, and the reference must still go
  ;; through the map.
  (let ((cpu (paged-cpu))
        (asm (assemble-string (format nil "~{~A~%~}"
               '("	.ORG 1000"
                 "	PXCT 1,SRCINC"
                 "	PXCT 2,DSTINC"
                 "	PXCT 1,DSTGET"
                 "	HALT 0"
                 "SRCINC:	MOVE R0,(R2)+"
                 "DSTINC:	MOVEM R0,(R3)+"
                 "DSTGET:	MOVE R1,(R3)")))))
    (is (null (assembly-errors asm)))
    (replace (memory cpu) (assembly-words asm) :start1 #o1000)
    (setf (st cpu) (dpb 0 +st-u+ (st cpu)) (pc cpu) #o1000
          (reg cpu 2) #o000776 (reg cpu 3) #o400776
          (aref (memory cpu) #o776) #o77        ; what exec mode would have read
          (aref (memory cpu) #o21776) #o11      ; low page 0 is physical page 21
          (aref (memory cpu) #o30777) #o55)     ; high page 400 is physical page 30
    (is (eq :halted (run cpu :budget 100)))
    (is (= #o11 (reg cpu 0)) "the read went through the low map")
    (is (= #o000777 (reg cpu 2)) "and R2 was stepped")
    (is (= #o11 (aref (memory cpu) #o30776)) "the store went through the high map")
    (is (= #o400777 (reg cpu 3)) "and R3 was stepped")
    (is (= #o55 (reg cpu 1)) "the next read is of the word after")
    (is (= 0 (aref (memory cpu) #o400776)) "nothing went to the exec address of that number")))

(test blt-under-pxct-yields-to-an-interrupt-and-resumes-at-the-pxct
  ;; The saved PC of a BLT that an interrupt stops is the PXCT that ran
  ;; it, so the rest of the copy is mapped as the first part was.
  (let ((cpu (paged-cpu)))
    (setf (st cpu) 0 (pc cpu) #o1000 (isp cpu) #o700 (pi-enable cpu) #xff)
    (set-pair cpu 0 #o000776 #o400776)
    (setf (reg cpu 2) #o401000)
    (setf (aref (memory cpu) #o21776) 11 (aref (memory cpu) #o21777) 12
          (aref (memory cpu) #o2001000) 13)
    (load-words cpu #o1000 (w #o70 0 3 7 3) #o2000 (halt 0))    ; PXCT 3, 2000
    (load-words cpu #o2000 (w #o42 0 1 2 0))                    ; BLT R0, (R2)
    (load-words cpu (level-slot 3) +rti+)
    (setf (irq cpu) (ash 1 3))
    (cycle cpu)                                         ; one word, then the interrupt
    (is (= (level-slot 3) (pc cpu)))
    (is (= #o1000 (aref (memory cpu) (isp cpu))) "the saved PC is the PXCT")
    (is (equal '(#o000777 #o400777) (pair-of cpu 0)))
    (is (= 11 (aref (memory cpu) #o30776)))
    (setf (irq cpu) 0)
    (cycle cpu)                                         ; RTI
    (cycle cpu)                                         ; the PXCT again, from the pair
    (is (equal '(11 12 13)
               (list (aref (memory cpu) #o30776) (aref (memory cpu) #o30777)
                     (aref (memory cpu) #o3777000))))
    (is (equal '(#o001001 #o401001) (pair-of cpu 0)))
    (is (= #o1002 (pc cpu)))))

(test exec-mode-ignores-the-maps
  ;; MODE changes nothing for exec mode, which is unmapped: an address is
  ;; its own physical address whatever the maps say.
  (let ((cpu (paged-cpu)))
    (setf (st cpu) (dpb 0 +st-u+ (st cpu))
          (aref (memory cpu) #o456) #o123
          (aref (memory cpu) #o21456) #o111)
    (is (= #o123 (read-word cpu #o456)))
    (let ((*pxct-reads* t))
      (is (= #o111 (read-word cpu #o456)) "but a PXCT read goes through the user's map"))))

(test entry-into-nonexistent-memory-halts
  ;; ISP resets to 0 and its first push goes to 777777, which a small
  ;; machine does not have: an entry there halts with the stack code, as an
  ;; entry below ISPLIM does, rather than scribble or fault inside the entry.
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :memory-words #o200000))))
    (load-words cpu #o1000 +nop+)
    (setf (pc cpu) #o1000 (irq cpu) (ash 1 3) (pi-enable cpu) (ash 1 3)
          (st cpu) (dpb 0 +st-pri+ (st cpu)))
    (cycle cpu)
    (is (eq :halted (state cpu)))
    (is (= +stack-halt+ (halt-code cpu)))
    (is (= 0 (isp cpu)) "nothing was pushed")))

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


(defun load-words (cpu address &rest words)
  (loop for word in words
        for a from address
        do (setf (aref (memory cpu) a) word)))

(defun fresh-cpu (&key (st (dpb 7 +st-pri+ 0)))
  "Exec mode at PRI 7 unless ST says otherwise, PC 1000, ISP 700, every level enabled."
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :rom nil))))
    (setf (pc cpu) #o1000 (st cpu) st (isp cpu) #o700 (pi-enable cpu) #xff)
    cpu))

(test trap-entry-saves-the-start-of-the-instruction
  "A user-mode decode trap on a two-word instruction: ST then PC pushed,
the PC that of the instruction's first word, U cleared, PRI 7 as on every
entry, the slot fetched."
  (let* ((old-st (dpb 1 +st-u+ (dpb 3 +st-pri+ 0)))
         (cpu (fresh-cpu :st old-st)))
    (setf (llim cpu) #o2000)
    (load-words cpu #o1000 (w #o53 1 6 7 0) 5)     ; unassigned opcode, index mode
    (cycle cpu)
    (is (= #o60 (pc cpu)))
    (is (= #o676 (isp cpu)))
    (is (= #o1000 (aref (memory cpu) #o676)))
    (is (= old-st (aref (memory cpu) #o677)))
    (is (= (dpb 7 +st-pri+ 0) (st cpu)))))

(test interrupt-sets-pri-to-7-and-rti-restores-it
  "Level 5 enters at PRI 7, not 5, so a level 7 request waits for the
handler; RTI puts the interrupted PRI back."
  (let ((cpu (fresh-cpu :st (dpb 2 +st-pri+ 0))))
    (load-words cpu #o1000 +nop+ (halt 1))
    (load-words cpu (level-slot 5) +rti+)
    (setf (irq cpu) (ash 1 5))
    (cycle cpu)                                   ; NOP, then the interrupt
    (is (= (level-slot 5) (pc cpu)))
    (is (= 7 (ldb +st-pri+ (st cpu))))
    (is (= #o1001 (aref (memory cpu) (isp cpu))))
    (setf (irq cpu) (ash 1 7))
    (is (null (pending-level cpu)))               ; nothing gets in before the handler lets it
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

(test traps-under-xct-save-the-pc-of-the-xct
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o1000 (w #o70 0 3 7 0) #o2000)
    (load-words cpu #o2000 (w #o53))
    (cycle cpu)
    (is (= #o60 (pc cpu)))
    (is (= #o1000 (aref (memory cpu) (isp cpu))))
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

;;; A byte store is one store. Its merge reads the word it is about to
;;; write, so that read goes where the write goes: through the user's
;;; context under PXCT's write bit alone, and never to the kernel's word
;;; at the same address.

(defun byte-store-cpu ()
  "A low segment of 1000 words at 20000. The user's word 300 is physical
20300; the kernel's own word 300 holds something else."
  (let ((cpu (fresh-cpu)))
    (setf (lbase cpu) #o20000 (llim cpu) #o1000)
    (load-words cpu #o300 #o333444 #o555666)
    (load-words cpu #o20300 #o111222 #o777777)
    cpu))

(test a-byte-store-under-pxct-merges-with-the-word-it-writes
  (dolist (aux '(2 3))
    (let ((cpu (byte-store-cpu)))
      (setf (reg cpu 0) #o123
            (reg cpu 1) #o601)                          ; byte 1 of the user's word 300
      (load-words cpu #o1000 (w #o70 0 3 7 aux) #o2000) ; PXCT aux, 2000
      (load-words cpu #o2000 (w #o13 0 1 1 0))          ; STB R0, (R1)
      (cycle cpu)
      (is (= #o1002 (pc cpu)) "PXCT ~D" aux)
      (is (= #o111123 (aref (memory cpu) #o20300))
          "PXCT ~D: the user's left half is kept" aux)
      (is (= #o333444 (aref (memory cpu) #o300))
          "PXCT ~D: the kernel's word is neither read into it nor written" aux))))

(test bltb-under-pxct-copies-bytes-out
  ;; Copy-out, the write bit alone: four bytes of the kernel's at 3000
  ;; to the user's words 300 and 301. Each destination word takes two
  ;; stores, and the second must merge with what the first left.
  (let ((cpu (byte-store-cpu)))
    (load-words cpu #o3000 #o101102 #o103104)
    (setf (reg cpu 1) #o6000                            ; source, a byte index
          (reg cpu 2) #o600)                            ; destination, likewise
    (load-words cpu #o1000 (w #o70 0 3 7 2) #o2000)     ; PXCT 2, 2000
    (load-words cpu #o2000 (w #o42 1 3 7 1) #o603)      ; BLTB R1, @#603
    (cycle cpu)
    (is (= #o1002 (pc cpu)))
    (is (equal '(#o101102 #o103104)
               (list (aref (memory cpu) #o20300) (aref (memory cpu) #o20301))))
    (is (equal '(#o333444 #o555666)
               (list (aref (memory cpu) #o300) (aref (memory cpu) #o301)))
        "the kernel's words at those addresses are untouched")))

(test a-byte-store-is-checked-as-a-write
  ;; The merge read does not go first and fault as a read.
  (let ((cpu (byte-store-cpu)))
    (setf (reg cpu 1) #o2000)                           ; byte 0 of word 1000, the first outside
    (load-words cpu #o1000 (w #o70 0 3 7 2) #o2000)
    (load-words cpu #o2000 (w #o13 0 1 1 0))
    (cycle cpu)
    (is (= #o64 (pc cpu)))
    (is (eq :write (fault-kind cpu)))
    (is (= #o1000 (fault-addr cpu))))
  ;; In user mode nothing changes: both halves of the store are the user's.
  (let ((cpu (byte-store-cpu)))
    (setf (st cpu) (dpb 1 +st-u+ (st cpu))
          (pc cpu) #o100
          (reg cpu 0) #o123
          (reg cpu 1) #o600)                            ; byte 0 of the user's word 300
    (load-words cpu #o20100 (w #o13 0 1 1 0))           ; the user's own STB R0, (R1)
    (cycle cpu)
    (is (= #o101 (pc cpu)))
    (is (= #o123222 (aref (memory cpu) #o20300)))))

(defun movea-under (aux r1 &key (xct-aux nil))
  "MOVEA R0, (R1) at 2000, executed from 1000 by XCT with AUX, or by an
XCT with XCT-AUX of an XCT with AUX; the low segment is 100 words at 20000
and the high one, protected, 40 words at 30000. Returns the processor."
  (let ((cpu (fresh-cpu)))
    (setf (lbase cpu) #o20000 (llim cpu) #o100
          (hbase cpu) #o30000 (hlim cpu) #o40 (hprot cpu) t
          (reg cpu 1) r1)
    (if xct-aux
        (progn (load-words cpu #o1000 (w #o70 0 3 7 xct-aux) #o1004)
               (load-words cpu #o1004 (w #o70 0 3 7 aux) #o2000))
        (load-words cpu #o1000 (w #o70 0 3 7 aux) #o2000))
    (load-words cpu #o2000 (w #o10 0 1 1 5))
    (cycle cpu)
    cpu))

(test movea-under-pxct-is-the-physical-address
  "The KL10's MAP: the address formed is relocated and checked as a write
of it would be if the write bit is on, as a read otherwise; without PXCT,
MOVEA is as it was."
  (is (= #o20050 (reg (movea-under 1 #o50) 0)) "low segment")
  (is (= #o20050 (reg (movea-under 2 #o50) 0)) "the write bit alone")
  (is (= #o20050 (reg (movea-under 3 #o50) 0)) "both bits")
  (is (= #o20077 (reg (movea-under 1 #o77) 0)) "the last word inside the limit")
  (is (= #o1002 (pc (movea-under 1 #o50))) "continues after the PXCT")
  (let ((cpu (movea-under 1 #o100)))                  ; the first word outside
    (is (= #o64 (pc cpu)))
    (is (= 0 (reg cpu 0)))
    (is (eq :read (fault-kind cpu)))
    (is (= #o100 (fault-addr cpu))))
  (let ((cpu (movea-under 2 #o100)))
    (is (= #o64 (pc cpu)))
    (is (eq :write (fault-kind cpu))))
  ;; The protected high segment: a read maps, a write is refused.
  (is (= #o30007 (reg (movea-under 1 #o400007) 0)))
  (is (= #o64 (pc (movea-under 1 #o400040))) "past the high limit")
  (dolist (aux '(2 3))
    (let ((cpu (movea-under aux #o400007)))
      (is (= #o64 (pc cpu)))
      (is (= 0 (reg cpu 0)))
      (is (eq :protected (fault-kind cpu)))))
  (is (= #o50 (reg (movea-under 0 #o50) 0)) "plain XCT")
  (is (= #o100 (reg (movea-under 0 #o100) 0)) "and it checks nothing")
  (is (= #o20050 (reg (movea-under 0 #o50 :xct-aux 1) 0)) "the bit of an outer PXCT")
  (is (eq :protected (fault-kind (movea-under 1 #o400007 :xct-aux 2))) "the bits of both")
  (let ((cpu (fresh-cpu)))                            ; no segment at all
    (setf (reg cpu 1) #o50)
    (load-words cpu #o1000 (w #o70 0 3 7 1) #o2000)
    (load-words cpu #o2000 (w #o10 0 1 1 5))
    (cycle cpu)
    (is (= #o64 (pc cpu))))
  (let ((cpu (fresh-cpu)))                            ; a base that carries out of 18 bits
    (setf (lbase cpu) #o777770 (llim cpu) #o100 (reg cpu 1) #o50)
    (load-words cpu #o1000 (w #o70 0 3 7 1) #o2000)
    (load-words cpu #o2000 (w #o10 0 1 1 5))
    (cycle cpu)
    (is (= #o64 (pc cpu))))
  (let ((cpu (fresh-cpu :st (dpb 1 +st-u+ 0))))       ; user mode: the virtual address
    (setf (lbase cpu) #o1000 (llim cpu) #o100 (reg cpu 1) #o50 (pc cpu) 0)
    (load-words cpu #o1000 (w #o10 0 1 1 5))
    (cycle cpu)
    (is (= #o50 (reg cpu 0)))
    (is (= 1 (pc cpu)))))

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
    (cycle cpu)                                       ; the NOP, traced: the trap is pending
    (is (= #o1002 (pc cpu)))
    (cycle cpu)                                       ; and is taken in place of the next fetch
    (is (= #o66 (pc cpu)))
    (is (= #o1002 (aref (memory cpu) (isp cpu))))
    (is (= 0 (ldb +st-t+ (st cpu))))))

(test neither-a-decode-trap-nor-a-memory-fault-leaves-a-register-stepped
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
    (is (= #o3000 (reg cpu 2)))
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

;;; Move class, opcodes 10-15. A trap shows as PC at the illegal slot, 60.

(defun trapped-p (cpu) (= #o60 (pc cpu)))

(test store-to-an-immediate-traps-across-the-class
  (dolist (word (list (w #o11 1 2 7 0)                  ; MOVEM R1, #5
                      (w #o13 1 2 7 0)                  ; STB R1, #5
                      (w #o10 1 2 7 4)))                ; EXCH R1, #5
    (let ((cpu (fresh-cpu)))
      (setf (reg cpu 1) #o123)
      (load-words cpu #o1000 word 5)
      (cycle cpu)
      (is (trapped-p cpu) "~O" word)
      (is (= 5 (aref (memory cpu) #o1001)))
      (is (= #o123 (reg cpu 1))))))                     ; EXCH stored before it loaded

(test the-result-write-wins-over-the-side-effect
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o2000 (aref (memory cpu) #o2000) #o4321)
    (load-words cpu #o1000 (w #o10 1 2 1 0))            ; MOVE R1, (R1)+
    (cycle cpu)
    (is (= #o4321 (reg cpu 1)))))

(test move-variants-write-no-flag
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o1000
                (w #o10 1 2 7 1) #o400000               ; MOVN R1, #400000
                (w #o10 2 2 7 2) #o777777               ; MOVM R2, #-1
                (w #o10 3 2 7 3) #o123456)              ; SWAB R3, #123456
    (dotimes (i 3) (cycle cpu))
    (is (= #o400000 (reg cpu 1)))
    (is (= 1 (reg cpu 2)))
    (is (= #o456123 (reg cpu 3)))
    (is (= (dpb 7 +st-pri+ 0) (st cpu)))))

(test exch-swaps-with-memory-and-between-registers
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o111 (reg cpu 2) 5 (reg cpu 3) 6
          (aref (memory cpu) #o2000) #o222)
    (load-words cpu #o1000
                (w #o10 1 3 7 4) #o2000                 ; EXCH R1, @#2000
                (w #o10 2 0 3 4))                       ; EXCH R2, R3
    (dotimes (i 2) (cycle cpu))
    (is (= #o222 (reg cpu 1)))
    (is (= #o111 (aref (memory cpu) #o2000)))
    (is (= 6 (reg cpu 2)))
    (is (= 5 (reg cpu 3)))))

(test movea-is-the-address-and-has-none-for-a-register-or-an-immediate
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 2) #o2000)
    (load-words cpu #o1000 (w #o10 1 6 2 5) 4)          ; MOVEA R1, 4(R2)
    (cycle cpu)
    (is (= #o2004 (reg cpu 1))))
  (dolist (word (list (w #o10 1 0 2 5)                  ; MOVEA R1, R2
                      (w #o10 1 2 7 5)))                ; MOVEA R1, #5
    (let ((cpu (fresh-cpu)))
      (load-words cpu #o1000 word 5)
      (cycle cpu)
      (is (trapped-p cpu) "~O" word))))

(test movem-variants-follow-their-reg-rules
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o77 (reg cpu 5) #o55)
    (load-words cpu #o2000 #o4444 1 2 3)
    (load-words cpu #o1000
                (w #o11 1 0 2 0)                        ; MOVEM R1, R2: a reversed copy
                (w #o11 5 3 7 1) #o2000                 ; SETZM @#2000, reg 5 written and ignored
                (w #o11 7 3 7 3) #o2001                 ; MOVNS @#2001, no register
                (w #o11 3 3 7 3) #o2002                 ; MOVNS R3, @#2002
                (w #o11 7 3 7 0) #o2003)                ; MOVEM R7, @#2003: illegal
    (dotimes (i 5) (cycle cpu))
    (is (= #o77 (reg cpu 2)))
    (is (= 0 (aref (memory cpu) #o2000)))
    (is (= #o55 (reg cpu 5)))
    (is (= #o777777 (aref (memory cpu) #o2001)))
    (is (= #o777776 (aref (memory cpu) #o2002)))
    (is (= #o777776 (reg cpu 3)))
    (is (trapped-p cpu))
    (is (= 3 (aref (memory cpu) #o2003)))))

(test ldb-extends-by-aux-and-skips-on-the-byte-as-loaded
  ;; Word 2000 holds bytes 377 and 400: byte indexes 4000 and 4001.
  (let ((cpu (fresh-cpu)))
    (setf (aref (memory cpu) #o2000) #o377400)
    (load-words cpu #o1000
                (w #o12 1 3 7 3) #o4000                 ; LDB8S R1, @#4000: 377 signs from bit 7
                (w #o12 2 3 7 2) #o4001                 ; LDBS R2, @#4001: 400 signs from bit 8
                (w #o12 3 3 7 5) #o4001                 ; LDB8N R3, @#4001: low 8 bits are 0, no skip
                (w #o10 4 2 7 0) 1                      ; MOVE R4, #1
                (w #o12 5 3 7 4) #o4001                 ; LDBN R5, @#4001: 400, skip
                (w #o10 6 2 7 0) 1)                     ; MOVE R6, #1, skipped
    (dotimes (i 5) (cycle cpu))
    (is (= #o777777 (reg cpu 1)))
    (is (= #o777400 (reg cpu 2)))
    (is (= 0 (reg cpu 3)))
    (is (= 1 (reg cpu 4)))
    (is (= #o400 (reg cpu 5)))
    (is (= 0 (reg cpu 6))))
  (let ((cpu (fresh-cpu)))                              ; mode 0 is the low byte
    (setf (reg cpu 1) #o123456)
    (load-words cpu #o1000 (w #o12 0 0 1 0))            ; LDB R0, R1
    (cycle cpu)
    (is (= #o456 (reg cpu 0)))))

(test stb8-clears-bit-8-and-mode-0-keeps-the-high-byte
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o777 (reg cpu 2) #o123456)
    (load-words cpu #o1000
                (w #o13 1 3 7 1) #o4001                 ; STB8 R1, @#4001
                (w #o13 1 0 2 0))                       ; STB R1, R2
    (dotimes (i 2) (cycle cpu))
    (is (= #o377 (aref (memory cpu) #o2000)))
    (is (= #o123777 (reg cpu 2)))))

(test ext-and-dep-check-the-descriptor
  ;; Descriptor 603 is p = 6, s = 3: bits 6-8 of 123456 hold 4.
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 0) #o123456)
    (load-words cpu #o1000
                (w #o14 0 2 7 0) #o603                  ; EXT R0, #603
                (w #o14 2 2 7 1) #o603                  ; EXTS R2, #603: R2 = 0, field 0
                (w #o14 4 2 7 2) #o603                  ; EXTN R4, #603: field nonzero, skip
                (w #o10 6 2 7 0) 1)                     ; MOVE R6, #1, skipped
    (setf (reg cpu 2) #o123456)
    (dotimes (i 3) (cycle cpu))
    (is (= 4 (reg cpu 1)))
    (is (= #o777774 (reg cpu 3)))                       ; 4 in a 3-bit field is -4
    (is (= 0 (reg cpu 6))))
  (let ((cpu (fresh-cpu)))                              ; s = 0 yields 0; DEP leaves R+1 alone
    (setf (reg cpu 0) #o123456 (reg cpu 1) #o777 (reg cpu 2) #o123456 (reg cpu 3) 7)
    (load-words cpu #o1000
                (w #o14 0 2 7 0) #o600                  ; EXT R0, #600
                (w #o15 2 2 7 0) #o603)                 ; DEP R2, #603
    (dotimes (i 2) (cycle cpu))
    (is (= 0 (reg cpu 1)))
    (is (= #o123756 (reg cpu 2)))
    (is (= 7 (reg cpu 3))))
  (dolist (d (list #o10603 #o2403))                     ; bits 17-12 set; p + s = 23
    (let ((cpu (fresh-cpu)))                            ; via (R2)+: the trap undoes the step
      (setf (reg cpu 2) #o2000 (aref (memory cpu) #o2000) d)
      (load-words cpu #o1000 (w #o14 0 2 2 0))          ; EXT R0, (R2)+
      (cycle cpu)
      (is (trapped-p cpu) "~O" d)
      (is (= #o2000 (reg cpu 2)))))
  (let ((cpu (fresh-cpu)))                              ; no R7 to pair R6 with
    (load-words cpu #o1000 (w #o14 6 2 7 0) #o603)
    (cycle cpu)
    (is (trapped-p cpu))))

;;; Arithmetic class, opcodes 20-27.

(defun flag (cpu spec) (ldb spec (st cpu)))

(test add-and-sub-write-c-as-carry-and-borrow
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o777777 (reg cpu 2) 0 (reg cpu 3) 5)
    (load-words cpu #o1000
                (w #o20 1 2 7 0) 1                      ; ADD R1, #1: carries out
                (w #o21 2 2 7 0) 1                      ; SUB R2, #1: borrows
                (w #o21 3 2 7 0) 3)                     ; SUB R3, #3: clears C
    (cycle cpu)
    (is (= 0 (reg cpu 1)))
    (is (= 1 (flag cpu +st-c+)))
    (cycle cpu)
    (is (= #o777777 (reg cpu 2)))
    (is (= 1 (flag cpu +st-c+)))
    (cycle cpu)
    (is (= 2 (reg cpu 3)))
    (is (= 0 (flag cpu +st-c+)))))

(test v-is-sticky-and-c-is-not
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o777777 (reg cpu 2) #o377777 (reg cpu 3) 1)
    (load-words cpu #o1000
                (w #o20 1 2 7 0) 1                      ; -1 + 1: C, no V
                (w #o20 2 2 7 0) 1                      ; 377777 + 1: V, C cleared
                (w #o20 3 2 7 0) 1)                     ; 1 + 1: V stays
    (cycle cpu)
    (is (= 1 (flag cpu +st-c+)))
    (is (= 0 (flag cpu +st-v+)))
    (cycle cpu)
    (is (= #o400000 (reg cpu 2)))
    (is (= 0 (flag cpu +st-c+)))
    (is (= 1 (flag cpu +st-v+)))
    (cycle cpu)
    (is (= 1 (flag cpu +st-v+)))))

(test adc-and-sbc-chain-without-inversion
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 0) 0 (reg cpu 1) #o777777)           ; the pair 0,777777
    (load-words cpu #o1000
                (w #o20 1 2 7 0) 1                      ; ADD R1, #1
                (w #o22 0 2 7 0) 0                      ; ADC R0, #0: the carry in
                (w #o21 1 2 7 0) 1                      ; SUB R1, #1
                (w #o23 0 2 7 0) 0)                     ; SBC R0, #0: the borrow in
    (dotimes (i 2) (cycle cpu))
    (is (= 1 (reg cpu 0)))
    (is (= 0 (reg cpu 1)))
    (dotimes (i 2) (cycle cpu))
    (is (= 0 (reg cpu 0)))
    (is (= #o777777 (reg cpu 1)))))

(test the-arithmetic-skip-tests-the-signed-result
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 3) 1)
    (load-words cpu #o1000
                (w #o20 1 2 7 2) #o777777               ; ADDL R1, #-1: result -1, skip
                (w #o10 2 2 7 0) 1                      ; MOVE R2, #1, skipped
                (w #o20 3 2 7 7) #o777777               ; ADDG R3, #-1: result 0, no skip
                (w #o10 4 2 7 0) 1)                     ; MOVE R4, #1
    (dotimes (i 3) (cycle cpu))
    (is (= 0 (reg cpu 2)))
    (is (= 1 (reg cpu 4)))))

(test mul-fills-the-pair-and-imul-alone-admits-r6
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 0) #o777777 (reg cpu 2) #o777777 (reg cpu 6) 3)
    (load-words cpu #o1000
                (w #o24 0 2 7 0) 2                      ; MUL R0, #2: -1 x 2
                (w #o24 2 2 7 2) #o777777               ; MULU R2, #777777: (2^18-1)^2
                (w #o24 6 2 7 1) #o777777)              ; IMUL R6, #-1: low word only
    (dotimes (i 3) (cycle cpu))
    (is (= #o777777 (reg cpu 0)))
    (is (= #o777776 (reg cpu 1)))
    (is (= #o777776 (reg cpu 2)))
    (is (= 1 (reg cpu 3)))
    (is (= #o777775 (reg cpu 6))))
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o1000 (w #o24 6 2 7 0) 2)          ; MUL R6, #2
    (cycle cpu)
    (is (trapped-p cpu))))

(test div-sets-nd-and-leaves-the-pair-when-it-cannot
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 0) #o777777 (reg cpu 1) #o777771     ; the pair -7
          (reg cpu 2) #o777777 (reg cpu 4) #o777777)
    (load-words cpu #o1000
                (w #o25 0 2 7 0) 2                      ; DIV R0, #2: -3 remainder -1
                (w #o25 2 2 7 3) 2                      ; IDIVU R2, #2: 377777 remainder 1
                (w #o25 4 2 7 1) 2)                     ; IDIV R4, #2: 0 remainder -1
    (dotimes (i 3) (cycle cpu))
    (is (= #o777775 (reg cpu 0)))
    (is (= #o777777 (reg cpu 1)))
    (is (= #o377777 (reg cpu 2)))
    (is (= 1 (reg cpu 3)))
    (is (= 0 (reg cpu 4)))
    (is (= #o777777 (reg cpu 5)))
    (is (= 0 (flag cpu +st-nd+))))
  (loop for (high low word divisor) in `((5 6 ,(w #o25 0 2 7 0) 0)             ; DIV by zero
                                          (1 0 ,(w #o25 0 2 7 0) 1)             ; DIV: 2^18 does not fit
                                          (#o400000 0 ,(w #o25 0 2 7 1) #o777777)) ; IDIV -400000 / -1
        do (let ((cpu (fresh-cpu)))
             (setf (reg cpu 0) high (reg cpu 1) low)
             (load-words cpu #o1000 word divisor)
             (cycle cpu)
             (is (= 1 (flag cpu +st-nd+)) "~O / ~O" high divisor)
             (is (= high (reg cpu 0)))
             (is (= low (reg cpu 1))))))

(test the-boolean-group-complements-the-operand-side
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o777 (reg cpu 2) #o123 (reg cpu 3) 0)
    (load-words cpu #o1000
                (w #o26 1 2 7 4) 7                      ; ANDCM R1, #7
                (w #o26 2 2 7 6) 0                      ; SETCM R2, #0
                (w #o26 3 2 7 3) 0)                     ; EQV R3, #0
    (dotimes (i 3) (cycle cpu))
    (is (= #o770 (reg cpu 1)))
    (is (= #o777777 (reg cpu 2)))
    (is (= #o777777 (reg cpu 3)))))

(test shifts-take-a-signed-count-and-ash-keeps-the-sign
  (loop for (before word count after) in
        `((1        ,(w #o27 1 2 7 0) 3        #o10)        ; LSH left 3
          (#o400000 ,(w #o27 1 2 7 0) #o777775 #o040000)    ; LSH right 3: zeros
          (#o400000 ,(w #o27 1 2 7 0) #o777756 0)           ; LSH right 18: all gone
          (#o400000 ,(w #o27 1 2 7 1) #o777775 #o740000)    ; ASH right 3: sign fill
          (#o400000 ,(w #o27 1 2 7 1) #o777756 #o777777)    ; ASH right 18: all sign
          (#o400001 ,(w #o27 1 2 7 1) 1        #o400002)    ; ASH left keeps the sign
          (#o200000 ,(w #o27 1 2 7 1) 1        0)           ; ASH left loses the bit, no flag
          (1        ,(w #o27 1 2 7 2) #o25     #o10)        ; ROT by 21. is ROT by 3
          (1        ,(w #o27 1 2 7 2) #o777777 #o400000))   ; ROT right 1
        do (let ((cpu (fresh-cpu)))
             (setf (reg cpu 1) before)
             (load-words cpu #o1000 word count)
             (cycle cpu)
             (is (= after (reg cpu 1)) "~O by ~O" before count)
             (is (= (dpb 7 +st-pri+ 0) (st cpu))))))

(test pair-shifts-move-36-bits-and-trap-on-r6
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 0) 0 (reg cpu 1) #o400000
          (reg cpu 2) 0 (reg cpu 3) 1
          (reg cpu 4) #o400000 (reg cpu 5) 0)
    (load-words cpu #o1000
                (w #o27 0 2 7 3) 1                      ; LSHC R0, #1: R1's top bit into R0
                (w #o27 2 2 7 5) #o777777               ; ROTC R2, #-1: R3's low bit to the top of R2
                (w #o27 4 2 7 4) #o777735)              ; ASHC R4, #-35: a negative pair, all sign
    (dotimes (i 3) (cycle cpu))
    (is (= 1 (reg cpu 0)))
    (is (= 0 (reg cpu 1)))
    (is (= #o400000 (reg cpu 2)))
    (is (= 0 (reg cpu 3)))
    (is (= #o777777 (reg cpu 4)))
    (is (= #o777777 (reg cpu 5))))
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o1000
                (w #o27 6 2 7 0) 1                      ; LSH R6, #1: legal
                (w #o27 6 2 7 3) 1)                     ; LSHC R6, #1: no R7
    (dotimes (i 2) (cycle cpu))
    (is (trapped-p cpu))))

;;; Test, skip and jump, opcodes 30-37. SKIP was tested with the loop.

(test cam-compares-as-signed-and-camu-as-unsigned-on-the-exact-difference
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o377777)
    (load-words cpu #o1000
                (w #o30 1 2 7 7) #o400000               ; CAIG R1, -400000: skips, though the 18-bit difference is -1
                (w #o10 2 2 7 0) 1                      ; MOVE R2, #1, skipped
                (w #o31 1 2 7 7) #o777777               ; CAIGU R1, 777777: 377777 is below it
                (w #o10 3 2 7 0) 1)                     ; MOVE R3, #1
    (dotimes (i 3) (cycle cpu))
    (is (= 0 (reg cpu 2)))
    (is (= 1 (reg cpu 3)))
    (is (= #o377777 (reg cpu 1)))))

(test the-class-never-short-circuits-its-operand
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 2) #o2000)
    (load-words cpu #o1000
                (w #o30 1 2 2 0)                        ; CAM R1, (R2)+: never skips, still reads
                (w #o10 3 2 7 0) 1)                     ; MOVE R3, #1
    (dotimes (i 2) (cycle cpu))
    (is (= #o2001 (reg cpu 2)))
    (is (= 1 (reg cpu 3)))))

(test tdn-tests-the-masked-bits-and-stores-nothing
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o12)
    (load-words cpu #o1000
                (w #o33 1 2 7 1) 2                      ; TRNE R1, 2: the bit is set, no skip
                (w #o10 2 2 7 0) 1                      ; MOVE R2, #1
                (w #o33 1 2 7 5) 2                      ; TRNN R1, 2: skip
                (w #o10 3 2 7 0) 1)                     ; MOVE R3, #1, skipped
    (dotimes (i 3) (cycle cpu))
    (is (= 1 (reg cpu 2)))
    (is (= 0 (reg cpu 3)))
    (is (= #o12 (reg cpu 1)))))

(test aos-and-sos-step-in-place-and-load-r-unless-7
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 2) #o10 (aref (memory cpu) #o2000) #o777777 (aref (memory cpu) #o2001) 5)
    (load-words cpu #o1000
                (w #o34 7 3 7 1) #o2000                 ; AOSE @#2000: 777777 + 1 = 0, skip, no register
                (w #o10 3 2 7 0) 1                      ; MOVE R3, #1, skipped
                (w #o35 1 3 7 0) #o2001                 ; SOS R1, @#2001: 4, into R1 too
                (w #o34 1 0 2 0))                       ; AOS R1, R2: a register stepped in place
    (dotimes (i 3) (cycle cpu))
    (is (= 0 (aref (memory cpu) #o2000)))
    (is (= 0 (reg cpu 3)))
    (is (= 4 (aref (memory cpu) #o2001)))
    (is (= #o11 (reg cpu 2)))
    (is (= #o11 (reg cpu 1))))
  (let ((cpu (fresh-cpu)))                              ; an immediate has no store
    (setf (reg cpu 1) #o77)
    (load-words cpu #o1000 (w #o34 1 2 7 0) 5)          ; AOS R1, #5
    (cycle cpu)
    (is (trapped-p cpu))
    (is (= #o77 (reg cpu 1)))))

(test aoj-and-soj-take-the-target-before-the-step
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) 2)
    (load-words cpu #o1000
                (w #o37 1 3 7 7) #o1000                 ; SOJG R1, @#1000: 2 -> 1, jump back
                (w #o10 2 2 7 0) 1)                     ; MOVE R2, #1, reached when R1 hits 0
    (dotimes (i 3) (cycle cpu))
    (is (= 0 (reg cpu 1)))
    (is (= 1 (reg cpu 2))))
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o2000)
    (load-words cpu #o1000 (w #o36 1 1 1 4))            ; AOJA R1, (R1): where R1 pointed before the step
    (cycle cpu)
    (is (= #o2000 (pc cpu)))
    (is (= #o2001 (reg cpu 1)))))

;;; Pairs and blocks, opcodes 40-46.

(defun set-pair (cpu n high low) (setf (reg cpu n) high (reg cpu (1+ n)) low))
(defun pair-of (cpu n) (list (reg cpu n) (reg cpu (1+ n))))

(test dmove-and-dmovem-move-two-words-and-step-by-two
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 2) #o2000)
    (load-words cpu #o2000 0 1)                         ; the pair 0,1
    (load-words cpu #o1000
                (w #o40 0 2 2 0)                        ; DMOVE R0, (R2)+
                (w #o41 0 3 7 0) #o3000                 ; DMOVEM R0, @#3000
                (w #o40 4 3 7 1) #o2000)                ; DMOVN R4, @#2000: -1 across the boundary
    (dotimes (i 3) (cycle cpu))
    (is (equal '(0 1) (pair-of cpu 0)))
    (is (= #o2002 (reg cpu 2)))
    (is (= 0 (aref (memory cpu) #o3000)))
    (is (= 1 (aref (memory cpu) #o3001)))
    (is (equal '(#o777777 #o777777) (pair-of cpu 4))))
  (dolist (word (list (w #o40 0 0 6 0)                  ; DMOVE R0, R6: no R7 to pair with
                      (w #o40 0 2 7 0)))                ; DMOVE R0, #5: a pair has no immediate
    (let ((cpu (fresh-cpu)))
      (load-words cpu #o1000 word 5)
      (cycle cpu)
      (is (trapped-p cpu) "~O" word))))

(test blt-copies-ascending-and-fills-on-an-upward-overlap
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o2000 11 12 13 14 15)
    (set-pair cpu 0 #o2000 #o3000)
    (setf (reg cpu 2) #o3003)
    (load-words cpu #o1000 (w #o42 0 1 2 0))            ; BLT R0, (R2): through 3003
    (cycle cpu)
    (is (equal '(11 12 13 14) (loop for a from #o3000 to #o3003 collect (aref (memory cpu) a))))
    (is (= 0 (aref (memory cpu) #o3004)))
    (is (equal '(#o2004 #o3004) (pair-of cpu 0))))
  (let ((cpu (fresh-cpu)))                              ; the ITS fill
    (load-words cpu #o2000 #o77 1 2 3 4 5)
    (set-pair cpu 0 #o2000 #o2001)
    (setf (reg cpu 2) #o2005)
    (load-words cpu #o1000 (w #o42 0 1 2 0))
    (cycle cpu)
    (is (every (lambda (a) (= #o77 (aref (memory cpu) a))) (loop for a from #o2000 to #o2005 collect a))))
  (let ((cpu (fresh-cpu)))                              ; already past the end: nothing moves
    (load-words cpu #o2000 #o77)
    (set-pair cpu 0 #o2000 #o3001)
    (setf (reg cpu 2) #o3000)
    (load-words cpu #o1000 (w #o42 0 1 2 0))
    (cycle cpu)
    (is (= 0 (aref (memory cpu) #o3001)))
    (is (equal '(#o2000 #o3001) (pair-of cpu 0)))))

(test blt-yields-to-an-interrupt-after-a-word-and-resumes
  (let ((cpu (fresh-cpu :st 0)))                        ; PRI 0
    (load-words cpu #o2000 11 12 13)
    (set-pair cpu 0 #o2000 #o3000)
    (setf (reg cpu 2) #o3002)
    (load-words cpu #o1000 (w #o42 0 1 2 0) (halt 0))
    (load-words cpu (level-slot 3) +rti+)
    (setf (irq cpu) (ash 1 3))
    (cycle cpu)                                         ; one word, then the interrupt
    (is (= (level-slot 3) (pc cpu)))
    (is (= #o1000 (aref (memory cpu) (isp cpu))))      ; saved PC is the BLT itself
    (is (equal '(#o2001 #o3001) (pair-of cpu 0)))
    (is (= 11 (aref (memory cpu) #o3000)))
    (setf (irq cpu) 0)
    (cycle cpu)                                         ; RTI
    (cycle cpu)                                         ; the BLT again, from the pair
    (is (equal '(11 12 13) (loop for a from #o3000 to #o3002 collect (aref (memory cpu) a))))
    (is (equal '(#o2003 #o3003) (pair-of cpu 0)))
    (is (= #o1001 (pc cpu)))))

(test bltb-copies-bytes-by-index-across-word-boundaries
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o2000 #o123456)                    ; bytes 123, 456 at indexes 4000, 4001
    (set-pair cpu 0 #o4000 #o6001)                      ; to the low byte of 3000 and on
    (setf (reg cpu 2) #o6002)
    (load-words cpu #o1000 (w #o42 0 1 2 1))            ; BLTB R0, (R2)
    (cycle cpu)
    (is (= #o000123 (aref (memory cpu) #o3000)))
    (is (= #o456000 (aref (memory cpu) #o3001)))
    (is (equal '(#o4002 #o6003) (pair-of cpu 0)))))

(test dadd-and-dsub-write-flags-from-the-36-bit-result-and-skip-on-it
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o2000 0 1)                         ; the pair 0,1
    (set-pair cpu 0 0 #o777777)
    (set-pair cpu 2 #o777777 #o777777)                  ; -1
    (set-pair cpu 4 #o377777 #o777777)                  ; the largest positive
    (load-words cpu #o1000
                (w #o43 0 3 7 0) #o2000                 ; DADD R0: a carry across the boundary, no flag
                (w #o43 2 3 7 0) #o2000                 ; DADD R2: -1 + 1 carries out
                (w #o43 4 3 7 0) #o2000)                ; DADD R4: overflows
    (cycle cpu)
    (is (equal '(1 0) (pair-of cpu 0)))
    (is (= 0 (flag cpu +st-c+)))
    (cycle cpu)
    (is (equal '(0 0) (pair-of cpu 2)))
    (is (= 1 (flag cpu +st-c+)))
    (is (= 0 (flag cpu +st-v+)))
    (cycle cpu)
    (is (equal '(#o400000 0) (pair-of cpu 4)))
    (is (= 1 (flag cpu +st-v+))))
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o2000 0 1)
    (set-pair cpu 0 0 0)
    (load-words cpu #o1000
                (w #o44 0 3 7 2) #o2000                 ; DSUBL R0: 0 - 1, borrow, negative, skip
                (w #o10 3 2 7 0) 1)                     ; MOVE R3, #1, skipped
    (dotimes (i 2) (cycle cpu))
    (is (equal '(#o777777 #o777777) (pair-of cpu 0)))
    (is (= 1 (flag cpu +st-c+)))
    (is (= 0 (reg cpu 3)))))

(test dmul-keeps-the-low-36-bits-and-ddiv-picks-by-aux
  (let ((cpu (fresh-cpu)))
    (load-words cpu #o2000 #o777777 #o777777 0 2 0 0)   ; -1 at 2000, 2 at 2002, 0 at 2004
    (set-pair cpu 0 0 3)
    (set-pair cpu 2 #o777777 #o777771)                  ; -7
    (set-pair cpu 4 #o777777 #o777771)
    (load-words cpu #o1000
                (w #o45 0 3 7 0) #o2000                 ; DMUL R0: 3 x -1
                (w #o46 2 3 7 0) #o2002                 ; DDIV R2: -7 / 2 = -3
                (w #o46 4 3 7 1) #o2002)                ; DMOD R4: -7 % 2 = -1
    (dotimes (i 3) (cycle cpu))
    (is (equal '(#o777777 #o777775) (pair-of cpu 0)))
    (is (equal '(#o777777 #o777775) (pair-of cpu 2)))
    (is (equal '(#o777777 #o777777) (pair-of cpu 4)))
    (is (= 0 (flag cpu +st-nd+))))
  (let ((cpu (fresh-cpu)))                              ; unsigned: the top bit is magnitude
    (load-words cpu #o2002 0 2)
    (set-pair cpu 0 #o777777 #o777777)
    (load-words cpu #o1000 (w #o46 0 3 7 2) #o2002)     ; DDIVU R0: 2^36-1 / 2
    (cycle cpu)
    (is (equal '(#o377777 #o777777) (pair-of cpu 0))))
  (loop for (high low opword) in `((5 6 ,#o2004)                 ; by zero
                                    (#o400000 0 ,#o2000))        ; -2^35 / -1
        do (let ((cpu (fresh-cpu)))
             (load-words cpu #o2000 #o777777 #o777777 0 2 0 0)
             (set-pair cpu 0 high low)
             (load-words cpu #o1000 (w #o46 0 3 7 0) opword)
             (cycle cpu)
             (is (= 1 (flag cpu +st-nd+)) "~O,~O" high low)
             (is (equal (list high low) (pair-of cpu 0))))))

;;; Memory twins, opcodes 50-52, and test-and-modify, 60-62.

(test addm-and-subm-write-memory-and-leave-r
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) 1 (reg cpu 2) 3 (reg cpu 4) #o10
          (aref (memory cpu) #o2000) #o777777 (aref (memory cpu) #o2001) 5)
    (load-words cpu #o1000
                (w #o50 1 3 7 1) #o2000                 ; ADDME R1, @#2000: 777777 + 1 = 0, C, skip
                (w #o10 3 2 7 0) 1                      ; MOVE R3, #1, skipped
                (w #o51 2 3 7 0) #o2001                 ; SUBM R2, @#2001: 5 - 3, memory minus R
                (w #o50 1 0 4 0))                       ; ADDM R1, R4: into the second register
    (cycle cpu)
    (is (= 0 (aref (memory cpu) #o2000)))
    (is (= 1 (flag cpu +st-c+)))
    (is (= 1 (reg cpu 1)))
    (dotimes (i 2) (cycle cpu))
    (is (= 0 (reg cpu 3)))
    (is (= 2 (aref (memory cpu) #o2001)))
    (is (= 0 (flag cpu +st-c+)))
    (is (= 3 (reg cpu 2)))
    (cycle cpu)
    (is (= #o11 (reg cpu 4)))
    (is (= 1 (reg cpu 1))))
  (let ((cpu (fresh-cpu)))                              ; no store to an immediate
    (setf (reg cpu 1) 1)
    (load-words cpu #o1000 (w #o50 1 2 7 0) 5)          ; ADDM R1, #5
    (cycle cpu)
    (is (trapped-p cpu))
    (is (= 5 (aref (memory cpu) #o1001)))))

(test boolean-to-memory-complements-the-register-side
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) 7 (reg cpu 2) #o123 (reg cpu 3) 1 (reg cpu 4) 2
          (aref (memory cpu) #o2000) #o777)
    (load-words cpu #o1000
                (w #o52 1 3 7 4) #o2000                 ; ANDCAM R1, @#2000: clear R1's bits
                (w #o52 2 3 7 6) #o2001                 ; SETCAM R2, @#2001: the complement of R2
                (w #o52 3 0 4 1))                       ; IORM R3, R4: set bits in the second register
    (dotimes (i 3) (cycle cpu))
    (is (= #o770 (aref (memory cpu) #o2000)))
    (is (= #o777654 (aref (memory cpu) #o2001)))
    (is (= 3 (reg cpu 4)))
    (is (= 1 (reg cpu 3)))))

(test test-and-modify-skips-on-the-old-bits-then-modifies
  (let ((cpu (fresh-cpu)))
    (setf (reg cpu 1) #o12)
    (load-words cpu #o1000
                (w #o60 1 2 7 5) 2                      ; TRZN R1, 2: set, so skip; clears it
                (w #o10 2 2 7 0) 1                      ; MOVE R2, #1, skipped
                (w #o61 1 2 7 5) 2                      ; TRON R1, 2: clear, no skip; sets it
                (w #o10 3 2 7 0) 1                      ; MOVE R3, #1
                (w #o62 1 2 7 1) 2                      ; TRCE R1, 2: set, no skip; clears it
                (w #o10 4 2 7 0) 1                      ; MOVE R4, #1
                (w #o60 1 2 7 1) 2                      ; TRZE R1, 2: clear, skip: the semaphore
                (w #o10 5 2 7 0) 1)                     ; MOVE R5, #1, skipped
    (cycle cpu)
    (is (= #o10 (reg cpu 1)))
    (dotimes (i 2) (cycle cpu))
    (is (= 0 (reg cpu 2)))
    (is (= #o12 (reg cpu 1)))
    (dotimes (i 2) (cycle cpu))
    (is (= 1 (reg cpu 3)))
    (is (= #o10 (reg cpu 1)))
    (dotimes (i 2) (cycle cpu))
    (is (= 1 (reg cpu 4)))
    (is (= 0 (reg cpu 5)))
    (is (= #o10 (reg cpu 1)))))

(test the-executor-table-agrees-with-the-isa-table
  "Every assigned opcode runs; every unassigned one, and 00, traps by
having no executor. The two tables are maintained by hand and this is
what keeps them one table."
  (dotimes (opcode 64)
    (let ((entry (instruction opcode))
          (executor (aref *executors* opcode)))
      (is (eq (and entry (/= opcode 0) t) (and executor t))
          "opcode ~2,'0O: entry ~A, executor ~A" opcode (and entry t) (and executor t)))))

;;; The I/O page and the device protocol.

(defclass probe (device) ()
  (:documentation "A device whose word 1 reads 1234 and whose level is 4."))
(defmethod device-read ((probe probe) word)
  (if (= word 1) #o1234 (call-next-method)))
(defmethod device-reset ((probe probe))
  (setf (csr probe) 4)
  (call-next-method))

(defun probe-cpu ()
  "A fresh cpu with a probe at block 2, 10040."
  (let ((cpu (fresh-cpu)))
    (install-device cpu (make-instance 'probe :cpu cpu :block 2))
    cpu))

(test the-io-page-is-routed-after-translation-and-an-absent-block-reads-zero
  (let ((cpu (probe-cpu)))
    (load-words cpu #o1000
                (w #o10 1 3 7 0) #o10041                ; MOVE R1, @#10041: the probe's word 1
                (w #o10 2 3 7 0) #o10061                ; MOVE R2, @#10061: no device there
                (w #o11 2 3 7 0) #o10061)               ; MOVEM R2, @#10061: ignored
    (dotimes (i 3) (cycle cpu))
    (is (= #o1234 (reg cpu 1)))
    (is (= 0 (reg cpu 2)))
    (is (= #o1006 (pc cpu))))
  (let ((cpu (probe-cpu)))                              ; a user segment mapped onto the page
    (setf (lbase cpu) #o10000 (llim cpu) #o100 (st cpu) (dpb 1 +st-u+ 0))
    (load-words cpu #o1000 (w #o10 1 3 7 0) #o41)       ; MOVE R1, @#41, user address 41
    (setf (hbase cpu) #o1000 (hlim cpu) #o100)          ; and the code in the high segment
    (setf (pc cpu) #o400000)
    (cycle cpu)
    (is (= #o1234 (reg cpu 1)))))

(test a-device-requests-its-level-only-when-ready-and-enabled
  (let* ((cpu (probe-cpu))
         (probe (aref (devices cpu) 2)))
    (setf (ready probe) t)
    (is (= 0 (irq cpu)))                                ; ready, not enabled
    (write-word cpu #o10040 (logior #o100 4))           ; enable at level 4
    (is (= (ash 1 4) (irq cpu)))
    (write-word cpu #o10040 4)                          ; enable off
    (is (= 0 (irq cpu)))
    (write-word cpu #o10040 (logior #o100 4))
    (setf (ready probe) nil)                            ; taken
    (is (= 0 (irq cpu)))))

(test apr-exposes-the-segments-and-the-fault
  (let ((cpu (fresh-cpu)))
    (write-word cpu #o17762 #o2000)                     ; LBASE
    (write-word cpu #o17763 #o10)                       ; LLIM: ten words
    (write-word cpu #o17765 (logior #o400000 #o100))    ; HLIM 100, protected
    (is (= #o2000 (lbase cpu)))
    (is (= #o100 (hlim cpu)))
    (is (hprot cpu))
    (setf (hbase cpu) #o1000 (st cpu) (dpb 1 +st-u+ 0) (pc cpu) #o400000)
    (load-words cpu #o1000 (w #o10 1 3 7 0) #o20)       ; MOVE R1, @#20: past the limit
    (cycle cpu)
    (is (= #o64 (pc cpu)))                              ; the bounds trap, now in exec mode
    (is (= 2 (read-word cpu #o17760)))                  ; a read fault
    (is (= #o20 (read-word cpu #o17761)))))

(test pi-exposes-the-masks-isp-and-isplim
  (let ((cpu (probe-cpu)))
    (write-word cpu #o17741 #o600)                      ; ISP
    (write-word cpu #o17742 #o500)                      ; ISPLIM
    (write-word cpu #o17740 #o20)                       ; enable level 4 only
    (is (= #o600 (isp cpu)))
    (is (= #o500 (isplim cpu)))
    (is (= #x10 (pi-enable cpu)))
    (write-word cpu #o10040 (logior #o100 4))           ; the probe, enabled at 4
    (setf (ready (aref (devices cpu) 2)) t)
    (is (= (logior #o20 (ash (ash 1 4) 10)) (read-word cpu #o17740)))))

;;; The UART.

(defun list-input (octets)
  "An INPUT function handing out OCTETS in order."
  (lambda () (pop octets)))

(defun uart-cpu (octets)
  "A fresh cpu with the UART at blocks 2 and 3, OCTETS queued on the host
side and the transmitter's output in a string stream, returned second."
  (let* ((cpu (fresh-cpu))
         (output (make-string-output-stream)))
    (make-uart cpu :input (list-input octets) :output output)
    (values cpu output)))

(test uart-receive-end-to-end
  "A kernel waiting at PRI 0 with the receiver enabled at level 4 takes
the interrupt on a host character; the handler reads, takes and stores
it, and the request drops."
  (let ((cpu (uart-cpu '(#o101))))
    (setf (st cpu) 0)                                   ; exec, PRI 0
    (write-word cpu #o10040 (logior #o100 +uart-level+)) ; URCSR: enabled
    (load-words cpu #o1000 (w #o71) (halt 7))           ; WAIT, then HALT 7
    (load-words cpu (level-slot 4) (w #o07 0 3 7 4) #o2000)   ; JUMPA @#2000
    (load-words cpu #o2000
                (w #o10 0 3 7 0) #o10041                ; MOVE R0, @#URBUF
                (w #o11 0 3 7 0) #o10042                ; MOVEM R0, @#URTAKE
                (w #o11 0 3 7 0) #o3000                 ; MOVEM R0, @#3000
                +rti+)
    (is (eq :halted (run cpu :budget 100)))
    (is (= 7 (halt-code cpu)))
    (is (= #o101 (aref (memory cpu) #o3000)))
    (is (= 0 (irq cpu)))
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10040))))
    (is (= #o101 (read-word cpu #o10041)))))            ; still readable, nothing consumed by reading

(test uart-overrun-before-the-take-sets-error-and-loses-the-character
  (let ((cpu (uart-cpu '(#o101 #o102)))
        (count (+ +clock-glance+ 2)))                   ; the receiver asks the host once a glance
    (write-word cpu #o10043 5)                          ; URBAUD: a character every five cycles
    (apply #'load-words cpu #o1000 (make-list count :initial-element +nop+))
    (run cpu :budget count)                             ; nobody takes it
    (is (= 1 (ldb +csr-error+ (read-word cpu #o10040))))
    (is (= #o101 (read-word cpu #o10041)))              ; the first character stands, the second is gone
    (write-word cpu #o10042 0)                          ; the take clears READY and ERROR
    (is (= 0 (ldb (byte 2 16) (read-word cpu #o10040))))))

(test uart-transmit-strips-bit-8-and-ready-returns-after-the-divisor
  (multiple-value-bind (cpu output) (uart-cpu nil)
    (write-word cpu #o10060 (logior #o100 +uart-level+)) ; UXCSR: enabled
    (is (= (ash 1 4) (irq cpu)))                         ; empty and enabled: requesting
    (write-word cpu #o10043 3)                           ; URBAUD 3, in the receiver block, shared
    (write-word cpu #o10061 #o501)                       ; UXBUF: 'A' with bit 8 set
    (is (string= "A" (get-output-stream-string output)))
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10060))))
    (is (= 0 (irq cpu)))
    (load-words cpu #o1000 +nop+ +nop+ +nop+ +nop+)
    (run cpu :budget 2)
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10060))))
    (run cpu :budget 2)
    (is (= 1 (ldb +csr-ready+ (read-word cpu #o10060))))
    (is (= (ash 1 4) (irq cpu)))))

;;; The console key.

(defun key-cpu (octets)
  "A fresh cpu with the console key at block 1 and the UART behind the
key's filter, OCTETS queued on the host side; the key is returned second."
  (let* ((cpu (fresh-cpu))
         (key (make-console-key cpu)))
    (make-uart cpu :input (key-filter (list-input octets) key))
    (values cpu key)))

(test console-key-resets-at-level-7-disabled-and-up
  (let ((cpu (key-cpu nil)))
    (is (= +key-level+ (read-word cpu #o10020)))        ; KYCSR: level 7, not enabled, not READY
    (is (= 0 (irq cpu)))))

(test console-key-requests-level-7-only-when-enabled-and-the-take-drops-it
  (multiple-value-bind (cpu key) (key-cpu nil)
    (press-key key)
    (is (= 1 (ldb +csr-ready+ (read-word cpu #o10020))))
    (is (= 0 (irq cpu)))                                ; pressed, but not enabled
    (write-word cpu #o10020 (logior #o100 +key-level+)) ; KYCSR: enabled
    (is (= (ash 1 7) (irq cpu)))
    (press-key key)                                     ; a second press is the same press
    (write-word cpu #o10021 0)                          ; KYTAKE
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10020))))
    (is (= 0 (irq cpu)))))

(test console-key-filter-takes-control-z-out-of-the-uart-input
  (multiple-value-bind (cpu key) (key-cpu (list #o101 +key-code+ +key-code+ #o102))
    (declare (ignore cpu))
    (let ((rx (aref (devices (device-cpu key)) 2)))
      (device-poll rx)
      (is (= #o101 (buffer rx)))
      (is (= 0 (ldb +csr-ready+ (csr key))))            ; not yet: the A was all that was asked for
      (write-word (device-cpu key) #o10042 0)           ; URTAKE
      (device-poll rx)
      (is (= #o102 (buffer rx)))                        ; the two ^Zs never reach the UART
      (is (= 1 (ldb +csr-ready+ (csr key)))))))

(test console-key-wakes-a-halted-machine-into-slot-56
  "HALT is a dead stop to everything but level 7. With the key and level 7
enabled, a ^Z on the console enters the level-7 slot with the HALT's PC
and the old ST in the frame; the handler's take and RTI resume after it."
  (let ((cpu (key-cpu (list +key-code+))))
    (setf (st cpu) 0 (isp cpu) #o600 (isplim cpu) #o500)
    (write-word cpu #o17740 (ash 1 7))                  ; PI: level 7 enabled
    (write-word cpu #o10020 (logior #o100 +key-level+)) ; KYCSR: enabled
    (load-words cpu #o1000 (halt 5) (halt 6))
    (load-words cpu (level-slot 7) (w #o07 0 3 7 4) #o2000)   ; JUMPA @#2000
    (load-words cpu #o2000
                (w #o11 0 3 7 0) #o10021                ; MOVEM R0, @#KYTAKE
                +rti+)
    (setf (pc cpu) #o1000 (state cpu) :running)
    (cycle cpu)                                         ; the HALT, before the key is polled
    (is (eq :halted (state cpu)))
    (is (= 5 (halt-code cpu)))
    (is (eq :halted (run cpu :budget 100)))             ; polled, woken, taken, resumed into HALT 6
    (is (= 6 (halt-code cpu)))
    (is (= #o600 (isp cpu)))                            ; the frame is gone
    (is (= 0 (irq cpu)))))

(test console-key-is-held-off-only-at-pri-7
  (multiple-value-bind (cpu key) (key-cpu nil)
    (write-word cpu #o17740 (ash 1 7))
    (write-word cpu #o10020 (logior #o100 +key-level+))
    (press-key key)
    (setf (st cpu) (dpb 6 +st-pri+ 0))
    (is (= 7 (pending-level cpu)))
    (setf (st cpu) (dpb 7 +st-pri+ 0))
    (is (null (pending-level cpu)))))

;;; The clock.

(defun clock-cpu (&key interval)
  "A fresh cpu with the clock at block 5, on a host time the test moves:
the second value sets it, in ticks. With INTERVAL the clock counts
instructions instead."
  (let* ((cpu (fresh-cpu))
         (time 0)
         (clock (make-clock cpu :interval interval :now (lambda () time))))
    (values cpu
            (lambda (ticks) (setf time (* ticks (/ internal-time-units-per-second +clock-hz+))))
            clock)))

(test clock-resets-at-level-6-disabled-and-quiet
  (let ((cpu (clock-cpu)))
    (is (= +clock-level+ (read-word cpu #o10120)))      ; CKCSR: level 6, not enabled, not READY
    (is (= 0 (irq cpu)))))

(test clock-ticks-on-host-time-and-a-tick-untaken-is-the-same-tick
  "READY comes with the first sixtieth of a second and requests level 6
only once enabled. Ten ticks later it is still one tick: the take drops
it, and nothing more is owed until the host's time moves again."
  (multiple-value-bind (cpu at) (clock-cpu)
    (poll-devices cpu)
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10120))))
    (funcall at 1)
    (poll-devices cpu)
    (is (= 1 (ldb +csr-ready+ (read-word cpu #o10120))))
    (is (= 0 (irq cpu)))                                ; ticked, but not enabled
    (write-word cpu #o10120 (logior #o100 +clock-level+)) ; CKCSR: enabled
    (is (= (ash 1 6) (irq cpu)))
    (funcall at 10)
    (poll-devices cpu)
    (write-word cpu #o10121 0)                          ; CKTAKE
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10120))))
    (is (= 0 (irq cpu)))
    (poll-devices cpu)
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10120)))) ; no burst
    (funcall at 11)
    (poll-devices cpu)
    (is (= 1 (ldb +csr-ready+ (read-word cpu #o10120))))))

(test clock-with-an-interval-counts-instructions-and-ticks-at-once-for-a-wait
  "Every 100 instructions, whatever the host's time says; a waiting
processor executes nothing, so its tick comes at the next poll."
  (multiple-value-bind (cpu at) (clock-cpu :interval 100)
    (flet ((ready-at (count)
             (setf (icount cpu) count)
             (poll-devices cpu)
             (prog1 (ldb +csr-ready+ (read-word cpu #o10120))
               (write-word cpu #o10121 0))))
      (funcall at 50)
      (is (= 0 (ready-at 99)))
      (is (= 1 (ready-at 100)))
      (is (= 0 (ready-at 199)))
      (is (= 1 (ready-at 200)))
      (setf (state cpu) :waiting)
      (is (= 1 (ready-at 201))))))

(test clock-wakes-a-waiting-machine-into-slot-54
  "A kernel waiting at PRI 0 with the clock enabled takes the tick through
level 6; the handler's take and RTI resume after the WAIT."
  (let ((cpu (clock-cpu :interval 1000)))
    (setf (st cpu) 0 (isp cpu) #o600 (isplim cpu) #o500)
    (write-word cpu #o10120 (logior #o100 +clock-level+)) ; CKCSR: enabled
    (load-words cpu #o1000 (w #o71) (halt 7))           ; WAIT, then HALT 7
    (load-words cpu (level-slot 6) (w #o07 0 3 7 4) #o2000)   ; JUMPA @#2000
    (load-words cpu #o2000
                (w #o11 0 3 7 0) #o10121                ; MOVEM R0, @#CKTAKE
                +rti+)
    (is (eq :halted (run cpu :budget 100)))
    (is (= 7 (halt-code cpu)))
    (is (= #o600 (isp cpu)))
    (is (= 0 (irq cpu)))))

;;; The whole line: the source file assembled, written in the dense
;;; layout, read back, loaded at 0, run from reset, out of the UART.

(defun read-octets (path)
  (with-open-file (file path :element-type '(unsigned-byte 8))
    (let ((buffer (make-array (file-length file) :element-type '(unsigned-byte 8))))
      (read-sequence buffer file)
      buffer)))

(test hello-world-from-the-source-file-through-the-uart
  (let ((assembly (assemble-file (asdf:system-relative-pathname :j18 "rom/hello.s")))
        (output (make-string-output-stream)))
    (is (null (assembly-errors assembly)))
    (uiop:with-temporary-file (:pathname path :element-type '(unsigned-byte 8))
      (let ((origin (write-image assembly path))
            (cpu (cpu-reset (make-instance 'j18-cpu))))
        (make-uart cpu :output output)
        (is (= 0 origin))
        (is (= 20 (load-image cpu (read-octets path) :address origin)))
        (is (eq :halted (run cpu :budget 10000)))
        (is (string= (format nil "Hellorld!~%") (get-output-stream-string output)))))
    (let ((listing (with-output-to-string (s) (write-listing assembly s))))
      (is (search "000000  101270 000030" listing))
      (is (search "000013  010000" listing)))))

;;; The disk controller.

(defun disk-medium (blocks)
  "BLOCKS blocks in the dense layout, word i of block b holding b*10000+i."
  (pack-words (loop for b below blocks
                    append (loop for i below +block-words+ collect (logand #o777777 (+ (* b #o10000) i))))))

(defun disk-cpu (&key (blocks 3) (latency 0) read-only path (octets (and blocks (disk-medium blocks))))
  (let* ((cpu (fresh-cpu))
         (disk (make-disk cpu :octets octets :latency latency :read-only read-only :path path)))
    (values cpu disk)))

(defun disk-command (cpu command block address count)
  (write-word cpu #o10102 block)
  (write-word cpu #o10104 address)
  (write-word cpu #o10105 count)
  (write-word cpu #o10101 command))

(defun settle (cpu &optional (polls 1))
  (loop repeat polls do (incf (icount cpu) 1000) (poll-devices cpu)))

(test disk-resets-idle-at-level-5-and-says-what-it-holds
  (let ((cpu (disk-cpu)))
    (is (= (logior (ash 1 17) (ash 1 15) +disk-level+) (read-word cpu #o10100)))   ; READY, PRESENT, level 5
    (is (= 3 (read-word cpu #o10107)))                                               ; DKSIZE
    (is (= 0 (read-word cpu #o10101))))                                              ; DKCMD reads 0
  (let ((cpu (disk-cpu :blocks nil)))
    (is (= (logior (ash 1 17) +disk-level+) (read-word cpu #o10100)))               ; no PRESENT
    (is (= 0 (read-word cpu #o10107)))))

(test disk-read-moves-the-block-when-ready-returns
  "READY drops for the latency and the words arrive with it; a short read
takes the start of the block, and the registers stay as written."
  (let ((cpu (disk-cpu :latency 50)))
    (disk-command cpu 1 2 #o40000 #o10)
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10100))))
    (is (= 0 (aref (memory cpu) #o40000)))                    ; not yet
    (settle cpu)
    (is (= 1 (ldb +csr-ready+ (read-word cpu #o10100))))
    (is (= 0 (ldb +csr-error+ (read-word cpu #o10100))))
    (is (equal (loop for i below #o10 collect (+ #o20000 i))
               (coerce (subseq (memory cpu) #o40000 #o40010) 'list)))
    (is (= 0 (aref (memory cpu) #o40010)))                    ; past the count, untouched
    (is (equal '(2 #o40000 #o10) (list (read-word cpu #o10102) (read-word cpu #o10104) (read-word cpu #o10105))))))

(test disk-write-zero-fills-the-block-and-reads-back
  (let ((cpu (disk-cpu)))
    (loop for i below 4 do (setf (aref (memory cpu) (+ #o40000 i)) (+ #o777000 i)))
    (disk-command cpu 2 1 #o40000 4)
    (disk-command cpu 1 1 #o50000 #o4000)
    (is (equal (list #o777000 #o777001 #o777002 #o777003 0 0)
               (coerce (subseq (memory cpu) #o50000 #o50006) 'list)))
    (is (= 0 (aref (memory cpu) #o53777)))
    (disk-command cpu 1 2 #o50000 1)                          ; block 2 untouched
    (is (= #o20000 (aref (memory cpu) #o50000)))))

(test rom-banks-ignore-stores-and-ram-takes-them
  "A MOVEM into either ROM bank leaves the loaded word and does not trap;
the same store into RAM lands. A disk read across the top of the high bank
drops the ROM words and delivers the rest without an error. With :rom nil
the banks are RAM."
  (let ((cpu (cpu-reset (make-instance 'j18-cpu)))
        (asm (assemble-string (format nil "	.ORG 40000~%	MOVEM R0,@#7777~%	MOVEM R0,@#20000~%	MOVEM R0,@#30000~%	HALT 0~%"))))
    (is (null (assembly-errors asm)))
    (replace (memory cpu) (assembly-words asm) :start1 #o40000)
    (setf (aref (memory cpu) #o7777) #o111
          (aref (memory cpu) #o20000) #o222
          (reg cpu 0) #o525252
          (pc cpu) #o40000)
    (is (eq :halted (run cpu :budget 100)))
    (is (= 0 (halt-code cpu)))
    (is (equal (list #o111 #o222 #o525252)
               (list (aref (memory cpu) #o7777) (aref (memory cpu) #o20000) (aref (memory cpu) #o30000)))))
  (let ((cpu (cpu-reset (make-instance 'j18-cpu))))
    (make-disk cpu :octets (disk-medium 2))
    (disk-command cpu 1 1 #o27776 4)                          ; 27776-27777 ROM, 30000-30001 RAM
    (settle cpu)
    (is (= 0 (ldb +csr-error+ (read-word cpu #o10100))))
    (is (equal (list 0 0 #o10002 #o10003)
               (coerce (subseq (memory cpu) #o27776 #o30002) 'list))))
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :rom nil))))
    (write-word cpu #o100 #o525252)
    (is (= #o525252 (read-word cpu #o100)))))

(test disk-errors-say-why-and-the-next-command-clears-them
  (flet ((err (cpu) (list (ldb +csr-error+ (read-word cpu #o10100)) (read-word cpu #o10106))))
    (let ((cpu (disk-cpu :blocks nil)))
      (disk-command cpu 1 0 #o40000 1)
      (is (equal '(1 1) (err cpu))))                          ; no medium
    (let ((cpu (disk-cpu)))
      (disk-command cpu 1 3 #o40000 1)
      (is (equal '(1 2) (err cpu)))                           ; out of range
      (disk-command cpu 1 0 #o40000 0)
      (is (equal '(1 3) (err cpu)))                           ; bad count
      (disk-command cpu 1 0 #o40000 #o4001)
      (is (equal '(1 3) (err cpu)))
      (disk-command cpu 1 0 (- (memtop cpu) 2) 4)
      (is (equal '(1 7) (err cpu)))                           ; DMA past MEMTOP
      (disk-command cpu 1 0 #o40000 1)
      (is (equal '(0 0) (err cpu))))                          ; cleared by the next command
    (let ((cpu (disk-cpu :read-only t)))
      (disk-command cpu 2 0 #o40000 1)
      (is (equal '(1 6) (err cpu))))))                        ; write-protected

(test disk-ignores-a-command-while-busy-and-interrupts-when-done
  (let ((cpu (disk-cpu :latency 50)))
    (write-word cpu #o10100 (logior #o100 +disk-level+))      ; enabled
    (is (= (ash 1 5) (irq cpu)))                              ; idle and enabled: READY requests
    (disk-command cpu 1 0 #o40000 1)
    (is (= 0 (irq cpu)))
    (disk-command cpu 1 2 #o40000 1)                          ; busy: ignored, though the registers take it
    (settle cpu)
    (is (= 0 (aref (memory cpu) #o40000)))                    ; block 0's word 0, not block 2's
    (is (= (ash 1 5) (irq cpu)))))

(test disk-write-goes-through-to-the-image-file
  (uiop:with-temporary-file (:pathname path :element-type '(unsigned-byte 8))
    (with-open-file (out path :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
      (write-sequence (disk-medium 2) out))
    (let ((cpu (disk-cpu :blocks nil :octets nil :path path)))
      (is (= 2 (read-word cpu #o10107)))
      (setf (aref (memory cpu) #o40000) #o123456)
      (disk-command cpu 2 1 #o40000 1)
      (is (= 0 (read-word cpu #o10106))))
    (let ((words (unpack-octets (read-octets path))))
      (is (= (* 2 +block-words+) (length words)))
      (is (= #o123456 (aref words +block-words+)))
      (is (= 0 (aref words (1+ +block-words+))))
      (is (= 1 (aref words 1))))))

;;; The network interface.

(defun net-cpu (&key (address +net-address+) (latency 0))
  "A machine with the interface, the net, and a function giving the frames sent so far."
  (let* ((cpu (fresh-cpu))
         (sent '())
         (net (make-net cpu :address address :latency latency
                            :output (lambda (frame) (push (coerce frame 'list) sent)))))
    (values cpu net (lambda () (reverse sent)))))

(defun put-frame (cpu address octets)
  "OCTETS into the buffer at ADDRESS, two to a word and the first in the left half."
  (loop for (left right) on octets by #'cddr
        for a from address
        do (setf (aref (memory cpu) a) (logior (ash left 9) (or right 0)))))

(defun give (cpu ring index buffer count)
  (setf (aref (memory cpu) (+ ring (* 2 index))) buffer
        (aref (memory cpu) (+ ring (* 2 index) 1)) count))

(defun count-word (cpu ring index)
  (aref (memory cpu) (+ ring (* 2 index) 1)))

(defun tx-ring (cpu base length)
  (write-word cpu #o10222 base)
  (write-word cpu #o10223 length))

(defun octets-from (start count)
  (loop for i from start below (+ start count) collect (logand i #xff)))

(defconstant +done+ (ash 1 17))
(defconstant +fail+ (ash 1 16))

(test net-resets-off-at-level-3
  "The receiver is not ready and the transmitter is idle; both rings are
empty, so nothing is received or sent until a driver sets them up."
  (let ((cpu (net-cpu)))
    (is (= +net-level+ (read-word cpu #o10200)))                        ; NRCSR: no READY, no accept bits
    (is (= (logior (ash 1 17) +net-level+) (read-word cpu #o10220)))    ; NXCSR: READY
    (is (= 3 +net-level+))
    (loop for a in '(#o10201 #o10202 #o10203 #o10204 #o10205 #o10206 #o10212   ; NRTAKE to NRMISS, NRBAD
                     #o10221 #o10222 #o10223 #o10224 #o10225)                  ; NXGO to NXERR
          do (is (= 0 (read-word cpu a))))
    (is (= 0 (irq cpu)))))

(test net-station-address-is-three-words-in-frame-form
  (let ((cpu (net-cpu :address #(#x02 #xab #x00 #xff #x12 #x34))))
    (is (equal '(#o002253 #o000377 #o022064)
               (loop for a from #o10207 to #o10211 collect (read-word cpu a))))
    (write-word cpu #o10207 #o777777)                         ; an octet has no bit 8
    (write-word cpu #o10211 #o001002)
    (is (equal '(#o377377 #o000377 #o001002)
               (loop for a from #o10207 to #o10211 collect (read-word cpu a))))
    (write-word cpu #o17760 #o400)                            ; reset: the device's own again
    (is (equal '(#o002253 #o000377 #o022064)
               (loop for a from #o10207 to #o10211 collect (read-word cpu a))))))

(test net-csr-takes-the-enable-the-level-and-the-accept-bits
  (let ((cpu (net-cpu)))
    (write-word cpu #o10200 #o777777)
    (is (= #o1707 (read-word cpu #o10200)))                   ; 9-7 accept, 6 enable, 2-0 level; not READY, not ERROR
    (write-word cpu #o10200 #o403)
    (is (= #o403 (read-word cpu #o10200)))                    ; every group alone, level 3
    (write-word cpu #o10220 #o777777)
    (is (= (logior (ash 1 17) #o107) (read-word cpu #o10220)))  ; the transmitter has no accept bits
    (write-word cpu #o17760 #o400)
    (is (= +net-level+ (read-word cpu #o10200)))
    (is (= (logior (ash 1 17) +net-level+) (read-word cpu #o10220)))))

(test net-ring-registers-hold-a-base-and-a-length
  "The position, the error word and the counts are the device's to write."
  (let ((cpu (net-cpu)))
    (write-word cpu #o10202 #o40000) (write-word cpu #o10203 #o20)
    (write-word cpu #o10222 #o41000) (write-word cpu #o10223 #o4)
    (is (equal '(#o40000 #o20) (list (read-word cpu #o10202) (read-word cpu #o10203))))
    (is (equal '(#o41000 #o4) (list (read-word cpu #o10222) (read-word cpu #o10223))))
    (loop for a in '(#o10204 #o10205 #o10206 #o10212 #o10224 #o10225)
          do (write-word cpu a #o123)
             (is (= 0 (read-word cpu a))))
    (loop for a in '(#o10201 #o10221 #o10213 #o10217 #o10226 #o10237)   ; the go words and the unused ones
          do (write-word cpu a #o123)
             (is (= 0 (read-word cpu a))))
    (write-word cpu #o17760 #o400)
    (is (equal '(0 0 0 0) (list (read-word cpu #o10202) (read-word cpu #o10203)
                                (read-word cpu #o10222) (read-word cpu #o10223))))))

(test net-halves-request-level-3-and-take-drops-the-receiver
  (let* ((cpu (net-cpu))
         (rx (aref (devices cpu) +net-block+)))
    (write-word cpu #o10220 (logior #o100 +net-level+))       ; the transmitter idle and enabled
    (is (= (ash 1 3) (irq cpu)))
    (write-word cpu #o10220 +net-level+)
    (is (= 0 (irq cpu)))
    (write-word cpu #o10200 (logior #o100 +net-level+))       ; the receiver enabled, nothing waiting
    (is (= 0 (irq cpu)))
    (setf (ready rx) t)                                       ; as a finished frame will
    (is (= (ash 1 3) (irq cpu)))
    (is (= 1 (ldb +csr-ready+ (read-word cpu #o10200))))
    (write-word cpu #o10201 0)                                ; NRTAKE, whatever is written
    (is (= 0 (irq cpu)))
    (is (= (logior #o100 +net-level+) (read-word cpu #o10200)))))

(test net-sends-a-frame-and-marks-its-descriptor-done
  "Bit 8 of a byte is not part of the octet. The device stops at the next
descriptor, which is empty, and stays ready."
  (multiple-value-bind (cpu net sent) (net-cpu)
    (declare (ignore net))
    (let ((frame (octets-from 1 60)))
      (put-frame cpu #o41000 frame)
      (setf (aref (memory cpu) #o41000) (logior #o400400 (aref (memory cpu) #o41000)))
      (tx-ring cpu #o40000 2)
      (give cpu #o40000 0 #o41000 60)
      (write-word cpu #o10221 1)                              ; NXGO
      (is (equal (list frame) (funcall sent)))
      (is (= (logior +done+ 60) (count-word cpu #o40000 0)))
      (is (= #o41000 (aref (memory cpu) #o40000)))            ; the buffer word as given
      (is (= 1 (read-word cpu #o10224)))                      ; NXPOS
      (is (= (logior (ash 1 17) +net-level+) (read-word cpu #o10220)))
      (is (= 0 (read-word cpu #o10221))))))                   ; NXGO reads 0

(test net-pads-a-short-frame-with-zeros
  (multiple-value-bind (cpu net sent) (net-cpu)
    (declare (ignore net))
    (put-frame cpu #o41000 (octets-from 1 21))                ; an odd count: the last word is half used
    (setf (aref (memory cpu) #o41012) (logior #o123 (aref (memory cpu) #o41012)))   ; the half past the end
    (tx-ring cpu #o40000 1)
    (give cpu #o40000 0 #o41000 21)
    (write-word cpu #o10221 1)
    (is (equal (list (append (octets-from 1 21) (make-list 39 :initial-element 0))) (funcall sent)))
    (is (= (logior +done+ 21) (count-word cpu #o40000 0)))))

(test net-sends-until-a-descriptor-is-not-given-and-goes-round-the-ring
  (multiple-value-bind (cpu net sent) (net-cpu)
    (declare (ignore net))
    (loop for i from 0 below 3
          do (put-frame cpu (+ #o41000 (* i #o100)) (octets-from (* i 10) 60)))
    (tx-ring cpu #o40000 3)
    (give cpu #o40000 0 #o41000 60)
    (give cpu #o40000 1 #o41100 60)
    (write-word cpu #o10221 1)
    (is (equal (list (octets-from 0 60) (octets-from 10 60)) (funcall sent)))
    (is (= 2 (read-word cpu #o10224)))
    (write-word cpu #o10221 1)                                ; nothing given: nothing more
    (is (= 2 (length (funcall sent))))
    (give cpu #o40000 2 #o41200 60)
    (give cpu #o40000 0 #o41000 60)                           ; taken back and given again
    (write-word cpu #o10221 1)
    (is (equal (list (octets-from 20 60) (octets-from 0 60)) (cddr (funcall sent))))
    (is (= 1 (read-word cpu #o10224)))                        ; stopped at 1, which is done
    (loop for i from 0 below 3 do (give cpu #o40000 i (+ #o41000 (* i #o100)) 60))
    (write-word cpu #o10221 1)                                ; a full ring is sent once round
    (is (= 7 (length (funcall sent))))
    (is (= 1 (read-word cpu #o10224)))))

(test net-refuses-a-count-that-is-no-frame-and-goes-on
  "Under a header or over the most a frame may be: done and failed,
nothing sent, and the next descriptor is looked at."
  (multiple-value-bind (cpu net sent) (net-cpu)
    (declare (ignore net))
    (put-frame cpu #o41000 (octets-from 0 60))
    (tx-ring cpu #o40000 4)
    (give cpu #o40000 0 #o41000 13)
    (give cpu #o40000 1 #o41000 1515)
    (give cpu #o40000 2 #o41000 14)
    (give cpu #o40000 3 #o41000 1514)
    (write-word cpu #o10221 1)
    (is (= (logior +done+ +fail+ 13) (count-word cpu #o40000 0)))
    (is (= (logior +done+ +fail+ 1515) (count-word cpu #o40000 1)))
    (is (= (logior +done+ 14) (count-word cpu #o40000 2)))
    (is (= (logior +done+ 1514) (count-word cpu #o40000 3)))
    (is (equal '(60 1514) (mapcar #'length (funcall sent))))
    (is (= 0 (ldb +csr-error+ (read-word cpu #o10220))))))    ; a bad frame is not the device's error

(test net-transmitter-stops-on-a-ring-or-a-buffer-past-memtop
  "ERROR and the error word say which. The descriptor is left as it was,
and the device does nothing more until a base is written."
  (multiple-value-bind (cpu net sent) (net-cpu)
    (declare (ignore net))
    (let ((top (memtop cpu)))
      (write-word cpu #o10222 (- top 2))                      ; two descriptors do not fit
      (write-word cpu #o10223 2)
      (write-word cpu #o10221 1)
      (is (= (logior (ash 1 17) (ash 1 16) +net-level+) (read-word cpu #o10220)))
      (is (= 1 (read-word cpu #o10225)))
      (tx-ring cpu #o40000 2)                                 ; a base clears it
      (is (= (logior (ash 1 17) +net-level+) (read-word cpu #o10220)))
      (is (= 0 (read-word cpu #o10225)))
      (put-frame cpu #o41000 (octets-from 0 60))
      (give cpu #o40000 0 #o41000 60)
      (give cpu #o40000 1 (- top 28) 60)                      ; thirty words from here pass the top
      (write-word cpu #o10221 1)
      (is (= 1 (length (funcall sent))))                      ; the first went
      (is (= 1 (ldb +csr-error+ (read-word cpu #o10220))))
      (is (= 2 (read-word cpu #o10225)))
      (is (= 60 (count-word cpu #o40000 1)))                  ; as it was
      (is (= 1 (read-word cpu #o10224)))
      (give cpu #o40000 1 #o41000 60)                         ; mended, but not yet cleared
      (write-word cpu #o10221 1)
      (is (= 1 (length (funcall sent))))
      (write-word cpu #o10222 #o40000)                        ; cleared, and the position is 0 again
      (is (= 0 (read-word cpu #o10224)))
      (give cpu #o40000 0 #o41000 60)
      (write-word cpu #o10221 1)
      (is (= 3 (length (funcall sent)))))))

(test net-transmitter-is-busy-for-a-frame-s-time-and-looks-again-when-told
  "READY is clear while a frame goes and its return requests the level.
A frame given with NXGO while the device is sending is not left behind."
  (multiple-value-bind (cpu net sent) (net-cpu :latency 50)
    (declare (ignore net))
    (put-frame cpu #o41000 (octets-from 0 60))
    (put-frame cpu #o41100 (octets-from 10 60))
    (tx-ring cpu #o40000 2)
    (write-word cpu #o10220 (logior #o100 +net-level+))       ; enabled
    (is (= (ash 1 3) (irq cpu)))
    (give cpu #o40000 0 #o41000 60)
    (write-word cpu #o10221 1)
    (is (= 0 (irq cpu)))                                      ; busy
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10220))))
    (is (null (funcall sent)))
    (is (= 60 (count-word cpu #o40000 0)))                    ; not done until it has gone
    (give cpu #o40000 1 #o41100 60)
    (write-word cpu #o10221 1)                                ; while it is sending
    (settle cpu)
    (is (equal (list (octets-from 0 60)) (funcall sent)))
    (is (= (logior +done+ 60) (count-word cpu #o40000 0)))
    (is (= 0 (irq cpu)))                                      ; and on to the second
    (settle cpu)
    (is (equal (list (octets-from 0 60) (octets-from 10 60)) (funcall sent)))
    (is (= (ash 1 3) (irq cpu)))
    (is (= 0 (read-word cpu #o10224)))))

;;; Receiving. The station in these tests is +net-address+, 02 4A 31 38 00 01.

(defun rx-ring (cpu base length)
  (write-word cpu #o10202 base)
  (write-word cpu #o10203 length))

(defun frame-to (destination &optional (length 60))
  "A frame of LENGTH octets to DESTINATION, six octets, the rest counting up from 6."
  (concatenate 'list destination (octets-from 6 (- length 6))))

(defun arrive (cpu octets &rest keys)
  (apply #'receive-frame (aref (devices cpu) +net-block+) (coerce octets 'vector) keys))

(defun frame-words (octets)
  "OCTETS as they lie in a buffer: two to a word, the first in the left half."
  (loop for (left right) on octets by #'cddr
        collect (logior (ash left 9) (or right 0))))

(defun buffer-words (cpu address count)
  (coerce (subseq (memory cpu) address (+ address count)) 'list))

(defparameter +station+ (coerce +net-address+ 'list))
(defparameter +broadcast+ '(#xff #xff #xff #xff #xff #xff))
(defparameter +a-group+ '(#x01 #x00 #x5e #x00 #x00 #x01))
(defparameter +another+ '(#x02 #x4a #x31 #x38 #x00 #x02))

(test net-receives-a-frame-into-the-descriptor-at-the-position
  "The count word takes the frame's length and bit 17. An octet is stored
with bit 8 clear, and an odd frame leaves its last right half zero."
  (let ((cpu (net-cpu))
        (frame (frame-to +station+ 61)))
    (fill (memory cpu) #o777777 :start #o42000 :end #o42100)
    (rx-ring cpu #o40000 2)
    (give cpu #o40000 0 #o42000 1514)
    (give cpu #o40000 1 #o43000 1514)
    (write-word cpu #o10200 (logior #o100 +net-level+))       ; enabled
    (arrive cpu frame)
    (is (= (logior +done+ 61) (count-word cpu #o40000 0)))
    (is (equal (frame-words frame) (buffer-words cpu #o42000 31)))
    (is (= #o777777 (aref (memory cpu) #o42037)))             ; the word after the frame untouched
    (is (= 1 (read-word cpu #o10204)))                        ; NRPOS
    (is (= (logior (ash 1 17) #o100 +net-level+) (read-word cpu #o10200)))
    (is (= (ash 1 3) (irq cpu)))
    (write-word cpu #o10201 0)                                ; NRTAKE
    (is (= 0 (irq cpu)))
    (arrive cpu (frame-to +station+ 60))
    (is (= (logior +done+ 60) (count-word cpu #o40000 1)))
    (is (= (ash 1 3) (irq cpu)))                              ; READY again
    (is (= 0 (read-word cpu #o10204)))                        ; and round to the first
    (is (= 0 (read-word cpu #o10206)))))

(test net-accepts-by-the-station-address-and-the-three-bits
  (flet ((taken-p (accept destination)
           (let ((cpu (net-cpu)))
             (rx-ring cpu #o40000 1)
             (give cpu #o40000 0 #o42000 1514)
             (write-word cpu #o10200 (logior accept +net-level+))
             (arrive cpu (frame-to destination))
             (prog1 (= 1 (ldb +csr-ready+ (read-word cpu #o10200)))
               (is (= 0 (read-word cpu #o10206)))             ; a frame passed over is not a miss
               (is (= 0 (read-word cpu #o10212)))))))
    ;;                 station  another  broadcast  a group
    (loop for (accept . expected) in '((#o0000 t nil nil nil)
                                       (#o0200 t nil t   nil)       ; bit 7: broadcast
                                       (#o0400 t nil t   t)         ; bit 8: every group, broadcast being one
                                       (#o1000 t t   t   t))        ; bit 9: everything
          do (is (equal expected
                        (list (taken-p accept +station+) (taken-p accept +another+)
                              (taken-p accept +broadcast+) (taken-p accept +a-group+)))))))

(test net-matches-the-station-address-as-written
  (let ((cpu (net-cpu)))
    (rx-ring cpu #o40000 2)
    (give cpu #o40000 0 #o42000 1514)
    (loop for word in (frame-words +another+)
          for a from #o10207
          do (write-word cpu a word))
    (arrive cpu (frame-to +station+))
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10200))))
    (arrive cpu (frame-to +another+))
    (is (= (logior +done+ 60) (count-word cpu #o40000 0)))))

(test net-receiver-is-off-until-its-ring-has-a-length
  (let ((cpu (net-cpu)))
    (give cpu 0 0 #o42000 1514)                               ; base 0, length 0
    (arrive cpu (frame-to +station+))
    (arrive cpu (frame-to +station+ 10))
    (is (= +net-level+ (read-word cpu #o10200)))
    (is (= 1514 (count-word cpu 0 0)))
    (is (= 0 (read-word cpu #o10206)))
    (is (= 0 (read-word cpu #o10212)))))

(test net-counts-a-frame-with-no-descriptor-given
  (let ((cpu (net-cpu)))
    (rx-ring cpu #o40000 2)
    (arrive cpu (frame-to +station+))                         ; the descriptor is empty
    (is (= 1 (read-word cpu #o10206)))                        ; NRMISS
    (is (= 0 (ldb +csr-ready+ (read-word cpu #o10200))))
    (is (= 0 (read-word cpu #o10204)))                        ; it waits where it was
    (give cpu #o40000 0 #o42000 1514)
    (arrive cpu (frame-to +station+))
    (give cpu #o40000 1 #o43000 1514)
    (arrive cpu (frame-to +station+))
    (arrive cpu (frame-to +station+))                         ; round to the first, which is done
    (is (= 2 (read-word cpu #o10206)))
    (arrive cpu (frame-to +another+))                         ; not ours: not a miss
    (is (= 2 (read-word cpu #o10206)))))

(test net-drops-and-counts-a-frame-that-is-not-one
  "A runt, one over the most a frame may be, and one whose check failed.
None reaches a descriptor, and none is the device's error."
  (let ((cpu (net-cpu)))
    (rx-ring cpu #o40000 1)
    (give cpu #o40000 0 #o42000 1514)
    (arrive cpu (frame-to +station+ 59))
    (is (= 1 (read-word cpu #o10212)))                        ; NRBAD
    (arrive cpu (frame-to +station+ 1515))
    (is (= 2 (read-word cpu #o10212)))
    (arrive cpu (frame-to +station+) :damaged t)
    (is (= 3 (read-word cpu #o10212)))
    (is (= +net-level+ (read-word cpu #o10200)))              ; no READY, no ERROR
    (is (= 1514 (count-word cpu #o40000 0)))
    (arrive cpu (frame-to +station+ 1514))
    (is (= (logior +done+ 1514) (count-word cpu #o40000 0)))
    (is (= 3 (read-word cpu #o10212)))))

(test net-cuts-a-frame-to-the-capacity-given-and-marks-it-failed
  (let ((cpu (net-cpu))
        (frame (frame-to +station+ 100)))
    (fill (memory cpu) #o777777 :start #o42000 :end #o42100)
    (rx-ring cpu #o40000 1)
    (give cpu #o40000 0 #o42000 64)
    (arrive cpu frame)
    (is (= (logior +done+ +fail+ 64) (count-word cpu #o40000 0)))
    (is (equal (frame-words (subseq frame 0 64)) (buffer-words cpu #o42000 32)))
    (is (= #o777777 (aref (memory cpu) #o42040)))             ; nothing past the capacity
    (is (= 1 (ldb +csr-ready+ (read-word cpu #o10200))))
    (is (= 0 (ldb +csr-error+ (read-word cpu #o10200))))))

(test net-receiver-stops-on-a-ring-or-a-buffer-past-memtop
  "ERROR and the error word say which, and READY is set so that the level
is raised. Nothing more is received, or counted, until a base is written."
  (let* ((cpu (net-cpu))
         (top (memtop cpu)))
    (write-word cpu #o10202 (- top 2))                        ; two descriptors do not fit
    (write-word cpu #o10203 2)
    (arrive cpu (frame-to +station+))
    (is (= (logior (ash 1 17) (ash 1 16) +net-level+) (read-word cpu #o10200)))
    (is (= 1 (read-word cpu #o10205)))                        ; NRERR
    (rx-ring cpu #o40000 1)                                   ; a base clears ERROR; READY is NRTAKE's
    (is (= (logior (ash 1 17) +net-level+) (read-word cpu #o10200)))
    (write-word cpu #o10201 0)
    (is (= 0 (read-word cpu #o10205)))
    (give cpu #o40000 0 (- top 28) 60)                        ; thirty words from here pass the top
    (arrive cpu (frame-to +station+))
    (is (= (logior (ash 1 17) (ash 1 16) +net-level+) (read-word cpu #o10200)))
    (is (= 2 (read-word cpu #o10205)))
    (is (= 60 (count-word cpu #o40000 0)))                    ; as it was
    (arrive cpu (frame-to +station+))                         ; stopped: not seen, not counted
    (arrive cpu (frame-to +station+ 10))
    (is (= 0 (read-word cpu #o10206)))
    (is (= 0 (read-word cpu #o10212)))))

(test net-receiver-asks-for-one-frame-at-each-poll
  ;; The counter stands at 0 throughout, which is a glance.
  (let* ((cpu (fresh-cpu))
         (waiting (list (coerce (frame-to +station+) 'vector)
                        (coerce (frame-to +another+) 'vector)
                        (coerce (frame-to +station+ 70) 'vector))))
    (make-net cpu :input (lambda () (pop waiting)))
    (rx-ring cpu #o40000 2)
    (give cpu #o40000 0 #o42000 1514)
    (give cpu #o40000 1 #o43000 1514)
    (poll-devices cpu)
    (is (= (logior +done+ 60) (count-word cpu #o40000 0)))
    (is (= 1514 (count-word cpu #o40000 1)))
    (poll-devices cpu)                                        ; the one for another station
    (is (= 1514 (count-word cpu #o40000 1)))
    (poll-devices cpu)
    (is (= (logior +done+ 70) (count-word cpu #o40000 1)))
    (poll-devices cpu)                                        ; nothing waiting
    (is (= 0 (read-word cpu #o10206)))))

(test net-receive-end-to-end-by-interrupt
  "A kernel waiting at PRI 0 with the receiver enabled at level 3. Its
handler takes first and then walks the ring from its own place, counting
each finished frame and giving the descriptor back. Two frames arrive
before the take and are served in one entry. The third arrives during
the walk, after the take, so READY is raised again: the walk reaches it
anyway, and the second entry finds nothing to do and no frame is missed."
  (let* ((cpu (fresh-cpu :st 0))
         (asm (assemble-string (format nil "~{~A~%~}"
                '("NRTAKE=10201"
                  "NDCNT=1"
                  "LINK=4"                    ; from a descriptor to the address of the next
                  "DESC=3010"                 ; the handler's place in the ring
                  "NGOT=3011"
                  "NOCT=3012"
                  "NENTRY=3013"
                  "CAP=3014"
                  "	.ORG 46"                  ; level 3
                  "	JUMPA HAND"
                  "	.ORG 1000"
                  "LOOP:	WAIT"
                  "	JRST LOOP"
                  "HAND:	PUSH ISP,{R0,R1}"
                  "	MOVEM R0,NRTAKE"          ; take first
                  "	AOS NENTRY"
                  "NEXT:	MOVE R1,DESC"
                  "	SKIPL NDCNT(R1)"          ; done? bit 17 will be set if so
                  "	 JRST OUT"
                  "	MOVE R0,NDCNT(R1)"
                  "	AND R0,#3777"
                  "	ADDM R0,NOCT"
                  "	AOS NGOT"
                  "	MOVE R0,CAP"
                  "	MOVEM R0,NDCNT(R1)"       ; give it back
                  "	MOVE R0,LINK(R1)"
                  "	MOVEM R0,DESC"
                  "	JRST NEXT"
                  "OUT:	POP ISP,{R0,R1,ST,PC}"))))
         (early (list (coerce (frame-to +station+ 60) 'vector)
                      (coerce (frame-to +station+ 70) 'vector)))
         (late (coerce (frame-to +station+ 80) 'vector)))
    (is (null (assembly-errors asm)) "~{~A~%~}" (assembly-error-strings asm))
    (replace (memory cpu) (assembly-words asm) :start1 (assembly-origin asm))
    (make-net cpu :glance 1                                   ; asked at every poll, to time the third
                  :input (lambda ()
                           (cond (early (pop early))
                                 ((and late (= 2 (aref (memory cpu) #o3011)))   ; NGOT: both served
                                  (prog1 late (setf late nil))))))
    (give cpu #o3000 0 #o42000 1514)
    (give cpu #o3000 1 #o43000 1514)
    (load-words cpu #o3004 #o3002 0 #o3000)                   ; the links
    (load-words cpu #o3010 #o3000 0 0 0 1514)                 ; DESC, the three counts, CAP
    (rx-ring cpu #o3000 2)
    (write-word cpu #o10200 (logior #o100 +net-level+))       ; enabled
    (setf (pc cpu) #o1000)
    (is (eq :waiting (run cpu :budget 400)))
    (is (= 3 (aref (memory cpu) #o3011)))                     ; frames
    (is (= (+ 60 70 80) (aref (memory cpu) #o3012)))          ; octets
    (is (= 2 (aref (memory cpu) #o3013)))                     ; entries
    (is (= 1514 (count-word cpu #o3000 0)))                   ; both given back
    (is (= 1514 (count-word cpu #o3000 1)))
    (is (= 0 (read-word cpu #o10206)))                        ; NRMISS
    (is (= 0 (irq cpu)))
    (is (= (logior #o100 +net-level+) (read-word cpu #o10200)))))

(test net-receiver-asks-the-host-once-a-glance-and-at-every-poll-while-waiting
  "A read of the host's interface at every instruction would cost more
than the machine it serves."
  (let* ((cpu (fresh-cpu))
         (asked 0))
    (make-net cpu :input (lambda () (incf asked) nil))
    (loop repeat (* 2 +clock-glance+)                         ; 0 to twice a glance, less one
          do (poll-devices cpu)
             (incf (icount cpu)))
    (is (= 2 asked))
    (setf (state cpu) :waiting)                               ; the counter stands still, off a glance
    (incf (icount cpu) 5)
    (loop repeat 3 do (poll-devices cpu))
    (is (= 5 asked))))
