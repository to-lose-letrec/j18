;;;; driver/j18.lisp -- j18, the emulator from the command line: boot an
;;;; image with the terminal as its UART, run it to a stop, report. With
;;;; -i, boot and hand over to the REPL with j18/debug in scope instead.
;;;; With --wait, which bin/j18 passes at a terminal, a halt is reported and
;;;; the machine kept up for the console key, and a WAIT is slept through.
;;;; With --tick the clock counts instructions and not the host's time.

(defpackage #:j18/run
  (:use #:cl #:j18/debug)
  (:export #:main #:usage-error))

(in-package #:j18/run)

(define-condition usage-error (error)
  ((message :initarg :message :reader usage-message))
  (:report (lambda (c s) (write-string (usage-message c) s))))

(defparameter +usage+
  "usage: j18 [-i] [--wait] [-s symbols] [--origin n] [--entry n] [--budget n] [--divisor n] [--tick n] [--memory words] [--disk image.dsk] [--latency n] [--line-in file] [--line-out file] [--net interface] [--net-latency n] [--display] image.img")

(defun parse-arguments (args)
  "A plist :image :sym :origin :entry :budget :divisor :tick :memory
:interactive :wait :disk :latency :line-in :line-out :net :net-latency :display; numbers are octal, as addresses are everywhere
else; --memory is a size in words, 200000 for a 64K machine and 4000000 for 1M, and --latency the instructions the disk
holds READY clear after a command. --line-in and --line-out name what the second UART reads and what
it writes. --net names the host's TAP interface that carries the network interface's frames;
without it the machine has no network interface. --net-latency is the instructions a frame takes to
send. --display gives the machine its display, which p7sim dials to show."
  (let (image sym origin entry budget divisor tick memory interactive wait disk latency line-in line-out net
        net-latency display)
    (loop while args
          do (let ((arg (pop args)))
               (flet ((value ()
                        (or (pop args)
                            (error 'usage-error :message (format nil "~A needs a value" arg))))
                      (number (text)
                        (or (ignore-errors (parse-integer text :radix 8))
                            (error 'usage-error :message (format nil "~A is not an octal number" text)))))
                 (cond ((string= arg "-i") (setf interactive t))
                       ((string= arg "--wait") (setf wait t))
                       ((string= arg "-s") (setf sym (value)))
                       ((string= arg "--origin") (setf origin (number (value))))
                       ((string= arg "--entry") (setf entry (number (value))))
                       ((string= arg "--budget") (setf budget (number (value))))
                       ((string= arg "--divisor") (setf divisor (number (value))))
                       ((string= arg "--tick")
                        (setf tick (number (value)))
                        (unless (plusp tick)
                          (error 'usage-error :message "--tick is at least 1 instruction")))
                       ((string= arg "--memory") (setf memory (number (value))))
                       ((string= arg "--disk") (setf disk (value)))
                       ((string= arg "--latency") (setf latency (number (value))))
                       ((string= arg "--line-in") (setf line-in (value)))
                       ((string= arg "--line-out") (setf line-out (value)))
                       ((string= arg "--net") (setf net (value)))
                       ((string= arg "--net-latency") (setf net-latency (number (value))))
                       ((string= arg "--display") (setf display t))
                       ((and (plusp (length arg)) (char= (char arg 0) #\-))
                        (error 'usage-error :message (format nil "unknown option ~A" arg)))
                       (image (error 'usage-error :message "one image at a time"))
                       (t (setf image arg))))))
    (unless image (error 'usage-error :message "no image"))
    (list :image image :sym sym :origin origin :entry entry
          :budget budget :divisor divisor :tick tick :memory memory
          :interactive interactive :wait wait :disk disk :latency latency
          :line-in line-in :line-out line-out :net net :net-latency net-latency
          :display display)))

(defun report (reason detail)
  "The stop line, the registers, and the next few instructions."
  (format t "~&~A~%~A~%" (stop-line reason detail) (register-block))
  (dis (r :pc) 4))

(defun status (reason detail)
  "0 for HALT 0, 1 for any other stop."
  (if (and (eq reason :halted) (zerop detail)) 0 1))

(defun wake ()
  "Poll the devices until an interrupt wakes the machine: t, or nil on
Ctrl-C. Halted, only level 7 wakes it, which is the console key. The
sleep between polls ends early for the clock's next tick."
  (handler-case
      (loop with clock = (aref (j18/emu:devices *m*) j18/emu:+clock-block+)
            do (j18/emu:poll-devices *m*)
               (j18/emu:take-interrupt *m*)
               (when (eq (j18/emu:state *m*) :running) (return t))
               (sleep (min 1/100 (or (j18/emu:clock-due-in clock) 1/100))))
    #+sbcl (sb-sys:interactive-interrupt () nil)))

(defun open-line (path direction)
  "The second UART's end of PATH, or nil without one. Octets pass as they
are. Output is added to what PATH holds, so that a FIFO or a terminal
can be named as well as a file."
  (and path
       (if (eq direction :input)
           (open path :direction :input :external-format :latin-1)
           (open path :direction :output :external-format :latin-1
                      :if-exists :append :if-does-not-exist :create))))

(defun run (&key image sym origin entry budget divisor tick memory interactive wait disk latency
                 line-in line-out net net-latency display)
  (let ((line-input (open-line line-in :input))
        (line-output (open-line line-out :output)))
    (boot image :sym sym :origin origin :entry entry :divisor (or divisor 0) :disk disk :tick tick
          :disk-latency (or latency 0)
          :line-input line-input :line-output line-output :net net
          :net-latency (or net-latency 0) :display display
          :memory-words (or memory j18/isa:+memory-words+)
          :quiet (not interactive))
    (if interactive
        :repl
        (unwind-protect (run-to-a-stop budget wait)
          (when line-input (close line-input))
          (when line-output (close line-output))))))

(defun run-to-a-stop (budget wait)
  "Run the machine in *M* until it stops for good; the exit status."
  (let ((limit (and budget (+ (j18/emu:icount *m*) budget))))
    (loop
      (multiple-value-bind (reason detail)
          (let ((*standard-output* (make-broadcast-stream)))   ; the stop line is printed by REPORT
            (proceed :budget (if limit (max 0 (- limit (j18/emu:icount *m*))) most-positive-fixnum)))
        (finish-output)
        (case (and wait reason)
          (:waiting                       ; asleep for an interrupt, as a machine should be
           (unless (wake) (report :interrupted nil) (return 1)))
          (:halted
           (report reason detail)
           (format t "^Z presses the console key, ^C exits~%")
           (finish-output)
           (unless (wake) (return (status reason detail))))
          (t (report reason detail)
             (return (status reason detail))))))))

(defun main (args)
  "Run per ARGS; the exit status, 0 for HALT 0 and 1 for any other stop,
2 for usage or an unreadable file; or :repl for -i."
  (handler-case (apply #'run (parse-arguments args))
    (usage-error (e)
      (format *error-output* "j18: ~A~%~A~%" e +usage+)
      2)
    (j18/tap:tap-error (e)
      (format *error-output* "j18: ~A~%" e)
      2)
    (j18/display:display-error (e)
      (format *error-output* "j18: ~A~%" e)
      2)
    (file-error (e)
      (format *error-output* "j18: ~A: cannot open~%" (file-error-pathname e))
      2)))
