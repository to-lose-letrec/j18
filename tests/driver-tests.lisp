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
      (is (string= (format nil "Hello, world!~%") (get-output-stream-string output))))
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
    (is (uiop:string-prefix-p (format nil "Hello, world!~%halted 0 at STR (000014)") text))))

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
