;;;; isa/dense.lisp -- the dense layout: 18-bit words in 8-bit files.
;;;; Source of truth: doc/design.md "CF and IDE storage", the dense
;;;; layout settled 2026-10-25. Nine octets hold four words: each word's
;;;; two halves contribute their low eight bits as octets, in order, and
;;;; a ninth byte gathers the eight ninth bits, the first word's two at
;;;; the top, left half's before right half's. Every image the assembler
;;;; writes and the emulator loads is in this layout.

(in-package #:j18/isa)

(defconstant +group-words+ 4)
(defconstant +group-octets+ 9)

(defun ninth-bits (word)
  "The two bits the octets leave out: bit 17 then bit 8."
  (logior (ash (ldb (byte 1 17) word) 1) (ldb (byte 1 8) word)))

(defun pack-words (words)
  "WORDS, a sequence, as a vector of octets in the dense layout. A short
final group is padded with zero words; the image's own length says where
it ends."
  (let* ((count (* +group-words+ (ceiling (length words) +group-words+)))
         (padded (replace (make-array count :initial-element 0) words))
         (octets (make-array (* +group-octets+ (/ count +group-words+))
                             :element-type '(unsigned-byte 8)))
         (out 0))
    (loop for group from 0 below count by +group-words+
          do (let ((ninth 0))
               (loop for i from group below (+ group +group-words+)
                     for word = (aref padded i)
                     do (setf (aref octets out) (ldb (byte 8 9) word)
                              (aref octets (1+ out)) (ldb (byte 8 0) word)
                              out (+ out 2)
                              ninth (logior (ash ninth 2) (ninth-bits word))))   ; built from the bottom
               (setf (aref octets out) ninth
                     out (1+ out))))
    octets))

(defun unpack-octets (octets)
  "The words an octet sequence in the dense layout holds, as a vector.
The length must be a multiple of nine."
  (unless (zerop (mod (length octets) +group-octets+))
    (error "A dense image is a multiple of ~D octets; this one is ~D." +group-octets+ (length octets)))
  (let* ((groups (/ (length octets) +group-octets+))
         (words (make-array (* groups +group-words+) :element-type 'word))
         (in 0))
    (loop for group from 0 below groups
          do (let ((ninth (elt octets (+ in 8))))
               (loop for i from 0 below +group-words+
                     for pair = (ldb (byte 2 (- 6 (* 2 i))) ninth)   ; the first word's at the top
                     do (setf (aref words (+ (* group +group-words+) i))
                              (logior (ash (ldb (byte 1 1) pair) 17)
                                      (ash (elt octets in) 9)
                                      (ash (ldb (byte 1 0) pair) 8)
                                      (elt octets (1+ in)))
                              in (+ in 2)))
               (incf in)))
    words))
