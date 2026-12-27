(in-package #:j18/tests)

(def-suite driver-tests :in all-tests)
(in-suite driver-tests)

(defun scratch-path (name)
  (merge-pathnames name (uiop:temporary-directory)))

(test j18as-reports-errors-in-file-line-column-form-and-leaves-no-image
  "An error line is FILE:LINE:COLUMN: MESSAGE, the status is 1, and a
stale image of the output name is removed."
  (let ((source (scratch-path "bad.s"))
        (image  (scratch-path "bad.img")))
    (with-open-file (out source :direction :output :if-exists :supersede)
      (format out "        MOVE    R1,~%        HALT    0~%"))
    (with-open-file (out image :direction :output :if-exists :supersede) (write-line "stale" out))
    (let* ((stderr (make-string-output-stream))
           (status (let ((*error-output* stderr))
                     (j18/as:main (list (namestring source) "-o" (namestring image)))))
           (lines (uiop:split-string (get-output-stream-string stderr) :separator '(#\Newline))))
      (is (= 1 status))
      (is (uiop:string-prefix-p (format nil "~A:1:" (namestring source)) (first lines)))
      (is (null (probe-file image))))))

(test j18as-writes-the-image-and-symbol-file
  "hello.s through the driver yields the hand-packed image byte for byte;
the symbol file leads with origin and entry and lists symbols by value."
  (let ((image   (scratch-path "hello-driver.img"))
        (symbols (scratch-path "hello-driver.sym")))
    (let ((status (let ((*standard-output* (make-broadcast-stream)))
                    (j18/as:main (list "rom/hello.s" "-o" (namestring image) "-s" (namestring symbols))))))
      (is (= 0 status))
      (is (equalp (read-octets "rom/hello.img") (read-octets image)))
      (is (equal '(".ORIGIN 000000" ".ENTRY  000000" "LOOP    000002" "POLL    000005"
                   "DONE    000013" "STR     000014" "UXCSR   010060" "UXBUF   010061"
                   "PI      017740" "APR     017760")
                 (remove "" (uiop:read-file-lines symbols) :test #'string=))))))

(test j18as-writes-a-program-image-when-asked-and-its-marks-stay-out-of-the-symbols
  (let ((source  (scratch-path "program.s"))
        (image   (scratch-path "program.img"))
        (symbols (scratch-path "program.sym")))
    (with-open-file (out source :direction :output :if-exists :supersede)
      (format out "T: MOVE R0,D~%.DATA~%D: .WORD 7~%.BSS~%.BLKW 2~%"))
    (flet ((run (&rest switches)
             (let ((*standard-output* (make-broadcast-stream))
                   (*error-output* (make-broadcast-stream)))
               (j18/as:main (append switches (list (namestring source) "-o" (namestring image)
                                                   "-s" (namestring symbols))))))
           (words () (coerce (unpack-octets (read-octets image)) 'list)))
      (is (= 0 (run "--split" "--stack" "100")))
      (is (equalp (magic-then 1 #o13 2 1 2 #o103 #o400000 0 0) (coerce (subseq (words) 0 11) 'vector)))
      (is (equal '(".ORIGIN 000000" ".ENTRY  400000" "D       000000" "PI      017740"
                   "APR     017760" "T       400000")
                 (remove "" (uiop:read-file-lines symbols) :test #'string=)))
      (is (= 0 (run "--program")))
      (is (= 0 (third (words))))
      (is (= 0 (run "--absolute")))
      (is (= 2 (third (words))))
      (is (= 0 (run)))
      (is (equal '(#o100670 0 7) (subseq (words) 0 3)) "no header unless asked")
      (is (= 2 (run "--split" "--absolute")))
      (is (= 2 (run "--stack" "100")))
      (is (= 2 (run "--program" "--stack" "9"))))))

(defmacro quietly (&body body)
  `(let ((*standard-output* (make-broadcast-stream))) ,@body))

(test proceed-stops-before-a-breakpoint-and-steps-off-it
  "The breakpoint at DONE stops with PC there and the whole string already
out; the next PROCEED executes DONE's HALT instead of stopping again."
  (let ((output (make-string-output-stream)))
    (quietly (j18/debug:boot "rom/hello.img" :output output))
    (j18/debug:bp 'done)
    (multiple-value-bind (reason detail) (quietly (j18/debug:proceed))
      (declare (ignore detail))
      (is (eq :breakpoint reason))
      (is (= (j18/debug:address 'done) (j18/debug:r :pc)))
      (is (string= (format nil "Hellorld!~%") (get-output-stream-string output))))
    (multiple-value-bind (reason detail) (quietly (j18/debug:proceed))
      (is (eq :halted reason))
      (is (= 0 detail)))))

(test proceed-stops-at-a-trap-nobody-handles
  "Word 0 is ILLEGAL and vector 60 is empty: the stop is the trap, named by
its slot, with PC at the slot and one instruction retired."
  (setf j18/debug:*m* (make-instance 'j18-cpu))
  (multiple-value-bind (reason detail) (quietly (j18/debug:proceed))
    (is (eq :trap reason))
    (is (= #o60 detail))
    (is (= #o60 (j18/debug:r :pc)))
    (is (= 1 (icount j18/debug:*m*)))))

(test j18-runs-an-image-to-its-halt-and-reports
  "hello.img through the driver: the string, then the stop line with the
halt code and the symbolic PC; status 0 for HALT 0."
  (let* ((out (make-string-output-stream))
         (status (let ((*standard-output* out))
                   (j18/run:main (list "rom/hello.img"))))
         (text (get-output-stream-string out)))
    (is (= 0 status))
    (is (uiop:string-prefix-p (format nil "Hellorld!~%halted 0 at STR (000014)") text))))

(defparameter +key-wake-source+
  "	.ORG 56
	JRST KEYH		; level 7, the console key
	.ORG 100
START:	MOVE R0,#600
	MOVEM R0,@#17741	; ISP
	MOVE R0,#500
	MOVEM R0,@#17742	; ISPLIM
	MOVE R0,#200
	MOVEM R0,@#17740	; PI: level 7 enabled
	MOVE R0,#107
	MOVEM R0,@#10020	; KYCSR: enabled, level 7
	SPL 0
	HALT 5
	.WORD 0			; ILLEGAL, and vector 60 is unset
KEYH:	MOVEM R0,@#10021	; KYTAKE
	POP ISP,{ST,PC}
"
  "Halts with the key enabled; the key's handler takes the press and
returns past the HALT into a trap nobody handles, which ends the run.")

(defclass halt-gated-input (sb-gray:fundamental-character-input-stream)
  ((chars :initarg :chars)
   (halted-reads :initform 0))
  (:documentation "Console input that offers its characters only once the
halt has been reported, as a person types ^Z only after seeing it. The
run loop polls once more after the HALT before it notices the halt and
returns, so the first read while halted is its poll and comes before the
report; the second is the wait's."))

(defmethod sb-gray:stream-read-char-no-hang ((stream halt-gated-input))
  (with-slots (chars halted-reads) stream
    (when (and chars j18/debug:*m* (eq :halted (state j18/debug:*m*)))
      (when (> (incf halted-reads) 1)
        (setf halted-reads 0)
        (pop chars)))))

(defmethod sb-gray:stream-read-char ((stream halt-gated-input))
  (or (sb-gray:stream-read-char-no-hang stream) :eof))

(test j18-with-wait-keeps-a-halted-machine-up-for-the-console-key
  "--wait, as bin/j18 passes it at a terminal: HALT 5 is reported and the
machine waits; a ^Z on the console wakes it into level 7, whose handler
returns past the HALT, and the run ends at the unhandled trap. Without
--wait the same image stops at the HALT."
  (uiop:with-temporary-file (:pathname image :type "img" :element-type '(unsigned-byte 8))
    (let* ((assembly (assemble-string +key-wake-source+))
           (origin (progn (is (null (assembly-errors assembly)))
                          (write-image assembly image))))
      (flet ((run-it (args input)
               (let* ((out (make-string-output-stream))
                      (status (let ((*standard-output* out)
                                    (*standard-input* (make-instance 'halt-gated-input :chars (coerce input 'list))))
                                (j18/run:main (append args (list "--origin" (format nil "~O" origin)
                                                                  "--entry" "100" (namestring image)))))))
                 (values status (get-output-stream-string out)))))
        (multiple-value-bind (status text) (run-it '("--wait") (string (code-char +key-code+)))
          (is (= 1 status))
          (is (search "halted 5 at" text))
          (is (search "^Z presses the console key" text))
          (is (search "illegal instruction trap, vector 60 unset" text)))
        (multiple-value-bind (status text) (run-it '() (string (code-char +key-code+)))
          (is (= 1 status))
          (is (uiop:string-prefix-p "halted 5 at" text))
          (is (not (search "illegal" text))))))))

(defparameter +clock-wait-source+
  "	.ORG 54
	JRST CLKH		; level 6, the clock
	.ORG 100
START:	MOVE R0,#600
	MOVEM R0,@#17741	; ISP
	MOVE R0,#500
	MOVEM R0,@#17742	; ISPLIM
	MOVE R0,#100
	MOVEM R0,@#17740	; PI: level 6 enabled
	MOVE R0,#106
	MOVEM R0,@#10120	; CKCSR: enabled, level 6
	SPL 0
	WAIT
	HALT 0
CLKH:	MOVEM R0,@#10121	; CKTAKE
	POP ISP,{ST,PC}
"
  "Waits with the clock enabled; the clock's handler takes the tick and
returns past the WAIT to HALT 0.")

(test j18-with-tick-counts-the-clock-in-instructions
  "--tick 100: the waiting machine has its tick at once and runs on to
HALT 0, the same on every run. Without it, and without --wait, the clock
is the host's and the run stops at the WAIT."
  (uiop:with-temporary-file (:pathname image :type "img" :element-type '(unsigned-byte 8))
    (let* ((assembly (assemble-string +clock-wait-source+))
           (origin (progn (is (null (assembly-errors assembly)))
                          (write-image assembly image))))
      (flet ((run-it (args)
               (let* ((out (make-string-output-stream))
                      (status (let ((*standard-output* out)
                                    (*standard-input* (make-string-input-stream "")))
                                (j18/run:main (append args (list "--origin" (format nil "~O" origin)
                                                                  "--entry" "100" (namestring image)))))))
                 (values status (get-output-stream-string out)))))
        (multiple-value-bind (status text) (run-it '("--tick" "100"))
          (is (= 0 status))
          (is (uiop:string-prefix-p "halted 0 at" text)))
        (multiple-value-bind (status text) (run-it '())
          (is (= 1 status))
          (is (uiop:string-prefix-p "waiting at" text)))
        (is (= 2 (let ((*error-output* (make-broadcast-stream)))
                   (j18/run:main (list "--tick" "0" (namestring image))))))))))

;;; j18disk and the emulator's disk.

(defun disk-words (path)
  (unpack-octets (read-octets path)))

(defun block-text (words block)
  "Block BLOCK of WORDS as the characters LDB reads, two to a word."
  (with-output-to-string (s)
    (loop for i from (* block 2048) below (* (1+ block) 2048)
          for word = (aref words i)
          do (write-char (code-char (ldb (byte 9 9) word)) s)
             (write-char (code-char (ldb (byte 9 0) word)) s))))

(test j18disk-lays-a-boot-image-in-block-0-and-text-after-it
  "The boot image's words open block 0, zero after them; each text file
starts a block, two characters to a word, padded with spaces, and a file
too long for one block is split where a line ends."
  (uiop:with-temporary-file (:pathname boot :type "img" :element-type '(unsigned-byte 8))
    (uiop:with-temporary-file (:pathname short :type "fs")
      (uiop:with-temporary-file (:pathname long :type "fs")
        (uiop:with-temporary-file (:pathname image :type "dsk")
          (write-image (assemble-string (format nil "	.SIXBIT |BOOTBL|~%	HALT 1~%")) boot)
          (with-open-file (out short :direction :output :if-exists :supersede)
            (format out ": GREET .\" hi\" ;~%"))
          (with-open-file (out long :direction :output :if-exists :supersede)
            (dotimes (i 120) (format out "~39,'xD~%" i)))       ; 120 lines of 40, newline included
          (let* ((stderr (make-string-output-stream))
                 (status (let ((*standard-output* (make-broadcast-stream)) (*error-output* stderr))
                           (j18/disk:main (list "-o" (namestring image) "--boot" (namestring boot)
                                                (namestring short) (namestring long)))))
                 (words (disk-words image)))
            (is (= 0 status))
            (is (string= "" (get-output-stream-string stderr)))
            (is (= (* 4 2048) (length words)))                  ; boot, short, long split in two
            (is (equal (append j18/disk:+bootbl+ (list (aref words 2)) '(0))
                       (coerce (subseq words 0 4) 'list)))
            (let ((text (block-text words 1)))
              (is (uiop:string-prefix-p (format nil ": GREET .\" hi\" ;~%") text))
              (is (every (lambda (c) (char= c #\Space)) (subseq text 18))))
            (is (= 102 (count #\Newline (block-text words 2))))   ; 102 lines of 40 fill 4,080 of 4,096
            (is (uiop:string-prefix-p (format nil "~39,'xD~%" 102) (block-text words 3)))
            (is (= 18 (count #\Newline (block-text words 3))))))))))

(test j18disk-warns-without-bootbl-and-refuses-a-line-longer-than-a-block
  (uiop:with-temporary-file (:pathname boot :type "img" :element-type '(unsigned-byte 8))
    (uiop:with-temporary-file (:pathname wide :type "fs")
      (uiop:with-temporary-file (:pathname image :type "dsk")
        (write-image (assemble-string (format nil "	HALT 1~%")) boot)
        (let* ((stderr (make-string-output-stream))
               (status (let ((*standard-output* (make-broadcast-stream)) (*error-output* stderr))
                         (j18/disk:main (list "-o" (namestring image) "--boot" (namestring boot) "--blocks" "10")))))
          (is (= 0 status))
          (is (search "does not begin with BOOTBL" (get-output-stream-string stderr)))
          (is (= (* 8 2048) (length (disk-words image)))))       ; --blocks is octal
        (with-open-file (out wide :direction :output :if-exists :supersede)
          (write-line (make-string 5000 :initial-element #\x) out))
        (let ((status (let ((*standard-output* (make-broadcast-stream)) (*error-output* (make-broadcast-stream)))
                        (j18/disk:main (list "-o" (namestring image) (namestring wide))))))
          (is (= 2 status)))))))

(test j18disk-lays-images-word-for-word-after-the-boot-block-and-before-text
  (uiop:with-temporary-file (:pathname boot :type "img" :element-type '(unsigned-byte 8))
    (uiop:with-temporary-file (:pathname kernel :type "img" :element-type '(unsigned-byte 8))
      (uiop:with-temporary-file (:pathname text :type "fs")
        (uiop:with-temporary-file (:pathname image :type "dsk")
          (write-image (assemble-string (format nil "	.SIXBIT |BOOTBL|~%	HALT 1~%")) boot)
          (write-image (assemble-string (format nil "	.WORD 7~%	.BLKW 4000~%	.WORD 5~%")) kernel)
          (with-open-file (out text :direction :output :if-exists :supersede)
            (format out "hi~%"))
          (let* ((stdout (make-string-output-stream))
                 (status (let ((*standard-output* stdout))
                           (j18/disk:main (list "-o" (namestring image) "--boot" (namestring boot)
                                                "--image" (namestring kernel) (namestring text)))))
                 (words (disk-words image)))
            (is (= 0 status))
            (is (search "blocks 1-2" (get-output-stream-string stdout)))
            (is (= (* 4 2048) (length words)))                  ; boot, two of image, text
            (is (= 7 (aref words 2048)))
            (is (= 5 (aref words (+ 2048 2049))))               ; the image's last word, in block 2
            (is (every #'zerop (subseq words (+ 2048 2050) (* 3 2048))))
            (is (uiop:string-prefix-p (format nil "hi~%") (block-text words 3)))))))))

(defparameter +disk-read-source+
  "	.ORG 100
START:	MOVE R0,#1
	MOVEM R0,@#10102	; DKBLK
	MOVE R0,#40000
	MOVEM R0,@#10104	; DKADDR, in RAM above the scratch page
	MOVE R0,#20
	MOVEM R0,@#10105	; DKCNT
	MOVE R0,#1
	MOVEM R0,@#10101	; DKCMD: read
WAIT:	SKIPL @#10100
	 JRST WAIT
	MOVE R1,#100000		; the buffer, as a byte address
	MOVE R2,#15
OUT:	LDB R0,(R1)+
TX:	SKIPL @#10060
	 JRST TX
	MOVEM R0,@#10061
	SOJG R2,OUT
	HALT 0
"
  "Reads block 1 into 1000 by polling, then types its first 13 characters.")

(test j18-with-disk-reads-a-block-from-the-image
  (uiop:with-temporary-file (:pathname text :type "fs")
    (uiop:with-temporary-file (:pathname image :type "dsk")
      (uiop:with-temporary-file (:pathname program :type "img" :element-type '(unsigned-byte 8))
        (with-open-file (out text :direction :output :if-exists :supersede)
          (format out "Hello, block!~%"))
        (quietly (j18/disk:main (list "-o" (namestring image) (namestring text))))
        (let ((origin (write-image (assemble-string +disk-read-source+) program)))
          (let* ((out (make-string-output-stream))
                 (status (let ((*standard-output* out))
                           (j18/run:main (list "--disk" (namestring image) "--origin" (format nil "~O" origin)
                                               "--entry" "100" (namestring program))))))
            (is (= 0 status))
            (is (uiop:string-prefix-p "Hello, block!" (get-output-stream-string out)))))))))

;;; --latency: the same read, but halting 1 if READY is still set right
;;; after the command. Without the option the transfer is done by then.

(test j18-latency-holds-the-disk-busy-after-a-command
  (uiop:with-temporary-file (:pathname text :type "fs")
    (uiop:with-temporary-file (:pathname image :type "dsk")
      (uiop:with-temporary-file (:pathname program :type "img" :element-type '(unsigned-byte 8))
        (with-open-file (out text :direction :output :if-exists :supersede)
          (format out "Hello, block!~%"))
        (quietly (j18/disk:main (list "-o" (namestring image) (namestring text))))
        (let ((origin (write-image
                       (assemble-string
                        (format nil "~A	SKIPL @#10100~%	 HALT 0~%	HALT 1~%"
                                (subseq +disk-read-source+ 0 (search "WAIT:" +disk-read-source+))))
                       program)))
          (flet ((status (&rest options)
                   (let ((*standard-output* (make-broadcast-stream)))
                     (j18/run:main (append options
                                           (list "--disk" (namestring image)
                                                 "--origin" (format nil "~O" origin)
                                                 "--entry" "100" (namestring program)))))))
            (is (= 0 (status "--latency" "100")))
            (is (= 1 (status)))
            (is (= 2 (quietly (status "--latency" "x"))))))))))

;;; --line-in and --line-out: the second UART, at 10140 and 10160. The
;;; program types A on the first and B on the second, then waits for a
;;; character on the second and sends it back there.

(test j18-second-uart-reads-and-writes-its-own-files
  (uiop:with-temporary-file (:pathname in :type "txt")
    (uiop:with-temporary-file (:pathname out :type "txt")
      (uiop:with-temporary-file (:pathname program :type "img" :element-type '(unsigned-byte 8))
        (with-open-file (stream in :direction :output :if-exists :supersede)
          (write-char #\x stream))
        (let* ((origin (write-image
                        (assemble-string "	.ORG 100
	MOVE R0,#101
	MOVEM R0,@#10061
	MOVE R0,#102
	MOVEM R0,@#10161
WAIT:	SKIPL @#10140
	 JRST WAIT
	MOVE R0,@#10141
	MOVEM R0,@#10142
	MOVEM R0,@#10161
	HALT 0
")
                        program))
               (console (make-string-output-stream))
               (status (let ((*standard-output* console))
                         (j18/run:main (list "--line-in" (namestring in) "--line-out" (namestring out)
                                             "--budget" "10000"
                                             "--origin" (format nil "~O" origin) "--entry" "100"
                                             (namestring program))))))
          (is (= 0 status))
          (is (uiop:string-prefix-p "A" (get-output-stream-string console)))
          (is (string= "Bx" (uiop:read-file-string out)))
          (is (= 2 (quietly (j18/run:main (list "--line-in" "/nonexistent/line"
                                                (namestring program)))))))))))

;;; RBLOCK, the ROM's disk read, against an image from j18disk: the
;;; assembled ROM, a caller in RAM that does PUSHJ R6,@#116 and halts,
;;; and the disk holding READY clear for a while after each command, so
;;; a read that forgets to wait fails here.

(test rblock-reads-a-block-from-an-image-and-returns-dkerr
  "Block 1 and block 2 land in the buffer word for word with R0 = 0 and
R2-R6 as they were; a block past DKSIZE gives 2, a buffer past MEMTOP 7,
an empty drive 1, and each error leaves the next read to succeed.
Called with a command under way, RBLOCK waits it out, then reads."
  (uiop:with-temporary-file (:pathname one :type "fs")
    (uiop:with-temporary-file (:pathname two :type "fs")
      (uiop:with-temporary-file (:pathname image :type "dsk")
        (with-open-file (out one :direction :output :if-exists :supersede)
          (format out ": HELLO .\" block one\" ;~%"))
        (with-open-file (out two :direction :output :if-exists :supersede)
          (format out "( block two ) 1 2 + .~%"))
        (is (= 0 (quietly (j18/disk:main (list "-o" (namestring image) "--blocks" "12"
                                                (namestring one) (namestring two))))))
        (let* ((rom (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
               (caller (assemble-string (format nil "	.ORG 40000~%	PUSHJ R6,@#116~%	HALT 0~%")))
               (words (disk-words image))
               (block-1 (subseq words 2048 4096))
               (block-2 (subseq words 4096 6144)))
          (is (null (assembly-errors rom)))
          (labels ((machine (latency &optional (disk t))
                     (let ((cpu (cpu-reset (make-instance 'j18-cpu))))
                       (replace (memory cpu) (assembly-words rom) :start1 (assembly-origin rom))
                       (replace (memory cpu) (assembly-words caller) :start1 #o40000)
                       (make-disk cpu :path (and disk image) :latency latency)
                       cpu))
                   (call (cpu blk buffer)
                     "R0 after RBLOCK, or :lost if it did not come back to the
HALT with R2-R6 intact."
                     (setf (reg cpu 0) blk (reg cpu 1) buffer
                           (reg cpu 2) #o111111 (reg cpu 3) #o222222
                           (reg cpu 4) #o333333 (reg cpu 5) #o444444 (reg cpu 6) #o41000
                           (pc cpu) #o40000 (state cpu) :running)
                     (run cpu :budget 100000)
                     (if (and (eq (state cpu) :halted) (= 0 (halt-code cpu)) (= (pc cpu) #o40003)
                              (equal (loop for r from 2 to 6 collect (reg cpu r))
                                     '(#o111111 #o222222 #o333333 #o444444 #o41000)))
                         (reg cpu 0)
                         :lost))
                   (holds (cpu at expected)
                     (every #'= (subseq (memory cpu) at (+ at 2048)) expected)))
            (dolist (latency '(50 0))
              (let ((cpu (machine latency)))
                (is (eql 0 (call cpu 1 #o50000)))
                (is (holds cpu #o50000 block-1) "block 1 at latency ~D" latency)
                (is (eql 0 (call cpu 2 #o50000)))
                (is (holds cpu #o50000 block-2) "block 2 at latency ~D" latency)
                (is (eql 2 (call cpu #o12 #o50000)))             ; DKSIZE is 12
                (is (eql 0 (call cpu 1 #o50000)))                ; the error does not stick
                (is (eql 7 (call cpu 1 #o777000)))               ; 777000 + 3777 is past MEMTOP
                (is (eql 0 (call cpu 2 #o60000)))
                ;; A command already under way: block 1 into 70000.
                (io-write cpu #o10102 1) (io-write cpu #o10104 #o70000)
                (io-write cpu #o10105 #o4000) (io-write cpu #o10101 1)
                (is (eql 0 (call cpu 2 #o50000)))
                (is (holds cpu #o50000 block-2) "its own block, called while busy, latency ~D" latency)
                (is (holds cpu #o70000 block-1) "the earlier command, latency ~D" latency)))
            (is (eql 1 (call (machine 50 nil) 1 #o50000)))))))))

;;; RICOPY, the ROM's copy of a run of words off the disk: the assembled
;;; ROM, a caller in RAM that points R0 at an argument block and does
;;; PUSHJ R6,@#122, and an image whose every word is its own index, so a
;;; word out of place says where it came from.

(test ricopy-copies-a-run-of-words-wherever-it-lies-in-the-blocks
  "A run that starts and ends inside blocks, on their edges, or across
them lands word for word with R0 = 0, R2-R6 and the argument block as
they were, and nothing written on either side of the destination. A
count of zero reads nothing. A run that leaves the disk returns the
disk's code with the blocks before it in place and the rest untouched."
  (uiop:with-temporary-file (:pathname source :type "img")
    (uiop:with-temporary-file (:pathname image :type "dsk")
      (write-image (assemble-string
                    (format nil "	.ORG 0~%~{	.WORD ~O~%~}" (loop for i below 6144 collect (+ i 1))))
                   source)
      (is (= 0 (quietly (j18/disk:main (list "-o" (namestring image) "--blocks" "5"
                                              "--image" (namestring source))))))
      (let* ((rom (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
             (caller (assemble-string
                      (format nil "	.ORG 40000~%	MOVEA R0,ARGS~%	PUSHJ R6,@#122~%	HALT 0~%ARGS:	.BLKW 5~%")))
             (args (sym-value (lookup (assembly-symbols caller) "ARGS")))
             (words (disk-words image))
             (untouched #o525252)
             (buffer #o100000))
        (is (null (assembly-errors rom)))
        (labels ((call (first offset count dest &key (drive t))
                   "The machine after RICOPY, or :lost if it did not come back
to the HALT with R2-R6 and the argument block intact."
                   (let ((cpu (cpu-reset (make-instance 'j18-cpu)))
                         (block (list first offset count dest buffer)))
                     (replace (memory cpu) (assembly-words rom) :start1 (assembly-origin rom))
                     (replace (memory cpu) (assembly-words caller) :start1 #o40000)
                     (replace (memory cpu) block :start1 args)
                     (fill (memory cpu) untouched :start (- dest 4) :end (+ dest count 4))
                     (make-disk cpu :path (and drive image) :latency 50)
                     (setf (reg cpu 2) #o111111 (reg cpu 3) #o222222
                           (reg cpu 4) #o333333 (reg cpu 5) #o444444 (reg cpu 6) #o41000
                           (pc cpu) #o40000 (state cpu) :running)
                     (run cpu :budget 2000000)
                     (if (and (eq (state cpu) :halted) (= 0 (halt-code cpu))
                              (equal (loop for r from 2 to 6 collect (reg cpu r))
                                     '(#o111111 #o222222 #o333333 #o444444 #o41000))
                              (equal block (coerce (subseq (memory cpu) args (+ args 5)) 'list)))
                         cpu
                         :lost)))
                 (landed (cpu first offset count dest)
                   "COUNT words of the image from OFFSET at DEST, and the four
words on each side still as they were filled."
                   (let ((from (+ (* first 2048) offset)))
                     (and (every #'= (subseq (memory cpu) dest (+ dest count))
                                 (subseq words from (+ from count)))
                          (every (lambda (word) (= word untouched))
                                 (subseq (memory cpu) (- dest 4) dest))
                          (every (lambda (word) (= word untouched))
                                 (subseq (memory cpu) (+ dest count) (+ dest count 4)))))))
          (loop for (offset count) in '((#o13 #o7527)    ; past a header, ending inside the next block
                                        (0 #o4000)       ; one block exactly
                                        (#o4000 #o4000)  ; the second block exactly
                                        (#o3777 1)       ; a block's last word
                                        (#o3777 2)       ; two words, a block apart
                                        (#o3000 #o7000)  ; three blocks, ragged at both ends
                                        (5 1)
                                        (0 0))
                do (let ((cpu (call 1 offset count #o50000)))
                     (is (not (eq cpu :lost)) "came back from ~O for ~O" offset count)
                     (unless (eq cpu :lost)
                       (is (eql 0 (reg cpu 0)) "R0 from ~O for ~O" offset count)
                       (is (landed cpu 1 offset count #o50000) "~O for ~O" offset count))))
          ;; A count of zero does not touch the disk: an empty drive is no error.
          (let ((cpu (call 1 0 0 #o50000 :drive nil)))
            (is (not (eq cpu :lost)))
            (unless (eq cpu :lost) (is (eql 0 (reg cpu 0)))))
          (let ((cpu (call 1 0 1 #o50000 :drive nil)))
            (is (not (eq cpu :lost)))
            (unless (eq cpu :lost) (is (eql 1 (reg cpu 0)))))
          ;; DKSIZE is 5. Block 4 is read and its words delivered; block 5 is refused.
          (let ((cpu (call 4 #o3000 #o2000 #o50000)))
            (is (not (eq cpu :lost)))
            (unless (eq cpu :lost)
              (is (eql 2 (reg cpu 0)))
              (is (every #'= (subseq (memory cpu) #o50000 #o51000)
                         (subseq words (+ (* 4 2048) #o3000) (* 5 2048))))
              (is (every (lambda (word) (= word untouched))
                         (subseq (memory cpu) #o51000 #o52004))))))))))

;;; BLOCK and LOAD under the Forth: the assembled ROM, an image from
;;; j18disk, the disk slow to answer, and lines typed at the prompt.

(defun forth-with-disk (rom disk)
  "A machine running ROM past COLD with the image DISK, or an empty drive.
Returns a function that types a line and returns what the Forth printed
after the echo; a function that presses keys, no Return added, and
returns everything printed, for input that is not echoed; the machine;
and what COLD printed, which is BOOT's prompt when block 0 has BOOTBL."
  (let* ((output (make-string-output-stream))
         (queue '())
         (cpu (cpu-reset (make-instance 'j18-cpu))))
    (make-uart cpu :output output :input (lambda () (pop queue)))
    (make-disk cpu :path disk :latency 50)
    (replace (memory cpu) (assembly-words rom) :start1 (assembly-origin rom))
    (run cpu :budget 200000)
    (let ((startup (get-output-stream-string output)))
      (flet ((press (keys)
               (setf queue (map 'list #'char-code keys))
               (run cpu :budget 1000000)
               (get-output-stream-string output)))
        (values (lambda (line)
                  (subseq (press (format nil "~A~C" line #\Return)) (1+ (length line))))
                #'press
                cpu
                startup)))))

(test block-reads-into-rblk-caches-by-number-and-aborts-on-a-failed-read
  "1 BLOCK @ reads block 1's first word; a store into the buffer survives
a second 1 BLOCK, so that one did not read; 2 BLOCK replaces the buffer
and 1 BLOCK reads block 1 back. A block past the end aborts with
BLOCK READ ERR: 2, empties the stack and forgets the buffer, so the
next 1 BLOCK reads again; an empty drive gives 1. CACHE is not a word."
  (uiop:with-temporary-file (:pathname one :type "fs")
    (uiop:with-temporary-file (:pathname two :type "fs")
      (uiop:with-temporary-file (:pathname image :type "dsk")
        (with-open-file (out one :direction :output :if-exists :supersede)
          (format out ": HELLO .\" block one\" ;~%"))
        (with-open-file (out two :direction :output :if-exists :supersede)
          (format out "( block two )~%"))
        (is (= 0 (quietly (j18/disk:main (list "-o" (namestring image) "--blocks" "4"
                                                (namestring one) (namestring two))))))
        (let ((rom (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
              (first-word (format nil "~O" (logior (ash (char-code #\:) 9) (char-code #\Space)))))
          (is (null (assembly-errors rom)))
          (let ((type-in (forth-with-disk rom image)))
            (is (search first-word (funcall type-in "1 BLOCK @ .")))
            (is (search "ok" (funcall type-in "77 1 BLOCK !")))
            (is (search "77 " (funcall type-in "1 BLOCK @ .")))          ; cached, not read
            (is (search "( bloc" (funcall type-in "2 BLOCK 2 * 6 TYPE")))
            (is (search first-word (funcall type-in "1 BLOCK @ .")))    ; read back
            (is (search "BLOCK READ ERR: 2" (funcall type-in "11 22 4 BLOCK")))
            (is (search "<0>" (funcall type-in ".S")))
            (is (search first-word (funcall type-in "1 BLOCK @ .")))
            (is (search "CACHE ?" (funcall type-in "CACHE")))
            (is (search "3 " (funcall type-in "1 2 + ."))))
          (is (search "BLOCK READ ERR: 1" (funcall (forth-with-disk rom nil) "1 BLOCK"))))))))

(test load-interprets-a-block-nests-and-restores-the-terminal
  "Block 1 prints 3, LOADs block 2, which prints 77, then prints 5: the
5 shows the outer block read back after the inner one replaced the
buffer. LOAD leaves the stack beneath u alone, the rest of a typed line
runs after it, 0 LOAD is refused, and with no disk LOAD aborts with
BLOCK READ ERR: 1 and the terminal still works."
  (uiop:with-temporary-file (:pathname one :type "fs")
    (uiop:with-temporary-file (:pathname two :type "fs")
      (uiop:with-temporary-file (:pathname image :type "dsk")
        (with-open-file (out one :direction :output :if-exists :supersede)
          (format out "1 2 + .~%2 LOAD~%5 .~%"))
        (with-open-file (out two :direction :output :if-exists :supersede)
          (format out "77 .~%"))
        (is (= 0 (quietly (j18/disk:main (list "-o" (namestring image) "--blocks" "4"
                                                (namestring one) (namestring two))))))
        (let ((rom (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s"))))
          (is (null (assembly-errors rom)))
          (let ((type-in (forth-with-disk rom image)))
            (is (search "77  ok" (funcall type-in "2 LOAD")))
            (is (search "<0>" (funcall type-in ".S")))
            (is (search "3 77 5  ok" (funcall type-in "1 LOAD")))
            (is (search "<0>" (funcall type-in ".S")))
            (is (search "3 77 5 <1> 7  ok" (funcall type-in "7 1 LOAD .S")))
            (is (search "77 6  ok" (funcall type-in "DROP 2 LOAD 6 .")))
            (is (search "CANNOT LOAD BLK #: 0" (funcall type-in "0 LOAD")))
            (is (search "11  ok" (funcall type-in "4 5 + ."))))
          (let ((type-in (forth-with-disk rom nil)))
            (is (search "BLOCK READ ERR: 1" (funcall type-in "1 LOAD")))
            (is (search "4  ok" (funcall type-in "2 2 + .")))))))))

(test cold-start-boots-on-bootbl-once-and-keeps-quiet-otherwise
  "With BOOTBL in block 0, COLD runs BOOT, which prompts and echoes
nothing: x and q are ignored, F or f returns to the Forth on a fresh
line with the stack clean, and Return enters the block at 30102 with the
data stack empty, here to its HALT 1. An unknown word and a failed BLOCK
go back through QUIT, not COLD, so the prompt does not come back; BOOT
typed at the Forth gives it again. A disk without BOOTBL and an empty
drive start the Forth silently, and BOOT returns to a word that calls it."
  (uiop:with-temporary-file (:pathname boot :type "img" :element-type '(unsigned-byte 8))
    (uiop:with-temporary-file (:pathname text :type "fs")
      (uiop:with-temporary-file (:pathname bootable :type "dsk")
        (uiop:with-temporary-file (:pathname plain :type "dsk")
          (write-image (assemble-string (format nil "	.SIXBIT |BOOTBL|~%	HALT 1~%")) boot)
          (with-open-file (out text :direction :output :if-exists :supersede)
            (format out "77 .~%"))
          (is (= 0 (quietly (j18/disk:main (list "-o" (namestring bootable) "--boot" (namestring boot))))))
          (is (= 0 (quietly (j18/disk:main (list "-o" (namestring plain) (namestring text))))))
          (let* ((rom (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
                 (s0 (sym-value (lookup (assembly-symbols rom) "S0")))
                 (prompt "Enter to boot, (f) for Forth: "))
            (is (null (assembly-errors rom)))
            (dolist (key '("F" "f"))
              (multiple-value-bind (type-in press cpu startup) (forth-with-disk rom bootable)
                (flet ((to-forth ()
                         (let ((out (funcall press key)))       ; a newline, and ok only after a typed BOOT
                           (is (search (string #\Newline) out))
                           (is (not (find-if (lambda (c) (find c "xqFf")) out)) "~S echoed in ~S" key out))))
                  (is (search prompt startup))
                  (is (string= "" (funcall press "xq")))              ; ignored, not echoed
                  (is (eq :running (state cpu)))
                  (to-forth)
                  (is (search "<0>" (funcall type-in ".S")))
                  (is (search "5  ok" (funcall type-in "2 3 + .")))
                  (let ((out (funcall type-in "FOO")))                ; ABORT, back to QUIT
                    (is (search "FOO ?" out))
                    (is (not (search prompt out))))
                  (let ((out (funcall type-in "4 BLOCK")))
                    (is (search "BLOCK READ ERR: 2" out))
                    (is (not (search prompt out))))
                  (is (search prompt (funcall type-in "BOOT")))
                  (to-forth))))
            (multiple-value-bind (type-in press cpu startup) (forth-with-disk rom bootable)
              (declare (ignore type-in))
              (is (search prompt startup))
              (funcall press (string #\Return))
              (is (eq :halted (state cpu)))
              (is (= 1 (halt-code cpu)))
              (is (= #o30103 (pc cpu)))                                  ; past the HALT at 30102
              (is (= (aref (memory cpu) s0) (reg cpu 5)) "the data stack is not empty at entry"))
            (dolist (disk (list plain nil))
              (multiple-value-bind (type-in press cpu startup) (forth-with-disk rom disk)
                (declare (ignore press cpu))
                (is (not (search prompt startup)) "~:[no disk~;a plain disk~]: ~S" disk startup)
                (let ((out (funcall type-in "BOOT .S")))
                  (is (uiop:string-prefix-p "<0>  ok" out) "~:[no disk~;a plain disk~]: ~S" disk out))
                (is (search "<2> 5 6" (funcall type-in ": T 5 BOOT 6 ; T .S")))))))))))

(test j18-net-names-an-interface-and-a-bad-name-is-refused
  "Only names that reach no interface are tried here: one that might be
attached to is the host's business, and bin/j18tap's."
  (is (equalp #(106 49 56 116 97 112 48 0 0 0 0 0 0 0 0 0 2 16)   ; "j18tap0", zeros, IFF_TAP and IFF_NO_PI
              (subseq (j18/tap:interface-request "j18tap0") 0 18)))
  (is (= 40 (length (j18/tap:interface-request "j18tap0"))))
  (signals j18/tap:tap-error (j18/tap:interface-request "a-name-of-sixteen"))
  (signals j18/tap:tap-error (j18/tap:interface-request ""))
  (is (equalp #(1 2 3) (subseq (j18/tap:as-from-a-wire (coerce #(1 2 3) '(vector (unsigned-byte 8)))) 0 3)))
  (is (= 60 (length (j18/tap:as-from-a-wire (make-array 42 :element-type '(unsigned-byte 8))))))   ; an ARP reply
  (is (= 61 (length (j18/tap:as-from-a-wire (make-array 61 :element-type '(unsigned-byte 8))))))
  (is (= 2 (quietly (j18/run:main (list "--net")))))                              ; needs a value
  (is (= 2 (quietly (j18/run:main (list "--net" "a-name-of-sixteen" "rom/hello.img"))))))

;;; The display. Its C library is built apart from this repository, so
;;; the tests that need it are skipped where it is not; they play p7sim's
;;; part themselves, over the socket it would dial.

(defconstant +test-display-port+ 34018 "Not p7sim's own, which a session may be using.")
(defconstant +dpcsr+ #o10240)

(test j18-display-is-an-option-and-says-when-it-has-no-library
  (is (eq t (getf (j18/run::parse-arguments (list "--display" "rom/hello.img")) :display)))
  (is (null (getf (j18/run::parse-arguments (list "rom/hello.img")) :display)))
  (quietly (j18/debug:boot "rom/hello.img"))
  (is (zerop (io-read j18/debug:*m* +dpcsr+)) "without the option the block is absent")
  #+(and sbcl linux)
  (let ((saved (uiop:getenv "J18_DIS340"))
        (j18/display::*loaded* nil))
    (setf (uiop:getenv "J18_DIS340") "/nonexistent/libdis340.so")
    (unwind-protect
         (let* ((stderr (make-string-output-stream))
                (status (let ((*error-output* stderr))
                          (j18/run:main (list "--display" "rom/hello.img")))))
           (is (= 2 status))
           (is (search "no display library" (get-output-stream-string stderr))))
      (setf (uiop:getenv "J18_DIS340") (or saved "")))))

#+(and sbcl linux)
(progn
  (defun dial-display (port)
    "A viewer's end of the display's socket."
    (let ((socket (make-instance 'sb-bsd-sockets:inet-socket :type :stream :protocol :tcp)))
      (sb-bsd-sockets:socket-connect socket #(127 0 0 1) port)
      socket))

  (defun viewer-word (stream)
    "The next 32-bit word the display sent, low octet first as this host has it."
    (sb-ext:with-timeout 5
      (loop for shift from 0 by 8 below 32
            sum (ash (read-byte stream) shift))))

  (defun send-pen (stream x y down)
    "A pen word as p7sim sends it: y in 0-9, x in 10-19, down at 20, the top octet set."
    (let ((word (logior y (ash x 10) (ash (if down 1 0) 20) (ash #xff 24))))
      (dotimes (i 4) (write-byte (ldb (byte 8 (* 8 i)) word) stream))
      (finish-output stream)))

  (test the-display-draws-a-list-for-a-viewer-and-takes-its-pen
    "A list fetched by DMA, the dot on the viewer's socket, READY and the
interrupt line, the pen's way back, and a list that runs off memory."
    (if (not (probe-file (j18/display:library-path)))
        (skip "no ~A" (namestring (j18/display:library-path)))
        (let* ((cpu (cpu-reset (make-instance 'j18-cpu :memory-words #o200000)))
               (time 0)
               (display (j18/display:make-display cpu :port +test-display-port+ :now (lambda () time)))
               (socket nil))
          (labels ((later ()              ; a sixtieth of a second of the host's time
                     (incf time (floor internal-time-units-per-second 60))
                     (device-poll display))
                   (start (address count &rest words)
                     (replace (memory cpu) words :start1 address)
                     (io-write cpu (+ +dpcsr+ 2) address)
                     (io-write cpu (+ +dpcsr+ 3) count)
                     (io-write cpu (+ +dpcsr+ 1) 1)))
            (unwind-protect
                 (progn
                   (is (= #o400002 (io-read cpu +dpcsr+)) "idle, level 2")
                   (is (not (j18/display:display-attached-p display)))
                   (setf socket (dial-display +test-display-port+))
                   (let ((stream (sb-bsd-sockets:socket-make-stream socket :input t :output t
                                                                           :element-type '(unsigned-byte 8))))
                     ;; One point at 100,200, as dis340's own test has it.
                     (start #o30100 100 #o020017 (+ #o220000 200) (+ #o002000 100) #o002000)
                     (is (= 2 (io-read cpu +dpcsr+)) "READY drops for the list")
                     (is (zerop (io-read cpu (+ +dpcsr+ 1))) "DPGO reads 0")
                     (later)
                     (is (j18/display:display-attached-p display))
                     (is (= #o500002 (io-read cpu +dpcsr+)) "READY and STOP")
                     (is (= 100 (io-read cpu (+ +dpcsr+ 4))))
                     (is (= 200 (io-read cpu (+ +dpcsr+ 5))))
                     (is (= (logior 100 (ash 200 10) (ash 7 20))
                            (ldb (byte 23 0) (viewer-word stream)))
                         "the dot, as p7sim reads one")
                     (is (= 1 (j18/display:display-dots display)))
                     ;; The interrupt line follows READY and the enable.
                     (is (zerop (irq cpu)))
                     (io-write cpu +dpcsr+ #o102)
                     (is (= #b100 (irq cpu)) "enabled and READY: level 2")
                     (io-write cpu (+ +dpcsr+ 1) 2)              ; resume: busy again
                     (is (zerop (irq cpu)))
                     (io-write cpu (+ +dpcsr+ 1) 3)              ; halt
                     (io-write cpu +dpcsr+ 2)
                     ;; The pen: a vector 100 to the right at y 512 with the pen at 150.
                     (send-pen stream 150 512 t)
                     (start #o30100 100 #o034000 (+ #o220000 512) (+ #o100000 100) (+ #o600000 100))
                     (later)
                     (is (logbitp 12 (io-read cpu +dpcsr+)) "PEN")
                     (is (< 145 (io-read cpu (+ +dpcsr+ 4)) 155) "the beam stopped at the pen")
                     ;; A list at the top of a 64K machine reads zeros beyond it, to DPCNT.
                     (io-write cpu (+ +dpcsr+ 1) 3)
                     (start #o177776 8 #o020017 (+ #o220000 200))
                     (later)
                     (is (= #o600002 (io-read cpu +dpcsr+)) "READY and ERROR")
                     (is (= 1 (io-read cpu (+ +dpcsr+ 6))) "DPERR: the count ran out")
                     ;; A reset is the power-on state, and the viewer stays.
                     (io-write cpu +dpcsr+ #o105)
                     (cpu-reset cpu)
                     (is (= #o400002 (io-read cpu +dpcsr+)))
                     (later)
                     (is (j18/display:display-attached-p display))))
              (when socket (sb-bsd-sockets:socket-close socket))
              (j18/display:close-display display)))
          (is (zerop (io-read cpu +dpcsr+)) "closed, the block reads zero")))))
