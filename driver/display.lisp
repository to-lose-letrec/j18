;;;; driver/display.lisp -- the display: a DEC Type 340, as a J18 device.
;;;; The display itself is C, dis340.c, taken from aap's PDP-6 emulator,
;;;; and its picture is drawn by his p7sim, a program of its own that
;;;; dials in. Both are reached through libdis340.so, which is built
;;;; apart from this repository: "make lisp" in the dis340 directory.
;;;; This is host code, and nothing in emu/ knows of it.

(defpackage #:j18/display
  (:use #:cl)
  (:export #:display #:make-display #:close-display #:display-error
           #:library-path #:display-attached-p #:display-dots
           #:+display-block+ #:+display-level+ #:+display-port+
           #:+dpcsr+ #:+dpgo+ #:+dpaddr+ #:+dpcnt+ #:+dpx+ #:+dpy+ #:+dperr+))

(in-package #:j18/display)

;;; Block 10 at 10240. Word 0, DPCSR: READY at 17 while no list is being
;;; drawn, ERROR at 16, STOP at 15, XEDGE at 14, YEDGE at 13 and PEN at
;;; 12 saying why the last one ended, interrupt enable at 6 and the level
;;; in 0-2, 2 by default. Word 1, DPGO, is the go word: 1 starts a list,
;;; 2 resumes one, 3 halts, and it reads 0; 1 and 2 are ignored while
;;; READY is clear. Word 2 DPADDR, the list's word address; word 3 DPCNT,
;;; the most words to fetch before giving up with ERROR; words 4 and 5,
;;; DPX and DPY, the beam, read-only; word 6 DPERR, why ERROR is set.
;;;
;;; A list is words in the 340's own format, fetched by DMA from physical
;;; memory as memory, never through the I/O page's devices; a word past
;;; MEMTOP reads zero. The display runs on the host's time and no other:
;;; a list takes as long as it took a 340, and a machine that is stopped
;;; stops the picture with it.

(defconstant +display-block+ 10)
(defconstant +display-level+ 2)
(defconstant +display-port+ 3400 "p7sim's own.")
(defconstant +dpcsr+ 0)
(defconstant +dpgo+ 1)
(defconstant +dpaddr+ 2)
(defconstant +dpcnt+ 3)
(defconstant +dpx+ 4)
(defconstant +dpy+ 5)
(defconstant +dperr+ 6)

(defconstant +ticks-per-second+ 10000000 "The display counts time in ticks of 100 ns.")
(defconstant +most-ticks+ (floor +ticks-per-second+ 10)
  "The most time one poll makes up: a machine back from a stop does not
draw all that it missed.")

(define-condition display-error (error)
  ((message :initarg :message :reader display-error-message))
  (:report (lambda (c s) (write-string (display-error-message c) s))))

(defun library-path ()
  "Where libdis340.so is: what J18_DIS340 names, or the dis340 directory
beside this repository."
  (let ((named (uiop:getenv "J18_DIS340")))
    (if (and named (plusp (length named)))
        (pathname named)
        (asdf:system-relative-pathname "j18" "../dis340/lisp/libdis340.so"))))

#+(and sbcl linux)
(progn
  (defvar *loaded* nil "The library's path once it is loaded.")

  (defun load-library ()
    (unless *loaded*
      (let ((path (library-path)))
        (unless (probe-file path)
          (error 'display-error
                 :message (format nil "~A: no display library; make lisp in the dis340 directory, or name it in J18_DIS340"
                                  (namestring path))))
        (handler-case (sb-alien:load-shared-object (truename path) :dont-save t)
          (error (e)
            (error 'display-error :message (format nil "~A: ~A" (namestring path) e))))
        (setf *loaded* path))))

  ;; The library comes at run time, when --display asks for it, so each
  ;; function is found by name on its first call and not when this file
  ;; is loaded.
  (defmacro define-foreign (name foreign result &rest arguments)
    (let ((address (gensym "ADDRESS")))
      `(let ((,address nil))
         (defun ,name ,(mapcar #'first arguments)
           (sb-alien:alien-funcall
            (sb-alien:sap-alien
             (sb-sys:int-sap
              (or ,address
                  (setf ,address
                        (or (sb-sys:find-foreign-symbol-address ,foreign)
                            (error 'display-error
                                   :message (format nil "~A has no ~A; it is an old one"
                                                    (namestring *loaded*) ,foreign))))))
             (function ,result ,@(mapcar #'second arguments)))
            ,@(mapcar #'first arguments))))))

  (define-foreign %new "view340_new" sb-sys:system-area-pointer (port sb-alien:int))
  (define-foreign %free "view340_free" sb-alien:void (view sb-sys:system-area-pointer))
  (define-foreign %reset "view340_reset" sb-alien:void (view sb-sys:system-area-pointer))
  (define-foreign %read "view340_read" sb-alien:unsigned-long
    (view sb-sys:system-area-pointer) (register sb-alien:int))
  (define-foreign %write "view340_write" sb-alien:void
    (view sb-sys:system-area-pointer) (register sb-alien:int) (value sb-alien:unsigned-long))
  (define-foreign %run "view340_run" sb-alien:int
    (view sb-sys:system-area-pointer) (ticks sb-alien:unsigned-long)
    (memory sb-sys:system-area-pointer) (words sb-alien:unsigned-long))
  (define-foreign %dots "view340_dots" sb-alien:unsigned-long (view sb-sys:system-area-pointer))

  (defun open-view (port memory)
    "The C display, listening on PORT; a DISPLAY-ERROR if it cannot be had."
    ;; The library reads memory as it lies: a word in each 32 bits.
    (unless (member (array-element-type memory) '((unsigned-byte 31) (unsigned-byte 32)) :test #'equal)
      (error 'display-error :message "this Lisp does not keep memory as the display reads it"))
    (load-library)
    (let ((view (%new port)))
      (when (zerop (sb-sys:sap-int view))
        (error 'display-error
               :message (format nil "the display cannot listen on port ~D; is another j18 using it?" port)))
      view))

  (defun run-view (view ticks memory words)
    (sb-sys:with-pinned-objects (memory)
      (= 1 (%run view ticks (sb-sys:vector-sap memory) words)))))

#-(and sbcl linux)
(progn
  (defun open-view (port memory)
    (declare (ignore port memory))
    (error 'display-error :message "this host has no display"))
  (defun %free (view) (declare (ignore view)) nil)
  (defun %reset (view) (declare (ignore view)) nil)
  (defun %read (view register) (declare (ignore view register)) 0)
  (defun %write (view register value) (declare (ignore view register value)) nil)
  (defun %dots (view) (declare (ignore view)) 0)
  (defun run-view (view ticks memory words) (declare (ignore view ticks memory words)) nil))

(defclass display (j18/emu:device)
  ((view :initarg :view :initform nil
         :documentation "The C display, or nil once it is closed.")
   (now :initarg :now :initform #'get-internal-real-time
        :documentation "The host's time in internal time units; a test supplies its own.")
   (epoch :initform 0 :documentation "The host's time at reset.")
   (run :initform 0 :documentation "Ticks since the epoch that the display has been run for.")
   (attached :initform nil :reader display-attached-p
             :documentation "True while a viewer is dialled in, as of the last poll."))
  (:default-initargs :block +display-block+))

(defun follow (display)
  "The CSR is the C display's; this copy is what the interrupt lines read."
  (with-slots (view) display
    (setf (j18/emu:csr display) (%read view +dpcsr+))
    (j18/emu:refresh-requests (j18/emu:device-cpu display))))

(defmethod j18/emu:device-reset ((display display))
  (with-slots (view now epoch run) display
    (when view
      (%reset view)
      (%write view +dpcsr+ +display-level+)
      (setf epoch (funcall now)
            run 0)
      (follow display))))

(defmethod j18/emu:device-read ((display display) word)
  (with-slots (view) display
    (if (and view (<= word +dperr+))
        (%read view word)
        0)))                              ; 7-17, and every word once closed

(defmethod j18/emu:device-write ((display display) word value)
  (with-slots (view) display
    (when (and view (<= word +dpcnt+))    ; the beam, DPERR, 7-17: ignored
      (%write view word value)
      (follow display))))

(defmethod j18/emu:device-poll ((display display))
  (let ((cpu (j18/emu:device-cpu display)))
    (with-slots (view now epoch run attached) display
      (when (and view
                 (or (not (eq (j18/emu:state cpu) :running))
                     (zerop (mod (j18/emu:icount cpu) j18/emu:+clock-glance+))))
        (let* ((ticks (floor (* +ticks-per-second+ (- (funcall now) epoch))
                             internal-time-units-per-second))
               (owed (- ticks run)))
          (when (plusp owed)
            (setf run ticks
                  attached (run-view view (min owed +most-ticks+)
                                     (j18/emu:memory cpu) (1+ (j18/emu:memtop cpu))))
            (follow display)))))))

(defun display-dots (display)
  "Dots sent to viewers since the display was made."
  (with-slots (view) display
    (if view (%dots view) 0)))

(defun close-display (display)
  "Hang up on the viewer and stop listening. The block stays, reading zero."
  (with-slots (view attached) display
    (when view
      (%free (shiftf view nil))
      (setf attached nil
            (j18/emu:csr display) 0)
      (j18/emu:refresh-requests (j18/emu:device-cpu display)))))

(defun make-display (cpu &key (port +display-port+) (now #'get-internal-real-time)
                              (block +display-block+))
  "Install the display at BLOCK, listening on PORT of the loopback address
for p7sim to dial; returns it, or signals a DISPLAY-ERROR."
  (j18/emu:install-device
   cpu (make-instance 'display :cpu cpu :block block :now now
                               :view (open-view port (j18/emu:memory cpu)))))
