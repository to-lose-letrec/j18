;;;; emu/device.lisp -- the I/O page, the device protocol, and the two
;;;; processor devices, APR and PI.
;;;; Source of truth: doc/design.md "I/O model" (the page, blocks and the
;;;; CSR, the UART) and "Processor devices, in place of SPEC".

(in-package #:j18/emu)

;;; A device is a 16-word block. Word 0 is its CSR: READY at 17 and
;;; ERROR at 16 belong to the device, interrupt enable at 6 and the
;;; level at 0-2 to software, and a write touches only those two. The
;;; rest of the block is the device's own.

(define-constant +csr-ready+  (byte 1 17))
(define-constant +csr-error+  (byte 1 16))
(define-constant +csr-enable+ (byte 1 6))
(define-constant +csr-level+  (byte 3 0))

;; As this is relevant to both UART and clock, it is set here.
(defconstant +clock-glance+ 1024
  "Instructions between looks at the host's time while the processor runs.")

(defclass device ()
  ((cpu :reader device-cpu :initarg :cpu)
   (block-number :reader device-block :initarg :block)
   (csr :accessor csr :initform 0)))

(defgeneric device-read (device word)
  (:documentation "WORD, 0-15, of the block as a value. Never a side effect."))
(defgeneric device-write (device word value)
  (:documentation "Store VALUE at WORD, 0-15, of the block; what that does is the device's."))
(defgeneric device-poll (device)
  (:documentation "Between instructions: bring host events into the device."))

(defmethod device-read ((device device) word)
  (if (zerop word) (csr device) 0))

(defmethod device-write ((device device) word value)
  "The CSR's enable and level. A store into any other word is ignored."
  (when (zerop word)
    (setf (ldb +csr-enable+ (csr device)) (ldb +csr-enable+ value)
          (ldb +csr-level+ (csr device))  (ldb +csr-level+ value))
    (refresh-requests (device-cpu device))))

(defmethod device-poll ((device device))
  nil)

(defmethod device-reset ((device device))
  (setf (ldb +csr-enable+ (csr device)) 0)
  (refresh-requests (device-cpu device)))

;;; Requests. A device requests its level while READY and enabled. irq
;;; is recomputed as the OR over every device whenever a READY or a CSR
;;; changes, so two devices on one level and a late enable come out right.

(defun ready (device)
  (= 1 (ldb +csr-ready+ (csr device))))

(defun (setf ready) (flag device)
  "The one way a device raises or drops its line."
  (setf (ldb +csr-ready+ (csr device)) (if flag 1 0))
  (refresh-requests (device-cpu device))
  flag)

(defun requesting-p (device)
  (and (ready device) (= 1 (ldb +csr-enable+ (csr device)))))

(defun refresh-requests (cpu)
  (setf (irq cpu)
        (loop with mask = 0
              for device across (devices cpu)
              when (and device (requesting-p device))
                do (setf mask (logior mask (ash 1 (ldb +csr-level+ (csr device)))))
              finally (return (logand mask #xfe)))))   ; level 0 is no level

;;; The page. An absent block reads zero and ignores a write.

(defun install-device (cpu device)
  (setf (aref (devices cpu) (device-block device)) device)
  (device-reset device)
  device)

(defun block-device (cpu physical)
  (aref (devices cpu) (ash (- physical +io-base+) -4)))

(defun io-read (cpu physical)
  (let ((device (block-device cpu physical)))
    (if device (device-read device (logand physical 15)) 0)))

(defun io-write (cpu physical value)
  (let ((device (block-device cpu physical)))
    (when device (device-write device (logand physical 15) value))
    value))

;;; Called before every instruction, so the table is declared for what it
;;; is: the walk is then 256 loads and tests, not 256 calls.
(defun poll-devices (cpu)
  (let ((devices (devices cpu)))
    (declare (type (simple-vector 256) devices))
    (dotimes (i 256)
      (let ((device (svref devices i)))
        (when device (device-poll device))))))

;;; APR, the top block, 17760. Word 0: the fault kind in bits 0-2 (0 none,
;;; 1 fetch, 2 read, 3 write, 4 protected, 5 nonexistent, 6 bad map); bit 8 written 1
;;; resets the machine. Word 1: the fault address. 2 LBASE, 3 LLIM, 4 HBASE,
;;; 5 HLIM with the protect bit at 17, where a 17-bit limit leaves room.
;;; 6 MEMTOP, read-only: the address of the last word of natural memory,
;;; which the ROM reads at cold start in place of probing. 7 NPAGES,
;;; read-only: the number of 512-word pages of physical memory. 8 MODE: bit 0
;;; for the low half and bit 1 for the high, clear for a segment and set for
;;; a page map; the other bits read zero. The APR has no
;;; READY and no level: it never interrupts.

(defconstant +apr-block+ 255)
(defconstant +pi-block+  254)
(define-constant +apr-reset+ (byte 1 8))
(define-constant +apr-hprot+ (byte 1 17))

(defparameter +fault-codes+ '((nil . 0) (:fetch . 1) (:read . 2) (:write . 3) (:protected . 4) (:nonexistent . 5) (:bad-map . 6)))

(defclass apr (device) ()
  (:default-initargs :block +apr-block+))

(defmethod device-read ((apr apr) word)
  (let ((cpu (device-cpu apr)))
    (case word
      (0 (cdr (assoc (fault-kind cpu) +fault-codes+)))
      (1 (fault-addr cpu))
      (2 (lbase cpu))
      (3 (llim cpu))
      (4 (hbase cpu))
      (5 (dpb (if (hprot cpu) 1 0) +apr-hprot+ (hlim cpu)))
      (6 (memtop cpu))
      (7 (npages cpu))
      (8 (apr-mode cpu))
      (otherwise 0))))

(defmethod device-write ((apr apr) word value)
  (let ((cpu (device-cpu apr)))
    (case word
      (0 (when (= 1 (ldb +apr-reset+ value)) (cpu-reset cpu)))
      (1 (setf (fault-addr cpu) value))
      (2 (setf (lbase cpu) value))
      (3 (setf (llim cpu) value))
      (4 (setf (hbase cpu) value))
      (5 (setf (hlim cpu) (ldb (byte 17 0) value)
               (hprot cpu) (= 1 (ldb +apr-hprot+ value))))
      (8 (setf (apr-mode cpu) (ldb (byte 2 0) value)))
      (otherwise nil))))                  ; MEMTOP, NPAGES, 11-17: ignored

(defmethod device-reset ((apr apr))
  nil)

;;; PI, the block below it, 17740. Word 0: enabled levels at bits 1-7,
;;; pending levels at bits 11-17 (bit 10+n), so SKIPL PI is "level 7
;;; pending"; a write sets the enable mask only. Word 1 ISP. Word 2 ISPLIM.
;;; Like APR it never interrupts on its own behalf.

(defclass pi-device (device) ()
  (:default-initargs :block +pi-block+))

(defmethod device-read ((device pi-device) word)
  (let ((cpu (device-cpu device)))
    (case word
      (0 (logior (pi-enable cpu) (ash (irq cpu) 10)))
      (1 (isp cpu))
      (2 (isplim cpu))
      (otherwise 0))))

(defmethod device-write ((device pi-device) word value)
  (let ((cpu (device-cpu device)))
    (case word
      (0 (setf (pi-enable cpu) (logand value #xfe)))
      (1 (setf (isp cpu) value))
      (2 (setf (isplim cpu) value))
      (otherwise nil))))                  ; 3-17: ignored

(defmethod device-reset ((device pi-device))
  nil)

;;; Every machine is born with its two processor devices.
(defmethod initialize-instance :after ((cpu j18-cpu) &key)
  (install-device cpu (make-instance 'apr :cpu cpu))
  (install-device cpu (make-instance 'pi-device :cpu cpu)))
