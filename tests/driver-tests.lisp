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
