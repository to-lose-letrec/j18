;;;; emu/key.lisp -- the console key: the one device that reaches DDT
;;;; whatever is running, the panel's interrupt switch on a machine that
;;;; has no panel.
;;;; Source of truth: doc/design.md "The console key".

(in-package #:j18/emu)

;;; Block 1 at 10020, KYCSR and KYTAKE. Word 0 is the CSR: READY at 17
;;; while a press is waiting, interrupt enable at 6 and the level in 0-2,
;;; 7 by default. Word 1, KYTAKE, acknowledges the press when written with
;;; anything: READY drops and the device withdraws its request, as
;;; URTAKE does for a character. A second press before the take is the
;;; same press. On the host the key is a character taken out of the
;;; console's input before the UART sees it, ^Z by default, after ITS,
;;; where ^Z returns to DDT.

(defconstant +key-level+ 7)
(defconstant +key-block+ 1)
(defconstant +key-code+ #o32 "^Z.")

(defclass console-key (device) ()
  (:default-initargs :block +key-block+))

(defmethod device-reset ((key console-key))
  (setf (csr key) +key-level+)
  (call-next-method))

(defmethod device-write ((key console-key) word value)
  (case word
    (1 (setf (ready key) nil))           ; KYTAKE
    (otherwise (call-next-method))))

(defun press-key (key)
  "The key goes down: READY, and the request if the key is enabled."
  (setf (ready key) t))

(defun make-console-key (cpu &key (block +key-block+))
  "Install the console key at BLOCK; returns it."
  (install-device cpu (make-instance 'console-key :cpu cpu :block block)))

(defun key-filter (input key &key (code +key-code+))
  "An INPUT function over INPUT that presses KEY for each CODE and hands
on every other octet, so the machine never sees CODE as a character."
  (lambda ()
    (loop for octet = (funcall input)
          while (eql octet code)
          do (press-key key)
          finally (return octet))))
