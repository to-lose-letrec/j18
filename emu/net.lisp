;;;; emu/net.lisp -- the network interface in the DL11 shape: a receiver
;;;; and a transmitter, each a device with a descriptor ring.
;;;; Source of truth: doc/design.md "The network interface's registers".

(in-package #:j18/emu)

;;; Receiver, block 8 at 10200: NRCSR, NRTAKE, NRBASE, NRLEN, NRPOS,
;;; NRERR, NRMISS, NRADR in three words, NRBAD.
;;; Transmitter, block 9 at 10220: NXCSR, NXGO, NXBASE, NXLEN, NXPOS, NXERR.
;;; A ring is LEN descriptors of two words at BASE, and POS is the
;;; device's place in it as an index from 0. Writing a base puts POS at 0
;;; and clears ERROR. The station address is three words in a frame's own
;;; form, two octets to a word and the first in the left half.
;;;
;;; So far the registers only: nothing is sent and nothing arrives.

(defconstant +net-block+ 8)
(defconstant +net-level+ 3)
(define-constant +net-accept+ (byte 3 7))   ; 7 broadcast, 8 every group, 9 everything
(define-constant +octet-pair+ #o377377)

(defparameter +net-address+ #(#x02 #x4a #x31 #x38 #x00 #x01)
  "The address a device has when it is given none: locally administered.")

(defclass net ()
  ((address :initarg :address :reader net-address
            :documentation "The device's own station address, six octets.")))

(defclass net-ring (device)
  ((net :initarg :net :reader net)
   (base :initform 0) (len :initform 0) (pos :initform 0) (err :initform 0)))

(defclass net-rx (net-ring)
  ((station :initform (make-array 3 :initial-element 0))
   (miss :initform 0) (bad :initform 0)))

(defclass net-tx (net-ring) ())

(defun make-net (cpu &key (address +net-address+) (block +net-block+))
  "Install a receiver at BLOCK and a transmitter at BLOCK + 1; returns the net."
  (let ((net (make-instance 'net :address address)))
    (install-device cpu (make-instance 'net-rx :cpu cpu :block block :net net))
    (install-device cpu (make-instance 'net-tx :cpu cpu :block (1+ block) :net net))
    net))

(defun address-words (address)
  "Six octets as three words in a frame's form."
  (loop for i from 0 below 6 by 2
        collect (logior (ash (aref address i) 9)
                        (aref address (1+ i)))))

;;; What the two halves share: a ring's four registers at words 2-5.

(defmethod device-reset ((ring net-ring))
  (with-slots (base len pos err) ring
    (setf base 0 len 0 pos 0 err 0))
  (call-next-method))

(defun ring-read (ring word)
  (with-slots (base len pos err) ring
    (ecase word (2 base) (3 len) (4 pos) (5 err))))

(defun ring-write (ring word value)
  "NRPOS and NRERR, and the transmitter's, are the device's to write."
  (with-slots (base len pos err) ring
    (ecase word
      (2 (setf base value  pos 0  err 0
               (ldb +csr-error+ (csr ring)) 0))
      (3 (setf len value)))))

;;; Receiver.

(defmethod device-reset ((rx net-rx))
  (setf (csr rx) +net-level+)
  (with-slots (station miss bad) rx
    (replace station (address-words (net-address (net rx))))
    (setf miss 0 bad 0))
  (call-next-method))

(defmethod device-read ((rx net-rx) word)
  (with-slots (station miss bad) rx
    (case word
      (0 (csr rx))
      ((2 3 4 5) (ring-read rx word))
      (6 miss)
      ((7 8 9) (aref station (- word 7)))
      (10 bad)
      (otherwise 0))))                    ; NRTAKE, 13-17

(defmethod device-write ((rx net-rx) word value)
  (with-slots (station) rx
    (case word
      (0 (setf (ldb +net-accept+ (csr rx)) (ldb +net-accept+ value))
         (call-next-method))
      (1 (setf (ready rx) nil))           ; NRTAKE, whatever is written
      ((2 3) (ring-write rx word value))
      ((7 8 9) (setf (aref station (- word 7)) (logand value +octet-pair+)))
      (otherwise nil))))                  ; the device's own words and 13-17: ignored

;;; Transmitter.

(defmethod device-reset ((tx net-tx))
  (setf (csr tx) (dpb 1 +csr-ready+ +net-level+))
  (call-next-method))

(defmethod device-read ((tx net-tx) word)
  (case word
    (0 (csr tx))
    ((2 3 4 5) (ring-read tx word))
    (otherwise 0)))                       ; NXGO, 6-17

(defmethod device-write ((tx net-tx) word value)
  (case word
    (0 (call-next-method))
    ((2 3) (ring-write tx word value))
    (otherwise nil)))                     ; NXGO for now, the device's own words and 6-17: ignored
