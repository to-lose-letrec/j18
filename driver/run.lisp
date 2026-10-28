;;;; driver/run.lisp -- load a driver system and call its MAIN with the
;;;; remaining arguments: sbcl --script driver/run.lisp j18as hello.s
;;;; The first argument names the driver; bin/ wrappers supply it.

(load (merge-pathnames "quicklisp/setup.lisp" (user-homedir-pathname)))
(push (merge-pathnames "../" (directory-namestring *load-truename*)) asdf:*central-registry*)

(let* ((args (uiop:command-line-arguments))
       (driver (first args))
       (system (cdr (assoc driver '(("j18as" . "j18/as")) :test #'string=))))
  (unless system
    (format *error-output* "run.lisp: no driver ~A~%" driver)
    (uiop:quit 2))
  (ql:quickload system :silent t)
  (uiop:quit (funcall (uiop:find-symbol* :main (string-upcase system)) (rest args))))
