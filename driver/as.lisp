;;;; driver/as.lisp -- j18as, the assembler from the command line.
;;;; Source text in, image out; errors in the file:line:column convention
;;;; so an editor can jump to them. MAIN returns the exit status and never
;;;; quits, so a test can call it.

(defpackage #:j18/as
  (:use #:cl #:j18/asm)
  (:export #:main #:usage-error))

(in-package #:j18/as)

(define-condition usage-error (error)
  ((message :initarg :message :reader usage-message))
  (:report (lambda (c s) (write-string (usage-message c) s))))

(defparameter +usage+
  "usage: j18as [-o image] [-l listing] [-s symbols] [--strict] [-q] [--program | --split | --absolute] [--stack words] source.s ...")

(defun sibling (path type)
  "PATH with its type replaced: hello.s -> hello.img."
  (namestring (make-pathname :type type :defaults (pathname path))))

(defun parse-arguments (args)
  "A plist :source :image :listing :symbols :strict :quiet :program, with
the image defaulted from the source; a usage error for anything else.
--program asks for a program image, placeable and in one piece; --split
for one with its text and data apart, --absolute for one that must load
where it was assembled; --stack is its stack room in words, octal."
  (let (source image listing symbols strict quiet program split absolute stack)
    (loop while args
          do (let ((arg (pop args)))
               (flet ((value ()
                        (or (pop args)
                            (error 'usage-error :message (format nil "~A needs a file name" arg)))))
                 (cond ((string= arg "-o") (setf image (value)))
                       ((string= arg "-l") (setf listing (value)))
                       ((string= arg "-s") (setf symbols (value)))
                       ((string= arg "--strict") (setf strict t))
                       ((string= arg "-q") (setf quiet t))
                       ((string= arg "--program") (setf program t))
                       ((string= arg "--split") (setf split t))
                       ((string= arg "--absolute") (setf absolute t))
                       ((string= arg "--stack")
                        (setf stack (or (ignore-errors (parse-integer (value) :radix 8))
                                        (error 'usage-error :message "--stack needs a number of words, octal"))))
                       ((and (plusp (length arg)) (char= (char arg 0) #\-))
                        (error 'usage-error :message (format nil "unknown option ~A" arg)))
                       (t (setf source (append source (list arg))))))))
    (unless source (error 'usage-error :message "no source file"))
    (when (and split absolute)
      (error 'usage-error :message "--split and --absolute do not go together: a split program runs relocated"))
    (when (and stack (not (or program split absolute)))
      (error 'usage-error :message "--stack is for a program image"))
    (list :source source :image (or image (sibling (first source) "img"))
          :listing listing :symbols symbols :strict strict :quiet quiet
          :program (and (or program split absolute)
                        (list :split split :absolute absolute :stack (or stack 0))))))

(defun report (file error)
  (format *error-output* "~A:~D:~D: ~A~@[, expected: ~A~]~%"
          (or (error-file error) file) (error-line error) (error-column error) (error-message error)
          (and (typep error 'syntax-error) (error-expected error))))

(defun sorted-symbols (assembly)
  "Every defined symbol, by value then name."
  (sort (loop for entry being the hash-values of (assembly-symbols assembly)
              when (and (sym-value entry) (plusp (length (plain-name (sym-name entry)))))
                collect entry)
        (lambda (a b)
          (or (< (sym-value a) (sym-value b))
              (and (= (sym-value a) (sym-value b)) (string< (sym-name a) (sym-name b)))))))

(defun write-symbols (assembly path)
  "The symbol file: origin and entry first, under names no source symbol
can spell, then every symbol with its value in octal."
  (with-open-file (out path :direction :output :if-exists :supersede)
    (format out ".ORIGIN ~6,'0O~%.ENTRY  ~6,'0O~%"
            (assembly-origin assembly) (assembly-entry assembly))
    (dolist (entry (sorted-symbols assembly))
      (format out "~7A ~6,'0O~%" (plain-name (sym-name entry)) (sym-value entry)))))

(defmacro with-listing-stream ((stream path) &body body)
  "PATH \"-\" is standard output."
  `(flet ((body (,stream) ,@body))
     (if (string= ,path "-")
         (body *standard-output*)
         (with-open-file (,stream ,path :direction :output :if-exists :supersede)
           (body ,stream)))))

(defun assemble (&key source image listing symbols strict quiet program)
  (let ((assembly (assemble-files source :strict strict :program program))
        (source (first source)))
    (dolist (error (assembly-errors assembly))
      (report source error))
    (when listing
      (with-listing-stream (s listing) (write-listing assembly s)))
    (cond ((assembly-errors assembly)
           (when (probe-file image) (delete-file image))
           1)
          (t
           (write-image assembly image)
           (when symbols (write-symbols assembly symbols))
           (unless quiet
             (let ((program (assembly-program assembly)))
               (if program
                   (format t "~A: text ~O at ~6,'0O, data ~O at ~6,'0O, bss ~O, total ~O, entry ~6,'0O -> ~A~%"
                           source (length (program-text program)) (program-text-origin program)
                           (length (program-data program)) (program-data-origin program)
                           (program-bss program) (program-total program)
                           (assembly-entry assembly) image)
                   (format t "~A: ~D words at ~6,'0O, entry ~6,'0O -> ~A~%"
                           source (length (assembly-words assembly))
                           (assembly-origin assembly) (assembly-entry assembly) image)))
             (write-sizes assembly))
           0))))

(defun main (args)
  "Assemble per ARGS; the exit status: 0 assembled, 1 errors, 2 usage or
an unreadable file."
  (handler-case (apply #'assemble (parse-arguments args))
    (usage-error (e)
      (format *error-output* "j18as: ~A~%~A~%" e +usage+)
      2)
    (file-error (e)
      (format *error-output* "j18as: ~A: cannot open~%" (file-error-pathname e))
      2)))
