;;;; emu/disk.lisp -- the disk controller: one register front for every
;;;; medium, here an image file in the dense layout.
;;;; Source of truth: doc/design.md "The disk controller".

(in-package #:j18/emu)

;;; Block 4 at 10100. Word 0, DKCSR: READY at 17 while idle, ERROR at 16
;;; when the last command failed, PRESENT at 15 while there is a medium,
;;; interrupt enable at 6 and the level in 0-2, 5 by default. Word 1,
;;; DKCMD, is the go word: 1 reads, 2 writes, and it reads 0; a command
;;; written while READY is clear is ignored, and so is any other value.
;;; Word 2 DKBLK, the block; word 3 reserved; word 4 DKADDR, the DMA word
;;; address; word 5 DKCNT, 1-2048 words; word 6 DKERR, why ERROR is set;
;;; word 7 DKSIZE, the capacity in blocks. A transfer leaves DKBLK, DKADDR
;;; and DKCNT as written. A command latches the three when it is written,
;;; so storing into them while READY is clear changes what DDT shows, not
;;; the transfer under way.
;;;
;;; Block n is the 4,608 octets at 4,608 n, so an image file is a card
;;; copied byte for byte. DMA moves whole words to and from physical
;;; memory as memory, never through the I/O page's devices. READY stays
;;; clear for LATENCY instructions after a command and the transfer
;;; happens when it returns, so a program that reads the buffer before
;;; READY sees the old words; 0 is at once.

(defconstant +disk-block+ 4)
(defconstant +disk-level+ 5)
(defconstant +block-words+ 2048)
(defconstant +block-octets+ (* 9 (/ +block-words+ 4)))
(defconstant +disk-max-blocks+ (expt 2 18))
(define-constant +disk-present+ (byte 1 15))

(defparameter +disk-errors+
  '((:no-medium . 1) (:out-of-range . 2) (:bad-count . 3) (:read-failed . 4)
    (:write-failed . 5) (:write-protected . 6) (:past-memtop . 7)))

(defclass disk (device)
  ((octets :initarg :octets :initform nil :accessor disk-octets
           :documentation "The medium, an octet vector, or nil for none.")
   (path :initarg :path :initform nil :reader disk-path
         :documentation "The image file a write goes through to, or nil.")
   (read-only :initarg :read-only :initform nil :reader disk-read-only)
   (latency :initarg :latency :initform 0 :accessor disk-latency)
   (dkblk :initform 0) (dkaddr :initform 0) (dkcnt :initform 0) (dkerr :initform 0)
   (pending :initform nil) (done-at :initform 0))
  (:default-initargs :block +disk-block+))

(defun disk-size (disk)
  (let ((octets (disk-octets disk)))
    (if octets (min +disk-max-blocks+ (floor (length octets) +block-octets+)) 0)))

(defmethod device-reset ((disk disk))
  (with-slots (dkblk dkaddr dkcnt dkerr pending) disk
    (setf dkblk 0 dkaddr 0 dkcnt 0 dkerr 0 pending nil))
  (setf (csr disk) (dpb 1 +csr-ready+ +disk-level+))
  (call-next-method))

(defmethod device-read ((disk disk) word)
  (with-slots (dkblk dkaddr dkcnt dkerr) disk
    (case word
      (0 (dpb (if (disk-octets disk) 1 0) +disk-present+ (csr disk)))
      (2 dkblk)
      (4 dkaddr)
      (5 dkcnt)
      (6 dkerr)
      (7 (disk-size disk))
      (otherwise 0))))                    ; DKCMD, the reserved word, 10-17

(defmethod device-write ((disk disk) word value)
  (with-slots (dkblk dkaddr dkcnt pending done-at) disk
    (case word
      (0 (call-next-method))
      (1 (when (and (ready disk) (member value '(1 2)))
           (let ((command (if (= value 1) :read :write)))
             (if (zerop (disk-latency disk))
                 (perform-transfer disk command dkblk dkaddr dkcnt)
                 (setf pending (list command dkblk dkaddr dkcnt)
                       done-at (+ (icount (device-cpu disk)) (disk-latency disk))
                       (ready disk) nil)))))
      (2 (setf dkblk value))
      (4 (setf dkaddr value))
      (5 (setf dkcnt value))
      (otherwise nil))))                  ; the reserved word, DKERR, DKSIZE, 10-17: ignored

(defmethod device-poll ((disk disk))
  (with-slots (pending done-at) disk
    (when (and pending (>= (icount (device-cpu disk)) done-at))
      (let ((latched pending))
        (setf pending nil)
        (apply #'perform-transfer disk latched)
        (setf (ready disk) t)))))

(defun transfer-error (disk command blk addr count)
  "Why COMMAND cannot run on these registers, or nil."
  (cond ((null (disk-octets disk)) :no-medium)
        ((and (eq command :write) (disk-read-only disk)) :write-protected)
        ((>= blk (disk-size disk)) :out-of-range)
        ((not (<= 1 count +block-words+)) :bad-count)
        ((> (+ addr count -1) (memtop (device-cpu disk))) :past-memtop)))

(defun perform-transfer (disk command blk addr count)
  "Run COMMAND now on the latched registers: move the words, or set ERROR
and DKERR."
  (with-slots (dkerr) disk
    (setf dkerr 0
          (ldb +csr-error+ (csr disk)) 0)
    (let ((failure (or (transfer-error disk command blk addr count)
                       (if (eq command :read)
                           (disk-read disk blk addr count)
                           (disk-write disk blk addr count)))))
      (when failure
        (setf dkerr (cdr (assoc failure +disk-errors+))
              (ldb +csr-error+ (csr disk)) 1)))))

(defun disk-read (disk blk addr count)
  (let* ((start (* blk +block-octets+))
         (words (unpack-octets (subseq (disk-octets disk) start (+ start +block-octets+)))))
    (loop with cpu = (device-cpu disk)
          with memory = (memory cpu)
          for i below count
          for a = (+ addr i)
          unless (rom-p cpu a) do (setf (aref memory a) (aref words i)))
    nil))

(defun disk-write (disk blk addr count)
  "The words, zero-filled to a whole block, into the medium and through to
the image file; :write-failed if the file refuses them."
  (let* ((words (replace (make-array +block-words+ :initial-element 0)
                         (memory (device-cpu disk)) :start2 addr :end2 (+ addr count)))
         (octets (pack-words words))
         (start (* blk +block-octets+)))
    (handler-case
        (progn
          (when (disk-path disk)
            (with-open-file (out (disk-path disk) :direction :output :element-type '(unsigned-byte 8)
                                                  :if-exists :overwrite)
              (file-position out start)
              (write-sequence octets out)))
          (replace (disk-octets disk) octets :start1 start)
          nil)
      (file-error () :write-failed))))

(defun make-disk (cpu &key octets path read-only (latency 0) (block +disk-block+))
  "Install a disk controller at BLOCK. The medium is OCTETS, or the image
file at PATH, read-only when the host will not let it be written; neither
is an empty drive, PRESENT clear. Returns the disk."
  (let ((read-only read-only))
    (when (and path (not octets))
      (with-open-file (in path :element-type '(unsigned-byte 8))
        (setf octets (make-array (file-length in) :element-type '(unsigned-byte 8)))
        (read-sequence octets in))
      (unless read-only
        (setf read-only (null (ignore-errors
                               (with-open-file (out path :direction :output :element-type '(unsigned-byte 8)
                                                         :if-exists :append)
                                 t))))))
    (install-device cpu (make-instance 'disk :cpu cpu :block block :octets octets :path path
                                             :read-only read-only :latency latency))))
