;;;; emu/clock.lisp -- the clock: a tick sixty times a second, and no date.
;;;; Source of truth: the design document, I/O model, "The clock".

(in-package #:j18/emu)

;;; Block 5 at 10120, CKCSR and CKTAKE. Word 0 is the CSR: READY at 17
;;; while a tick has not been taken, interrupt enable at 6 and the level
;;; in 0-2, 6 by default. Word 1, CKTAKE, takes the tick when written with
;;; anything: READY drops and the device withdraws its request, as KYTAKE
;;; does for a press. A tick that comes while READY is set is the same
;;; tick, so a machine that was stopped sees one on its return, not a
;;; burst.
;;;
;;; The ticks are the host's time. With an INTERVAL they are counted in
;;; instructions instead, for a run that must repeat exactly, and a
;;; waiting processor, which executes nothing, is given its tick at once.
;;; No software on the machine can tell the two apart.

(defconstant +clock-level+ 6)
(defconstant +clock-block+ 5)
(defconstant +clock-hz+ 60)
(defconstant +clock-glance+ 1024
  "Instructions between looks at the host's time while the processor runs.")

(defclass clock (device)
  ((interval :initarg :interval :initform nil :reader clock-interval
             :documentation "Instructions to a tick, or nil for the host's time.")
   (now :initarg :now :initform #'get-internal-real-time
        :documentation "The host's time in internal time units; a test supplies its own.")
   (epoch :initform 0 :documentation "The host's time at reset.")
   (seen :initform 0 :documentation "Ticks since the epoch, as of the last one raised.")
   (due :initform 0 :documentation "The instruction count at which a counted tick comes."))
  (:default-initargs :block +clock-block+))

(defmethod device-reset ((clock clock))
  (with-slots (interval now epoch seen due) clock
    (setf epoch (funcall now)
          seen 0
          due (+ (icount (device-cpu clock)) (or interval 0))))
  (setf (csr clock) +clock-level+)
  (call-next-method))

(defmethod device-write ((clock clock) word value)
  (case word
    (1 (setf (ready clock) nil))         ; CKTAKE
    (t (call-next-method))))

(defun host-ticks (clock)
  "Ticks of the host's time since the epoch."
  (with-slots (now epoch) clock
    (floor (* +clock-hz+ (- (funcall now) epoch)) internal-time-units-per-second)))

(defmethod device-poll ((clock clock))
  (let ((cpu (device-cpu clock)))
    (with-slots (interval seen due) clock
      (cond (interval
             (when (or (>= (icount cpu) due) (eq (state cpu) :waiting))
               (setf due (+ (icount cpu) interval)
                     (ready clock) t)))
            ((or (not (eq (state cpu) :running))
                 (zerop (mod (icount cpu) +clock-glance+)))
             (let ((ticks (host-ticks clock)))
               (when (> ticks seen)
                 (setf seen ticks
                       (ready clock) t))))))))

(defun clock-due-in (clock)
  "Seconds of the host's time until the next tick, for a driver that
sleeps while the processor waits; nil when ticks are counted."
  (with-slots (interval now epoch seen) clock
    (unless interval
      (max 0 (/ (- (+ epoch (ceiling (* (1+ seen) internal-time-units-per-second) +clock-hz+))
                   (funcall now))
                internal-time-units-per-second)))))

(defun make-clock (cpu &key interval (now #'get-internal-real-time) (block +clock-block+))
  "Install the clock at BLOCK; returns it."
  (install-device cpu (make-instance 'clock :cpu cpu :block block :interval interval :now now)))
