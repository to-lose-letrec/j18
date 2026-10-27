(defpackage #:j18/tests
  (:use #:cl #:fiveam #:j18/isa #:j18/asm #:j18/emu)
  (:shadowing-import-from #:j18/emu #:run)
  (:export #:all-tests))

(in-package #:j18/tests)

(def-suite all-tests
  :description "Every J18 suite.")
