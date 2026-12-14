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
;;; A descriptor is a buffer's word address and a count word: 0 empty,
;;; non-zero with bit 17 clear given, the octets in the low 11 bits, and
;;; bit 17 set done, with bit 16 beside it when the frame went wrong.
;;;
;;; A frame here is an octet vector as it is on the wire less the frame
;;; check. OUTPUT is a function called with each frame sent. INPUT is a
;;; function returning the next frame that has arrived, or nil. The
;;; receiver asks it for one frame at a time, so a burst reaches the ring
;;; as it would from a wire, and asks once every GLANCE instructions
;;; while the processor runs, as the UART asks its host, and at every
;;; poll while it waits. LATENCY is the instructions a frame takes to
;;; send, 0 at once, as the disk's is.

(defconstant +net-block+ 8)
(defconstant +net-level+ 3)
(define-constant +net-accept+ (byte 3 7))   ; 7 broadcast, 8 every group, 9 everything
(define-constant +octet-pair+ #o377377)
(define-constant +descriptor-done+   (byte 1 17))
(define-constant +descriptor-fail+   (byte 1 16))
(define-constant +descriptor-octets+ (byte 11 0))
(defconstant +frame-header+ 14)
(defconstant +frame-least+ 60)
(defconstant +frame-most+ 1514)

(defparameter +net-errors+ '((:ring-past-memtop . 1) (:buffer-past-memtop . 2)))

(defparameter +net-address+ #(#x02 #x4a #x31 #x38 #x00 #x01)
  "The address a device has when it is given none: locally administered.")

(defclass net ()
  ((address :initarg :address :reader net-address
            :documentation "The device's own station address, six octets.")
   (input :initarg :input :initform (constantly nil) :accessor net-input)
   (output :initarg :output :initform (constantly nil) :accessor net-output)
   (latency :initarg :latency :initform 0 :accessor net-latency)
   (glance :initarg :glance :initform +clock-glance+ :accessor net-glance)))

(defclass net-ring (device)
  ((net :initarg :net :reader net)
   (base :initform 0) (len :initform 0) (pos :initform 0) (err :initform 0)))

(defclass net-rx (net-ring)
  ((station :initform (make-array 3 :initial-element 0))
   (miss :initform 0) (bad :initform 0)))

(defclass net-tx (net-ring)
  ((left :initform 0 :documentation "Descriptors it may still look at before it stops.")
   (due :initform nil :documentation "The frame at the position has had its time.")
   (done-at :initform 0)))

(defun make-net (cpu &key (address +net-address+) (input (constantly nil))
                          (output (constantly nil)) (latency 0) (glance +clock-glance+)
                          (block +net-block+))
  "Install a receiver at BLOCK and a transmitter at BLOCK + 1; returns the net."
  (let ((net (make-instance 'net :address address :input input :output output
                                 :latency latency :glance glance)))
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

;;; A ring in memory. The device reads and writes physical memory as
;;; memory, as the disk does, and leaves ROM as it is.

(defun ring-fault (ring failure)
  "The set-up is wrong: ERROR, and the error word says how."
  (with-slots (err) ring
    (setf err (cdr (assoc failure +net-errors+))
          (ldb +csr-error+ (csr ring)) 1)))

(defun ring-faulted-p (ring)
  (= 1 (ldb +csr-error+ (csr ring))))

(defun ring-in-memory-p (ring)
  (with-slots (base len) ring
    (<= (+ base (* 2 len) -1) (memtop (device-cpu ring)))))

(defun descriptor-address (ring)
  (with-slots (base pos) ring
    (+ base (* 2 pos))))

(defun finish-descriptor (ring octets &key failed)
  "Mark the descriptor at the position done and move to the next."
  (with-slots (len pos) ring
    (let ((cpu (device-cpu ring))
          (count-address (1+ (descriptor-address ring))))
      (unless (rom-p cpu count-address)
        (setf (aref (memory cpu) count-address)
              (dpb (if failed 1 0) +descriptor-fail+
                   (dpb 1 +descriptor-done+ octets)))))
    (setf pos (mod (1+ pos) len))))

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

(defun station-octets (rx)
  (with-slots (station) rx
    (loop for word across station
          collect (ldb (byte 8 9) word)
          collect (ldb (byte 8 0) word))))

(defun accepted-p (rx frame)
  "Is FRAME for this station, by its first six octets and the accept bits?"
  (let ((accept (ldb +net-accept+ (csr rx))))
    (or (logbitp 2 accept)                                    ; everything
        (and (logbitp 1 accept) (oddp (aref frame 0)))        ; every group address, broadcast among them
        (and (logbitp 0 accept)
             (loop for i from 0 below 6 always (= #xff (aref frame i))))
        (loop for i from 0 below 6
              for octet in (station-octets rx)
              always (= octet (aref frame i))))))

(defun store-frame (cpu address frame octets)
  "The first OCTETS octets of FRAME into the buffer at ADDRESS, bit 8 of
each byte clear and the right half of an odd last word zero."
  (loop with memory = (memory cpu)
        for i from 0 below octets by 2
        for a from address
        unless (rom-p cpu a)
          do (setf (aref memory a)
                   (logior (ash (aref frame i) 9)
                           (if (< (1+ i) octets) (aref frame (1+ i)) 0)))))

(defun receive-frame (rx frame &key damaged)
  "FRAME has arrived, DAMAGED if its check failed. A receiver that is off
or stopped sees nothing. A damaged frame, a runt and one longer than a
frame may be are dropped and counted in NRBAD; one not for this station
is passed over; one with no descriptor given is dropped and counted in
NRMISS. Otherwise it goes to the descriptor at the position, cut to the
capacity given and marked failed if it was longer, and READY is set."
  (with-slots (len pos miss bad) rx
    (let* ((cpu (device-cpu rx))
           (memory (memory cpu))
           (length (length frame)))
      (cond ((or (zerop len) (ring-faulted-p rx))
             nil)
            ((or damaged (not (<= +frame-least+ length +frame-most+)))
             (setf bad (logand #o777777 (1+ bad))))
            ((not (accepted-p rx frame))
             nil)
            ((not (ring-in-memory-p rx))
             (ring-fault rx :ring-past-memtop)
             (setf (ready rx) t))
            (t
             (when (>= pos len) (setf pos 0))       ; the ring was shortened under it
             (let* ((descriptor (descriptor-address rx))
                    (buffer (aref memory descriptor))
                    (count (aref memory (1+ descriptor)))
                    (capacity (ldb +descriptor-octets+ count))
                    (octets (min length capacity)))
               (cond ((or (zerop count) (= 1 (ldb +descriptor-done+ count)))
                      (setf miss (logand #o777777 (1+ miss))))
                     ((> (+ buffer (ceiling capacity 2) -1) (memtop cpu))
                      (ring-fault rx :buffer-past-memtop)
                      (setf (ready rx) t))
                     (t
                      (store-frame cpu buffer frame octets)
                      (finish-descriptor rx octets :failed (> length capacity))
                      (setf (ready rx) t)))))))))

(defmethod device-poll ((rx net-rx))
  (let ((cpu (device-cpu rx))
        (net (net rx)))
    (when (or (not (eq (state cpu) :running))
              (zerop (mod (icount cpu) (net-glance net))))
      (let ((frame (funcall (net-input net))))
        (when frame (receive-frame rx frame))))))

;;; Transmitter.

(defmethod device-reset ((tx net-tx))
  (setf (csr tx) (dpb 1 +csr-ready+ +net-level+))
  (with-slots (left due) tx
    (setf left 0 due nil))
  (call-next-method))

(defun frame-octets (cpu address octets)
  "The frame of OCTETS octets in the buffer at ADDRESS, bit 8 of each
byte ignored, filled out with zeros to the least a frame may be."
  (loop with memory = (memory cpu)
        with frame = (make-array (max octets +frame-least+)
                                 :element-type '(unsigned-byte 8) :initial-element 0)
        for i from 0 below octets
        for word = (aref memory (+ address (ash i -1)))
        do (setf (aref frame i) (ldb (if (evenp i) (byte 8 9) (byte 8 0)) word))
        finally (return frame)))

(defun transmit (tx)
  "Send from the position until a descriptor is not given, the set-up is
found wrong, or a frame must wait out its time. READY is set when the
device stops and clear while a frame waits. One look takes at most the
whole ring once, so a ring that cannot be marked done is not sent forever."
  (with-slots (net len pos left due done-at) tx
    (loop with cpu = (device-cpu tx)
          with memory = (memory cpu)
          do (when (or (zerop left) (zerop len))
               (return (setf (ready tx) t)))
             (unless (ring-in-memory-p tx)
               (ring-fault tx :ring-past-memtop)
               (return (setf (ready tx) t)))
             (when (>= pos len) (setf pos 0))       ; the ring was shortened under it
             (let* ((descriptor (descriptor-address tx))
                    (buffer (aref memory descriptor))
                    (count (aref memory (1+ descriptor)))
                    (octets (ldb +descriptor-octets+ count)))
               (when (or (zerop count) (= 1 (ldb +descriptor-done+ count)))
                 (return (setf (ready tx) t)))
               (decf left)
               (cond ((not (<= +frame-header+ octets +frame-most+))
                      (finish-descriptor tx octets :failed t))
                     ((> (+ buffer (ceiling octets 2) -1) (memtop cpu))
                      (ring-fault tx :buffer-past-memtop)
                      (return (setf (ready tx) t)))
                     ((and (plusp (net-latency net)) (not due))
                      (incf left)                    ; it is looked at again when its time is up
                      (setf done-at (+ (icount cpu) (net-latency net))
                            (ready tx) nil)
                      (return))
                     (t
                      (setf due nil)
                      (funcall (net-output net) (frame-octets cpu buffer octets))
                      (finish-descriptor tx octets)))))))

(defmethod device-poll ((tx net-tx))
  (with-slots (due done-at) tx
    (when (and (not (ready tx)) (>= (icount (device-cpu tx)) done-at))
      (setf due t)
      (transmit tx))))

(defmethod device-read ((tx net-tx) word)
  (case word
    (0 (csr tx))
    ((2 3 4 5) (ring-read tx word))
    (otherwise 0)))                       ; NXGO, 6-17

(defmethod device-write ((tx net-tx) word value)
  (case word
    (0 (call-next-method))
    (1 (unless (ring-faulted-p tx)        ; NXGO, whatever is written; stopped until a base is written
         (with-slots (len left) tx
           (setf left len))               ; while it is sending, this is all: it looks once more
         (when (ready tx) (transmit tx))))
    ((2 3) (ring-write tx word value))
    (otherwise nil)))                     ; the device's own words and 6-17: ignored
