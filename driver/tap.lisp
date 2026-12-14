;;;; driver/tap.lisp -- the network adapter for a Linux host: a TAP
;;;; interface, through which the host's kernel and this program pass
;;;; whole Ethernet frames, with no frame check, by read and write.
;;;; The interface must exist already and be owned by the user, which
;;;; bin/j18tap sees to; attaching to it then needs no privilege.
;;;; This is host code, and nothing in emu/ knows of it: the emulator's
;;;; device is given two functions, one frame in and one frame out.

(defpackage #:j18/tap
  (:use #:cl)
  (:export #:open-tap #:close-tap #:tap-read #:tap-write #:tap-error #:interface-request
           #:as-from-a-wire))

(in-package #:j18/tap)

(define-condition tap-error (error)
  ((message :initarg :message :reader tap-error-message))
  (:report (lambda (c s) (write-string (tap-error-message c) s))))

(defconstant +name-most+ 15 "The longest name an interface may have.")
(defconstant +request-octets+ 40 "The size of the kernel's struct ifreq.")
(defconstant +frame-room+ 2048 "More than any frame; a read takes one whole frame.")
(defconstant +frame-least+ 60 "The least a frame is on a wire, less its check.")

(defun as-from-a-wire (frame)
  "FRAME, filled out with zeros to the least a frame may be. A host hands
a TAP its short frames as they are, an ARP reply being 42 octets, because
the padding is the work of the card it takes the TAP to be. The J18's
device counts a shorter frame as a runt, which on a wire it would be."
  (if (>= (length frame) +frame-least+)
      frame
      (replace (make-array +frame-least+ :element-type '(unsigned-byte 8) :initial-element 0)
               frame)))

(defun interface-request (name)
  "The kernel's struct ifreq asking for the TAP called NAME with frames
as they are: the name in the first sixteen octets, ended by a zero, and
after it the flags IFF_TAP and IFF_NO_PI as a short, low octet first."
  (unless (and (<= 1 (length name) +name-most+)
               (every (lambda (c) (< 32 (char-code c) 127)) name))
    (error 'tap-error :message (format nil "~A is not the name of an interface" name)))
  (let ((request (make-array +request-octets+ :element-type '(unsigned-byte 8) :initial-element 0)))
    (replace request (map 'vector #'char-code name))
    (setf (aref request 16) #x02          ; IFF_TAP    0x0002
          (aref request 17) #x10)         ; IFF_NO_PI  0x1000
    request))

(defstruct tap
  fd
  (buffer (make-array +frame-room+ :element-type '(unsigned-byte 8))))

#+(and sbcl linux)
(progn
  (defconstant +tunsetiff+ #x400454ca)
  (defconstant +open-flags+ (logior 2 #o4000))    ; O_RDWR, O_NONBLOCK

  (defun open-tap (name)
    "Attach to the TAP interface NAME; a tap, or a TAP-ERROR saying why not."
    (let ((request (interface-request name)))
      (multiple-value-bind (fd errno) (sb-unix:unix-open "/dev/net/tun" +open-flags+ 0)
        (unless fd
          (error 'tap-error :message (format nil "/dev/net/tun: ~A" (sb-int:strerror errno))))
        (let ((result (sb-sys:with-pinned-objects (request)
                        (sb-alien:alien-funcall
                         (sb-alien:extern-alien "ioctl" (function sb-alien:int sb-alien:int
                                                                  sb-alien:unsigned-long
                                                                  sb-sys:system-area-pointer))
                         fd +tunsetiff+ (sb-sys:vector-sap request)))))
          (when (minusp result)
            (let ((errno (sb-alien:get-errno)))
              (sb-unix:unix-close fd)
              (error 'tap-error
                     :message (format nil "~A: ~A; bin/j18tap, run as root, makes the interface"
                                      name (sb-int:strerror errno))))))
        (make-tap :fd fd))))

  (defun close-tap (tap)
    (sb-unix:unix-close (tap-fd tap)))

  (defun tap-read (tap)
    "The next frame the host has sent, an octet vector, or nil when none waits."
    (let* ((buffer (tap-buffer tap))
           (count (sb-sys:with-pinned-objects (buffer)
                    (sb-unix:unix-read (tap-fd tap) (sb-sys:vector-sap buffer) (length buffer)))))
      (and count (plusp count) (as-from-a-wire (subseq buffer 0 count)))))

  (defun tap-write (tap frame)
    "Hand FRAME to the host as though it had arrived. A frame the host
will not take is lost, as one is on a wire."
    (let ((octets (coerce frame '(simple-array (unsigned-byte 8) (*)))))
      (sb-unix:unix-write (tap-fd tap) octets 0 (length octets))
      nil)))

#-(and sbcl linux)
(progn
  (defun open-tap (name)
    (error 'tap-error :message (format nil "~A: this host has no TAP adapter" name)))
  (defun close-tap (tap) (declare (ignore tap)) nil)
  (defun tap-read (tap) (declare (ignore tap)) nil)
  (defun tap-write (tap frame) (declare (ignore tap frame)) nil))
