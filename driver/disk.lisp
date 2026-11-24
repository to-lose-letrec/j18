;;;; driver/disk.lisp -- j18disk: build a disk image in the dense layout,
;;;; a boot image in block 0, then assembled images word for word, then text
;;;; files, so the emulator's disk has something for BLOCK and LOAD to read
;;;; and a boot block has something to load.

(defpackage #:j18/disk
  (:use #:cl #:j18/isa)
  (:export #:main #:text-blocks #:boot-signature-p #:+bootbl+))

(in-package #:j18/disk)

(defconstant +block-words+ 2048)
(defconstant +block-chars+ (* 2 +block-words+))

(defparameter +bootbl+ '(#o425757 #o644254)
  "BOOTBL in SIXBIT, the two words that make block 0 bootable.")

(defparameter +usage+
  "usage: j18disk -o image.dsk [--boot boot.img] [--image file.img ...] [--blocks n] [file ...]")

(define-condition disk-error (error)
  ((message :initarg :message :reader disk-message))
  (:report (lambda (c s) (write-string (disk-message c) s))))

(defun fail (control &rest args)
  (error 'disk-error :message (apply #'format nil control args)))

(defun boot-signature-p (words)
  (and (>= (length words) 2)
       (= (elt words 0) (first +bootbl+))
       (= (elt words 1) (second +bootbl+))))

(defun chars-words (chars)
  "Characters, two to a word, the first in the left half, as LDB and STB
see them; padded with spaces to a whole block."
  (let ((words (make-array +block-words+ :initial-element (logior (ash 32 9) 32))))
    (loop for i from 0 below (length chars) by 2
          do (setf (aref words (floor i 2))
                   (logior (ash (char-code (char chars i)) 9)
                           (if (< (1+ i) (length chars)) (char-code (char chars (1+ i))) 32))))
    words))

(defun text-blocks (text name)
  "TEXT as blocks of words, split only where a line ends, so no line is cut
between two blocks; each block padded with spaces. A line longer than a
block is an error, and so is a character a 9-bit byte cannot hold."
  (let ((blocks '()) (current (make-string-output-stream)) (used 0))
    (flet ((flush ()
             (push (chars-words (get-output-stream-string current)) blocks)
             (setf used 0)))
      (dolist (line (let ((lines (uiop:split-string text :separator '(#\Newline))))
                      (if (equal "" (car (last lines))) (butlast lines) lines)))   ; a final newline ends a line
        (let ((length (1+ (length line))))              ; the newline goes with it
          (when (find-if (lambda (c) (> (char-code c) #o777)) line)
            (fail "~A: a character beyond a 9-bit byte" name))
          (when (> length +block-chars+)
            (fail "~A: a line of ~D characters is longer than a block" name (1- length)))
          (when (> (+ used length) +block-chars+) (flush))
          (write-string line current)
          (write-char #\Newline current)
          (incf used length)))
      (when (or (plusp used) (null blocks)) (flush)))
    (nreverse blocks)))

(defun read-octets (path)
  (with-open-file (in path :element-type '(unsigned-byte 8))
    (let ((octets (make-array (file-length in) :element-type '(unsigned-byte 8))))
      (read-sequence octets in)
      octets)))

(defun build (output boot images size files)
  "Write the image; returns a list of (first last what) for the map."
  (let ((blocks (make-array 1 :adjustable t :fill-pointer 1 :initial-element nil))
        (map '()))
    (when boot
      (let ((words (unpack-octets (read-octets boot))))
        (when (> (length words) +block-words+)
          (fail "~A: ~D words is more than a block" boot (length words)))
        (unless (boot-signature-p words)
          (format *error-output* "j18disk: ~A does not begin with BOOTBL; block 0 will not boot~%" boot))
        (setf (aref blocks 0) (replace (make-array +block-words+ :initial-element 0) words))
        (push (list 0 0 (format nil "~A, ~D words" boot (length words))) map)))
    (dolist (image images)
      (let ((words (unpack-octets (read-octets image)))
            (first (fill-pointer blocks)))
        (loop for start from 0 below (length words) by +block-words+
              do (vector-push-extend
                  (replace (make-array +block-words+ :initial-element 0) words :start2 start)
                  blocks))
        (when (< first (fill-pointer blocks))
          (push (list first (1- (fill-pointer blocks)) (format nil "~A, ~D words" image (length words))) map))))
    (dolist (file files)
      (let ((first (fill-pointer blocks)))
        (dolist (block (text-blocks (uiop:read-file-string file :external-format :latin-1) file))
          (vector-push-extend block blocks))
        (push (list first (1- (fill-pointer blocks)) file) map)))
    (when size
      (when (< size (fill-pointer blocks))
        (fail "--blocks ~O is fewer than the ~O blocks written" size (fill-pointer blocks)))
      (loop while (< (fill-pointer blocks) size) do (vector-push-extend nil blocks)))
    (with-open-file (out output :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede)
      (loop with empty = (make-array +block-words+ :initial-element 0)
            for block across blocks
            do (write-sequence (pack-words (or block empty)) out)))
    (values (nreverse map) (fill-pointer blocks))))

(defun parse-arguments (args)
  (let (output boot images size files)
    (loop while args
          do (let ((arg (pop args)))
               (flet ((value () (or (pop args) (fail "~A needs a value" arg))))
                 (cond ((string= arg "-o") (setf output (value)))
                       ((string= arg "--boot") (setf boot (value)))
                       ((string= arg "--image") (push (value) images))
                       ((string= arg "--blocks")
                        (let ((text (value)))
                          (setf size (or (ignore-errors (parse-integer text :radix 8))
                                         (fail "~A is not an octal number" text)))))
                       ((and (plusp (length arg)) (char= (char arg 0) #\-))
                        (fail "unknown option ~A" arg))
                       (t (push arg files))))))
    (unless output (fail "no output; -o names the image"))
    (list output boot (nreverse images) size (nreverse files))))

(defun main (args)
  "Build the image per ARGS and print the block map, numbers in octal;
the exit status, 0, or 2 for a usage error or an unreadable file."
  (handler-case
      (destructuring-bind (output boot images size files) (parse-arguments args)
        (multiple-value-bind (map count) (build output boot images size files)
          (loop for (first last what) in map
                do (if (= first last)
                       (format t "block ~O  ~A~%" first what)
                       (format t "blocks ~O-~O  ~A~%" first last what)))
          (format t "~A: ~O blocks~%" output count)
          0))
    (disk-error (e)
      (format *error-output* "j18disk: ~A~%~A~%" e +usage+)
      2)
    (file-error (e)
      (format *error-output* "j18disk: ~A: cannot open~%" (file-error-pathname e))
      2)))
