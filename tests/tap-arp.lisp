;;;; tests/tap-arp.lisp -- a check of the network interface over a host
;;;; TAP, run by hand, since it needs an interface that only root can
;;;; make:
;;;;
;;;;   sudo bin/j18tap
;;;;   sbcl --non-interactive --load tests/tap-arp.lisp
;;;;
;;;; A J18 program sets up both rings, sends an ARP request for the
;;;; host's address and waits on NRCSR. The host's kernel answers by
;;;; itself, so a reply in the ring shows sending, the host, the station
;;;; address and receiving at work. The exit status is 0 if it came.

(unless (find-package :ql)
  (load (merge-pathnames "quicklisp/setup.lisp" (user-homedir-pathname))))
(push (merge-pathnames "../" (directory-namestring *load-truename*)) asdf:*central-registry*)
(ql:quickload '(:j18 :j18/debug) :silent t)

(defpackage #:j18/tap-arp
  (:use #:cl #:j18/emu #:j18/asm)
  (:shadowing-import-from #:j18/emu #:run))
(in-package #:j18/tap-arp)

(defparameter *interface* "j18tap0")
(defparameter *host* '(10 0 0 1) "The address bin/j18tap gives the host's end.")
(defparameter *ours* '(10 0 0 2))

(defun frame-words (octets)
  (loop for (left right) on octets by #'cddr
        collect (logior (ash left 9) (or right 0))))

(defun buffer-octets (memory address count)
  (loop for i from 0 below count
        for word = (aref memory (+ address (ash i -1)))
        collect (ldb (if (evenp i) (byte 8 9) (byte 8 0)) word)))

(let* ((station (coerce +net-address+ 'list))
       (request (append '(#xff #xff #xff #xff #xff #xff) station '(#x08 #x06)
                        '(0 1 8 0 6 4 0 1)                    ; Ethernet, IP, a request
                        station *ours*
                        '(0 0 0 0 0 0) *host*))
       (asm (assemble-string (format nil "~{~A~%~}"
              '("NRCSR=10200" "NRTAKE=10201" "NRBASE=10202" "NRLEN=10203"
                "NXGO=10221" "NXBASE=10222" "NXLEN=10223"
                "	.ORG 1000"
                "	MOVE R0,#3000"
                "	MOVEM R0,NRBASE"
                "	MOVE R0,#2"
                "	MOVEM R0,NRLEN"
                "	MOVE R0,#3010"
                "	MOVEM R0,NXBASE"
                "	MOVE R0,#1"
                "	MOVEM R0,NXLEN"
                "	MOVEM R0,NXGO"
                "WAIT:	SKIPL NRCSR"
                "	 JRST WAIT"
                "	MOVEM R0,NRTAKE"
                "	HALT 0"))))
       (cpu (cpu-reset (make-instance 'j18-cpu :rom nil)))
       (tap (j18/tap:open-tap *interface*))
       (memory (memory cpu)))
  (assert (null (assembly-errors asm)))
  (make-net cpu :input (lambda () (j18/tap:tap-read tap))
                :output (lambda (frame) (j18/tap:tap-write tap frame)))
  (replace memory (assembly-words asm) :start1 (assembly-origin asm))
  (replace memory '(#o42000 #o2752 #o43000 #o2752) :start1 #o3000)   ; the receive ring: two given
  (replace memory (list #o41000 (length request)) :start1 #o3010)     ; the send ring: the request
  (replace memory (frame-words request) :start1 #o41000)
  (setf (pc cpu) #o1000)
  (sleep 1/2)                                                         ; the host brings the link up
  (let* ((state (run cpu :budget 3000000))
         (count (aref memory #o3001))
         (reply (buffer-octets memory #o42000 (ldb (byte 11 0) count)))
         (answered (and (eq state :halted)
                        (logbitp 17 count)
                        (equal '(#x08 #x06) (subseq reply 12 14))
                        (equal '(0 2) (subseq reply 20 22))           ; a reply
                        (equal *host* (subseq reply 28 32)))))
    (format t "~A after ~D instructions~%" state (icount cpu))
    (format t "send descriptor ~6,'0O, receive descriptor ~6,'0O, NRMISS ~O, NRBAD ~O~%"
            (aref memory #o3011) count (read-word cpu #o10206) (read-word cpu #o10212))
    (when (logbitp 17 count)
      (format t "~{~{~2,'0X~^ ~}~%~}"
              (loop for tail on reply by (lambda (l) (nthcdr 16 l))
                    collect (subseq tail 0 (min 16 (length tail))))))
    (format t "~:[no reply from the host~;~{~D~^.~} is at ~{~2,'0X~^:~}~]~%"
            answered *host* (and answered (subseq reply 22 28)))
    (j18/tap:close-tap tap)
    (uiop:quit (if answered 0 1))))
