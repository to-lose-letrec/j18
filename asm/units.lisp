;;;; asm/units.lisp -- several sources in one assembly, and sections.
;;;; Both are rearrangements of the token stream ahead of pass one, which
;;;; still sees one stream, one namespace and one location counter.
;;;;
;;;; A unit is one source named on the command line, with whatever it
;;;; .INCLUDEs. With more than one unit, a name a unit defines and does
;;;; not .GLOBL is private to it. .TEXT, .DATA and .BSS name the section
;;;; of the lines after them; the sections are laid out in that order.
;;;; A single source that uses none of the four directives is untouched.
;;;;
;;;; For a program image the ends of the three sections are marked, and a
;;;; split one has its text at 400000 and its data and bss from 0: the high
;;;; and low segments of a process.

(in-package #:j18/asm)

(defparameter +scope-mark+ (code-char 1)
  "Divides a private name from its unit's number. The lexer cannot
produce it, so no source can spell a private name of another unit.")

(defun plain-name (name)
  "NAME as it was written."
  (subseq name 0 (or (position +scope-mark+ name) (length name))))

(defun private-name-p (name)
  (find +scope-mark+ name))

(defun token-lines (tokens)
  "TOKENS as a list of lines, each ending with its newline token."
  (let ((lines '()) (line '()))
    (dolist (token tokens)
      (push token line)
      (when (eq (token-type token) :newline)
        (push (nreverse line) lines)
        (setf line '())))
    (when line (push (nreverse line) lines))
    (nreverse lines)))

(defun line-label (line)
  "The label a line begins with, or nil."
  (and (eq (token-type (first line)) :identifier)
       (second line) (eq (token-type (second line)) :colon)
       (first line)))

(defun line-rest (line)
  "LINE after its label."
  (if (line-label line) (cddr line) line))

(defun line-directive (line)
  "The unit directive LINE holds, as a keyword, or nil."
  (let ((op (first (line-rest line))))
    (and op (eq (token-type op) :identifier)
         (cdr (assoc (token-value op) '((".TEXT" . :text) (".DATA" . :data) (".BSS" . :bss)
                                         (".GLOBL" . :globl) (".END" . :end))
                     :test #'string-equal)))))

(defun unit-directives-p (tokens)
  (some (lambda (token)
          (and (eq (token-type token) :identifier)
               (member (token-value token) '(".TEXT" ".DATA" ".BSS" ".GLOBL") :test #'string-equal)))
        tokens))

(defun private-names (lines)
  "The names these lines define and do not .GLOBL, folded."
  (let ((defined (make-hash-table :test 'equal)))
    (dolist (line lines)
      (let ((label (line-label line))
            (rest (line-rest line)))
        (when label (setf (gethash (fold (token-value label)) defined) t))
        (when (and (first rest) (eq (token-type (first rest)) :identifier)
                   (second rest) (eq (token-type (second rest)) :assign)
                   (string/= (token-value (first rest)) "."))
          (setf (gethash (fold (token-value (first rest))) defined) t))))
    (dolist (line lines)
      (when (eq (line-directive line) :globl)
        (dolist (token (rest (line-rest line)))
          (when (eq (token-type token) :identifier)
            (remhash (fold (token-value token)) defined)))))
    defined))

(defun mark-private (lines unit)
  "Rename each private name in LINES. The word a statement begins with
is its mnemonic or directive and is left alone, so a label may still be
spelled like one."
  (let ((private (private-names lines)))
    (flet ((mark (token)
             (when (and (eq (token-type token) :identifier)
                        (gethash (fold (token-value token)) private))
               (setf (token-value token)
                     (format nil "~A~C~D" (token-value token) +scope-mark+ unit)))))
      (dolist (line lines)
        (let ((label (line-label line))
              (rest (line-rest line)))
          (when label (mark label))
          (if (and (second rest) (eq (token-type (second rest)) :assign))
              (mapc #'mark rest)
              (mapc #'mark (rest rest))))))))

(defparameter +text-end+ (format nil "~CETEXT" +scope-mark+))
(defparameter +data-end+ (format nil "~CEDATA" +scope-mark+))
(defparameter +bss-end+  (format nil "~CEBSS" +scope-mark+))
(defconstant +split-text-origin+ #o400000)

(defun marker-line (name)
  "A line that labels the address it stands at with NAME, which no source can spell."
  (let ((tokens (tokenize (format nil "X:~%"))))
    (setf (token-value (first tokens)) name)
    tokens))

(defun origin-line (address)
  (tokenize (format nil ".ORG ~O~%" address)))

(defun arrange-units (units &key program)
  "One token list from UNITS, a list of token lists. PROGRAM is nil,
:single or :split."
  (if (and (null (rest units)) (not (unit-directives-p (first units))) (not program))
      (first units)
      (let ((sections (list :text '() :data '() :bss '()))
            (end nil))
        (loop for tokens in units
              for unit from 1
              do (let ((lines (token-lines tokens))
                       (section :text))
                   (when (rest units) (mark-private lines unit))
                   (dolist (line lines)
                     (let ((directive (line-directive line)))
                       (case directive
                         ((nil) (push line (getf sections section)))
                         (:end (unless end (setf end line))
                          (return))
                         (t (when (line-label line)
                              (push (list (first line) (second line) (car (last line)))
                                    (getf sections section)))
                          (unless (eq directive :globl) (setf section directive))))))))
        (flet ((section (name) (apply #'append (reverse (getf sections name)))))
          (if program
              (append (and (eq program :split) (origin-line +split-text-origin+))
                      (section :text) (marker-line +text-end+)
                      (and (eq program :split) (origin-line 0))
                      (section :data) (marker-line +data-end+)
                      (section :bss) (marker-line +bss-end+)
                      end)
              (append (section :text) (section :data) (section :bss) end))))))
