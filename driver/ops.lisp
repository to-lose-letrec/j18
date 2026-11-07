;;;; driver/ops.lisp -- j18ops: write DDT's instruction tables from the
;;;; instruction table. With no argument the file is rom/ddtops.s in the
;;;; source tree; MAIN returns the exit status and never quits.

(defpackage #:j18/ops
  (:use #:cl #:j18/isa)
  (:export #:main))

(in-package #:j18/ops)

(defun main (args)
  (let ((path (or (first args) (asdf:system-relative-pathname :j18/isa "rom/ddtops.s"))))
    (write-ddt-tables-file path)
    (format t "~A~%" (namestring path))
    0))
