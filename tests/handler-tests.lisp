(in-package #:j18/tests)

;;;; Interrupt handlers that call ordinary code: the carve, settled
;;;; 2026-11-09 (doc/design.md, "Handlers that call ordinary code").
;;;; tests/carve.s runs a user loop whose R6 is 50, a virtual address, so
;;;; a handler that pushes through it clobbers low core. Level 4 interrupts
;;;; it, and level 6 is raised at each instruction boundary of level 4's
;;;; handler. Every entry is at PRI 7, so each handler lowers PRI to its
;;;; own level to be nested upon, and does it at the worst place, before
;;;; it has entered; each handler calls a recursive C-ABI function whose frames
;;;; check themselves. After a run nothing outside the process stack has
;;;; changed but the counts, and ISP, ISPLIM and the user's R6 are back.

(def-suite handler-tests :in all-tests)
(in-suite handler-tests)

(defun carve-build (enter leave)
  (let* ((source (uiop:read-file-string (asdf:system-relative-pathname :j18 "tests/carve.s")))
         (assembly (assemble-string (format nil "ENTER=~A~%LEAVE=~A~%~A" enter leave source))))
    (assert (null (assembly-errors assembly)) () "~{~A~%~}" (assembly-error-strings assembly))
    assembly))

(defun carve-sym (assembly name)
  (sym-value (lookup (assembly-symbols assembly) name)))

(defun carve-user-p (cpu)
  (= 1 (ldb +st-u+ (st cpu))))

(defun carve-start (assembly)
  "A machine running the user loop, three instructions in."
  (let ((cpu (cpu-reset (make-instance 'j18-cpu :rom nil))))
    (replace (memory cpu) (assembly-words assembly) :start1 (assembly-origin assembly))
    (setf (pc cpu) (carve-sym assembly "START") (state cpu) :running)
    (loop repeat 100 until (carve-user-p cpu) do (cycle cpu))
    (loop repeat 3 do (cycle cpu))
    cpu))

(defun carve-step (cpu pending)
  "One cycle with PENDING as the request mask; returns the mask with any
level just entered acknowledged, as its device would be."
  (setf (irq cpu) pending)
  (cycle cpu)
  (dolist (level '(4 6 7) pending)
    (when (= (pc cpu) (level-slot level))
      (setf pending (logandc2 pending (ash 1 level))))))

(defun carve-trial (assembly k j)
  "Raise 4; raise 6 K cycles after 4's entry, or never if K is nil; raise 7
J cycles after 6's entry, or never if J is nil. Nil if all is well, or a
string saying what broke."
  (let* ((cpu (carve-start assembly))
         (counts (mapcar (lambda (n) (carve-sym assembly n)) '("N4" "N6" "N7")))
         (low (carve-sym assembly "BASLIM"))
         (top (carve-sym assembly "TOP"))
         (ksp (carve-sym assembly "KSP"))
         (wanted (list t k j))
         (before (copy-seq (memory cpu)))
         (pending (ash 1 4)) (since4 nil) (since6 nil))
    (flet ((done-p ()
             (and (carve-user-p cpu) (zerop pending)
                  (loop for cell in counts for want in wanted
                        always (or (null want) (= 1 (aref (memory cpu) cell)))))))
      (loop repeat 20000
            do (when (and k (eql since4 k)) (setf pending (logior pending (ash 1 6))))
               (when (and j (eql since6 j)) (setf pending (logior pending (ash 1 7))))
               (setf pending (carve-step cpu pending))
               (when (= (pc cpu) (level-slot 4)) (setf since4 -1))
               (when (= (pc cpu) (level-slot 6)) (setf since6 -1))
               (when since4 (incf since4))
               (when since6 (incf since6))
            until (or (eq (state cpu) :halted) (done-p))))
    (let ((mem (memory cpu)) (problems '()))
      (when (eq (state cpu) :halted)
        (push (format nil "halted ~O at ~O" (halt-code cpu) (pc cpu)) problems))
      (unless (carve-user-p cpu) (push "not back in user mode" problems))
      (loop for cell in counts for want in wanted for name in '("N4" "N6" "N7")
            when (and want (/= 1 (aref mem cell)))
              do (push (format nil "~A=~D" name (aref mem cell)) problems))
      (unless (= (isp cpu) top) (push (format nil "ISP=~O" (isp cpu)) problems))
      (unless (= (isplim cpu) low) (push (format nil "ISPLIM=~O" (isplim cpu)) problems))
      (unless (= (reg cpu 6) #o50) (push (format nil "user R6=~O" (reg cpu 6)) problems))
      (let ((changed (loop for address from 0 below (length mem)
                           unless (or (= (aref mem address) (aref before address))
                                      (<= low address (1- top))
                                      (<= (- ksp #o1000) address (1- ksp))
                                      (member address counts))
                             collect address)))
        (when changed
          (push (format nil "~D words changed outside the stacks, first at ~O"
                        (length changed) (first changed))
                problems)))
      (and problems (format nil "~{~A~^; ~}" (reverse problems))))))

(defun carve-handler-length (assembly)
  "Cycles from level 4's entry back to the user loop, with nothing nested."
  (let* ((cpu (carve-start assembly))
         (pending (carve-step cpu (ash 1 4))))
    (loop until (carve-user-p cpu)
          count t
          do (setf pending (carve-step cpu pending)))))

(defun carve-failures (assembly ks js)
  "The (k j problem) of every failing trial over KS and JS."
  (loop for k in ks
        nconc (loop for j in js
                    for problem = (carve-trial assembly k j)
                    when problem collect (list k j problem))))

(defun every-nth (step limit)
  (loop for n from 0 to limit by step collect n))

(test carve-survives-level-6-at-every-boundary-of-level-4
  (let* ((assembly (carve-build "KENTER" "KLEAVE"))
         (length (carve-handler-length assembly)))
    (is (null (carve-trial assembly nil nil)) "level 4 alone")
    (let ((failures (carve-failures assembly (every-nth 1 (+ length 2)) '(nil))))
      (is (null failures) "~D failed, first ~S" (length failures) (first failures)))))

(test carve-survives-level-7-inside-level-6-inside-level-4
  ;; A sample of the full sweep, which is 98,235 trials and every one clean;
  ;; every eleventh boundary of each handler keeps this to a few seconds.
  (let* ((assembly (carve-build "KENTER" "KLEAVE"))
         (length (carve-handler-length assembly))
         (failures (carve-failures assembly (every-nth 11 (+ length 2)) (every-nth 11 (+ length 40)))))
    (is (null failures) "~D failed, first ~S" (length failures) (first failures))))

(test the-naive-u-bit-check-fails-in-the-window-before-r6-is-switched
  ;; The control. Level 6 arriving before level 4 has loaded the kernel R6
  ;; sees U clear, trusts R6 and pushes through the user's 50 as physical
  ;; memory; anywhere later it works. The window is there only because the
  ;; handler lowers PRI before it switches R6: a request raised during the
  ;; save or the SPL waits for the SPL, so those boundaries fail as one.
  ;; If this stops failing, the sweep has stopped seeing the race.
  (let* ((assembly (carve-build "NENTER" "NLEAVE"))
         (length (carve-handler-length assembly))
         (failures (carve-failures assembly (every-nth 1 (+ length 2)) '(nil))))
    (is (null (carve-trial assembly nil nil)) "level 4 alone")
    (is (equal '(0 1 2 3 4 5 6) (mapcar #'first failures)))
    (is (every (lambda (f) (search "changed outside the stacks" (third f))) failures))))
