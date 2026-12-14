;;;; emu/uart.lisp -- the serial port in the DL11 shape: a receiver and a
;;;; transmitter, each a device, sharing one host connection and one
;;;; divisor.
;;;; Source of truth: doc/design.md "The UART, as the worked example".

(in-package #:j18/emu)

;;; Receiver, block 2 at 10040: URCSR, URBUF, URTAKE, URBAUD.
;;; Transmitter, block 3 at 10060: UXCSR, UXBUF.
;;; A second UART is the same thing again at blocks 6 and 7, 10140 and
;;; 10160, on the same level.
;;; INPUT is a function returning the next host octet or nil; OUTPUT is a
;;; character stream. The divisor is cycles per character on both sides;
;;; 0 is no timing: a character is delivered whenever READY is clear, so
;;; the port runs as fast as the handler takes characters and never
;;; overruns, and the transmitter is ready again on the next poll.

(defconstant +uart-level+ 4)
(defconstant +second-uart-block+ 6)

(defclass uart ()
  ((input  :initarg :input  :initform (constantly nil))
   (output :initarg :output :initform (make-broadcast-stream))
   (divisor :accessor divisor :initform 0)
   (pending :initform nil :documentation "An octet taken from INPUT, waiting for its arrival time.")
   (next-arrival :initform 0)
   (ready-at :initform 0)))

(defclass uart-rx (device)
  ((uart :initarg :uart :reader uart)
   (buffer :accessor buffer :initform 0)))

(defclass uart-tx (device)
  ((uart :initarg :uart :reader uart)))

(defun make-uart (cpu &key (input (constantly nil)) (output (make-broadcast-stream)) (block 2))
  "Install a receiver at BLOCK and a transmitter at BLOCK + 1; returns the uart."
  (let ((uart (make-instance 'uart :input input :output output)))
    (install-device cpu (make-instance 'uart-rx :cpu cpu :block block :uart uart))
    (install-device cpu (make-instance 'uart-tx :cpu cpu :block (1+ block) :uart uart))
    uart))

(defun stream-input (stream)
  "An INPUT function over a character stream, never blocking."
  (lambda ()
    (let ((char (read-char-no-hang stream nil nil)))
      (and char (char-code char)))))

;;; Receiver.

(defmethod device-reset ((rx uart-rx))
  (setf (csr rx) +uart-level+
        (buffer rx) 0)
  (with-slots (divisor pending next-arrival) (uart rx)
    (setf divisor 0 pending nil next-arrival 0))
  (call-next-method))

(defmethod device-read ((rx uart-rx) word)
  (case word
    (1 (buffer rx))                       ; URBUF, any number of times
    (3 (divisor (uart rx)))               ; URBAUD
    (otherwise (call-next-method))))

(defmethod device-write ((rx uart-rx) word value)
  (case word
    (2 (setf (ldb +csr-error+ (csr rx)) 0)   ; URTAKE: consume, READY and the request drop
       (setf (ready rx) nil))
    (3 (setf (divisor (uart rx)) value))
    (otherwise (call-next-method))))

(defmethod device-poll ((rx uart-rx))
  (with-slots (input divisor pending next-arrival) (uart rx)
    (let* ((cpu (device-cpu rx))
           (now (icount cpu)))
      (when (or (not (eq (state cpu) :running))
                (zerop (mod now +clock-glance+)))
        (unless pending (setf pending (funcall input))))
      (when pending
        (cond ((zerop divisor)                           ; no timing: deliver when taken
               (unless (ready rx) (deliver rx)))
              ((>= now next-arrival)                     ; the line's cadence
               (if (ready rx)
                   (setf (ldb +csr-error+ (csr rx)) 1    ; overrun: the character is lost
                         pending nil)
                   (deliver rx))
               (setf next-arrival (+ now divisor))))))))

(defun deliver (rx)
  (with-slots (pending) (uart rx)
    (setf (buffer rx) (logand pending #o377)   ; eight bits on the line: bit 8 clear
          pending nil)
    (setf (ready rx) t)))

;;; Transmitter.

(defmethod device-reset ((tx uart-tx))
  (setf (csr tx) +uart-level+)
  (setf (slot-value (uart tx) 'ready-at) 0)
  (call-next-method)
  (setf (ready tx) t))                        ; the shifter is empty

(defmethod device-write ((tx uart-tx) word value)
  (case word
    (1 (with-slots (output divisor ready-at) (uart tx)
         (write-char (code-char (logand value #o377)) output)   ; bit 8 dropped
         (force-output output)
         (setf ready-at (+ (icount (device-cpu tx)) divisor))
         (setf (ready tx) nil)))
    (otherwise (call-next-method))))

(defmethod device-poll ((tx uart-tx))
  (when (and (not (ready tx))
             (>= (icount (device-cpu tx)) (slot-value (uart tx) 'ready-at)))
    (setf (ready tx) t)))
