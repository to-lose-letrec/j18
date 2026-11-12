;;;; driver/run.lisp -- load a driver system and call its MAIN with the
;;;; remaining arguments. The bin/ wrappers run it as
;;;;   sbcl ... --load driver/run.lisp --end-toplevel-options NAME ARGS...
;;;; and NAME picks the system. MAIN returns the exit status, or :repl to
;;;; stay in Lisp with the debugger enabled and j18/debug in CL-USER.

(load (merge-pathnames "quicklisp/setup.lisp" (user-homedir-pathname)))
(push (merge-pathnames "../" (directory-namestring *load-truename*)) asdf:*central-registry*)

(let* ((args (uiop:command-line-arguments))
       (driver (first args))
       (system (cdr (assoc driver '(("j18as" . "j18/as") ("j18" . "j18/run") ("j18ops" . "j18/ops") ("j18disk" . "j18/disk")) :test #'string=))))
  (unless system
    (format *error-output* "run.lisp: no driver ~A~%" driver)
    (uiop:quit 2))
  (ql:quickload system :silent t)
  ;; A reader that closes the pipe early (bin/j18 ... | head) is not an error worth a backtrace.
  (let ((status (handler-case (funcall (uiop:find-symbol* :main (string-upcase system)) (rest args))
                  (sb-int:broken-pipe () (uiop:quit 1 nil)))))
    (if (eq status :repl)
        (progn
          (sb-ext:enable-debugger)
          (use-package :j18/debug :cl-user)
          (setf *package* (find-package :cl-user)))
        (uiop:quit status))))
