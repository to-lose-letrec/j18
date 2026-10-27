;;;; isa/bits.lisp -- short names for the bitwise operations, and a
;;;; defconstant that tolerates reloading.
;;;; An emulator is mostly these three, and the long names read badly
;;;; in a line that is otherwise an instruction's definition.

(in-package #:j18/isa)

(setf (fdefinition '&)   #'logand
      (fdefinition 'ior) #'logior
      (fdefinition 'xor) #'logxor)

(defmacro define-constant (name value &optional doc)
  "DEFCONSTANT for values like byte specifiers that are EQUAL but not EQL
across a recompile: keep the first value rather than complain."
  `(defconstant ,name (if (boundp ',name) (symbol-value ',name) ,value)
     ,@(when doc (list doc))))
