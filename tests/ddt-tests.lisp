(in-package #:j18/tests)

(def-suite ddt-tests :in all-tests)
(in-suite ddt-tests)

;;; DDT's instruction tables, rom/ddtops.s, are written from the
;;; instruction table by isa/ddt-tables.lisp. The first test keeps the
;;; file current; the second decodes the assembled tables the way DDT is
;;; to, and must name every instruction as the Lisp does; the third runs
;;; DDT's own typeout in the emulator against the Lisp disassembler.

(defun ddtops-path () (asdf:system-relative-pathname :j18 "rom/ddtops.s"))

(test ddt-tables-are-current
  "rom/ddtops.s is what the generator writes now: after a change to
isa/table.lisp, run bin/j18ops."
  (is (string= (with-output-to-string (s) (write-ddt-tables s))
               (uiop:read-file-string (ddtops-path)))))

(defstruct ddt-tables words opdesc opname opnorg)

(defun assemble-ddt-tables ()
  (let ((assembly (assemble-file (ddtops-path))))
    (is (null (assembly-errors assembly)) "~{~A~^; ~}" (assembly-error-strings assembly))
    (flet ((at (name) (sym-value (lookup (assembly-symbols assembly) name))))
      (make-ddt-tables :words (coerce (assembly-words assembly) 'vector)
                       :opdesc (at "OPDESC") :opname (at "OPNAME")
                       :opnorg (at "OPNORG")))))

(defun table-slot-name (tables slot)
  "The name in SLOT: two SIXBIT words, printed up to the first space."
  (let* ((words (ddt-tables-words tables))
         (at (+ (ddt-tables-opname tables) (* 2 slot)))
         (codes (loop for word in (list (aref words at) (aref words (1+ at)))
                      append (list (ldb (byte 6 12) word) (ldb (byte 6 6) word) (ldb (byte 6 0) word)))))
    (map 'string (lambda (code) (code-char (+ code #o40)))
         (subseq codes 0 (or (position 0 codes) 6)))))

(defun table-listed-p (tables list opcode aux)
  "Is opcode*8+aux in the zero-terminated LIST at that label?"
  (loop with words = (ddt-tables-words tables)
        for at from list
        for code = (aref words at)
        until (zerop code)
        thereis (= code (+ (* 8 opcode) aux))))

(defun table-mnemonic (tables word)
  "WORD's mnemonic decoded from the assembled tables alone, as DDT is to
decode it: each descriptor field an index, the names in slots. Never an
I-form, since the immediate is the operand's #. Nil for what DDT prints
as a number."
  (let* ((opcode (ldb +opcode-field+ word))
         (desc (aref (ddt-tables-words tables) (+ (ddt-tables-opdesc tables) opcode)))
         (format (ldb (byte 3 15) desc))
         (kind (ldb (byte 3 12) desc))
         (refused (= 1 (ldb (byte 2 8) desc)))
         (slot (ldb (byte 8 0) desc))
         (operand-format (= format 0))
         ;; Only the operand format has aux; elsewhere it is SPL's level or 0.
         (aux (if (or operand-format (= kind 4)) (ldb +aux-field+ word) 0))
         (immediate (and operand-format (= 2 (ldb +mode-field+ word)) (= 7 (ldb +idx-field+ word))))
         (name (lambda (n) (table-slot-name tables n))))
    (cond ((= kind 7) nil)
          ((and immediate refused) nil)
          (t (ecase kind
               (0 (let ((n (funcall name (+ slot aux))))
                    (and (plusp (length n)) n)))
               ((1 2) (concatenate 'string
                                   (funcall name slot)
                                   (funcall name aux)               ; OPCOND is slot 0
                                   (if (= kind 2) "U" "")))
               (3 (funcall name (if (zerop aux) slot (1+ slot))))
               (4 (funcall name slot))
               (5 (and (zerop aux) (funcall name slot))))))))

(test ddt-tables-name-every-instruction
  "Decoded from the assembled tables, every opcode, aux and immediate
form names what word-mnemonic names, opcode 0 aside, which DDT prints
as a number; and the register is left out exactly where the Lisp
disassembler leaves it out."
  (let ((tables (assemble-ddt-tables))
        (wrong '()))
    (dotimes (opcode 64)
      (dotimes (aux 8)
        (dolist (immediate '(nil t))
          (let* ((word (logior (ash opcode 12) (if immediate #o270 0) aux))
                 (expected (and (plusp opcode) (word-mnemonic word)))
                 (got (table-mnemonic tables word)))
            (unless (equal expected got)
              (push (format nil "~6,'0O: ~A, not ~A" word got expected) wrong))))
        (unless (eq (table-listed-p tables (ddt-tables-opnorg tables) opcode aux)
                    (and (member (cons opcode aux) +reg-omitted+ :test #'equal) t))
          (push (format nil "~2,'0O/~O: the register list disagrees" opcode aux) wrong))))
    (is (null wrong) "~D wrong, first ~{~A~^; ~}" (length wrong) (subseq (reverse wrong) 0 (min 10 (length wrong))))))

;;; DDT's typeout against the Lisp disassembler. The routine is named by
;;; +ddt-typeout+ and called as DDT calls it: R0 the address of the
;;; instruction, RBP (R5) DDT's RAM and P (R6) its stack, by PUSHJ P; it
;;; prints the instruction through CEMIT and returns by POPJ P. Until the
;;; ROM has it, the test is skipped.

(defparameter +ddt-typeout+ "TYPOUT")

(defun ddt-expected (text word)
  "What DDT is to print where the Lisp disassembler prints TEXT for WORD:
the same, except that what is not an instruction, opcode 0 included, is
the word as a bare octal number, as ITS DDT printed it."
  (if (or (zerop (ldb +opcode-field+ word)) (eql 0 (search ".WORD " text)))
      (format nil "~O" word)
      text))

(test ddt-types-out-instructions-as-the-disassembler-does
  "Every opcode with every aux, mode and index, the register and the
extension word varied, printed by the ROM's DDT and by isa/disassemble."
  (let* ((assembly (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
         (table (assembly-symbols assembly))
         (entry (lookup table +ddt-typeout+)))
    (is (null (assembly-errors assembly)))
    (if (null (and entry (sym-value entry)))
        (skip "~A is not in the ROM yet" +ddt-typeout+)
        (let* ((output (make-string-output-stream))
               (cpu (cpu-reset (make-instance 'j18-cpu)))
               (at #o300000) (back #o300010)
               (wrong '()) (count 0))
          (make-uart cpu :output output)
          (replace (memory cpu) (assembly-words assembly) :start1 (assembly-origin assembly))
          (run cpu :budget 200000)                    ; COLD: the scratch page and DDTRAM
          (get-output-stream-string output)
          (setf (aref (memory cpu) back) #o010000)     ; HALT 0, where the POPJ lands
          (let ((base (aref (memory cpu) (sym-value (lookup table "DDTRAM")))))
            (dotimes (opcode 64)
              (dotimes (low #o1000)
                (let* ((reg (mod (+ opcode low) 8))
                       (word (logior (ash opcode 12) (ash reg 9) low))
                       (extension (if (oddp low) #o777770 #o123)))
                  (setf (aref (memory cpu) at) word
                        (aref (memory cpu) (1+ at)) extension
                        (aref (memory cpu) (+ base #o47)) back
                        (reg cpu 0) at (reg cpu 5) base (reg cpu 6) (+ base #o47)
                        (pc cpu) (sym-value entry)
                        (state cpu) :running)
                  (run cpu :budget 100000)
                  (let ((got (get-output-stream-string output))
                        (expected (ddt-expected (disassemble-word (lambda (a) (aref (memory cpu) a)) at) word)))
                    (incf count)
                    (unless (and (eq (state cpu) :halted) (= (pc cpu) (1+ back)) (string= got expected))
                      (push (format nil "~6,'0O ~6,'0O: ~S, not ~S~:[, and it did not return~;~]"
                                    word extension got expected (and (eq (state cpu) :halted) (= (pc cpu) (1+ back))))
                            wrong)))))))
          (is (= (* 64 #o1000) count))
          (is (null wrong) "~D of ~D wrong, first ~{~A~^; ~}" (length wrong) count
              (subseq (reverse wrong) 0 (min 10 (length wrong))))))))

;;; The console key under the ROM: COLD enables it, slot 56 takes the
;;; press, puts the ROM's console table back and joins DDTENT, and $P
;;; resumes whatever the key interrupted.

(test console-key-enters-the-roms-ddt-and-proceed-resumes-the-forth
  "With the Forth idle at its prompt and CEMIT scribbled, ^Z reaches DDT,
which prints its * through the restored table; $P returns to the Forth,
which still computes, and the interrupt stack is back where it was."
  (let* ((assembly (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
         (table (assembly-symbols assembly))
         (output (make-string-output-stream))
         (queue '())
         (cpu (cpu-reset (make-instance 'j18-cpu)))
         (key (make-console-key cpu)))
    (is (null (assembly-errors assembly)))
    (make-uart cpu :output output
                   :input (key-filter (lambda () (pop queue)) key))
    (replace (memory cpu) (assembly-words assembly) :start1 (assembly-origin assembly))
    (flet ((type-in (text)
             (setf queue (append queue (map 'list #'char-code text)))
             (run cpu :budget 2000000)
             (get-output-stream-string output))
           (at (name) (sym-value (lookup table name))))
      (type-in "")                                        ; COLD, then the Forth waits for a key
      (let ((isp (isp cpu))
            (cemit (at "CEMIT")))
        (is (search "3" (type-in (format nil "1 2 + .~C" #\Return))))
        (setf (aref (memory cpu) cemit) 0)                ; a program has scribbled the console
        (is (search "*" (type-in (string (code-char +key-code+)))))
        (is (= 7 (ldb +st-pri+ (st cpu))))                ; inside the key's level, DDT waiting for input
        (is (= (at "REMIT") (aref (memory cpu) cemit)))
        (type-in (format nil "~CP" (code-char #o33)))
        (is (search "7" (type-in (format nil "3 4 + .~C" #\Return))))
        (is (eq :running (state cpu)))
        (is (= 0 (ldb +st-pri+ (st cpu))))
        (is (= isp (isp cpu)))))))

;;; Single step: ^N sets T in the saved ST and proceeds through RESUME;
;;; the trace trap comes back through slot 66 to DDTENT, which clears T
;;; in the save area and types the location at the saved PC, left open.

(test step-runs-one-instruction-per-key-and-proceed-runs-untraced
  "Entered from the Forth's DDT word, ^N stops on the NEXT after its POP,
typed as an open location with no * prompt, and T is clear in the save
area while DDT waits. A second ^N stops wherever that NEXT went, the
location DDTSAV's PC names. $P then returns to the Forth untraced, the
stack and the interrupt stack as they were."
  (let* ((assembly (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
         (table (assembly-symbols assembly))
         (output (make-string-output-stream))
         (queue '())
         (cpu (cpu-reset (make-instance 'j18-cpu))))
    (is (null (assembly-errors assembly)))
    (make-uart cpu :output output :input (lambda () (pop queue)))
    (replace (memory cpu) (assembly-words assembly) :start1 (assembly-origin assembly))
    (flet ((type-in (text)
             (setf queue (append queue (map 'list #'char-code text)))
             (run cpu :budget 2000000)
             (get-output-stream-string output))
           (at (name) (sym-value (lookup table name))))
      (let* ((step (string (code-char #o16)))
             (pcm (+ (at "DDTSAV") 7))
             (statm (+ (at "DDTSAV") #o10))
             (stop (lambda (address)
                     (format nil "~6,'0O/~C~6,'0O~C" address #\Tab (aref (memory cpu) address) #\Tab))))
        (type-in "")
        (let ((isp (isp cpu)))
          (is (search "*" (type-in (format nil "1 2 3 DDT~C" #\Return))))
          (let ((first (type-in step)))
            (is (search (funcall stop (+ (at "DDT") 3)) first) "first step: ~S" first)
            (is (not (search "*" first)))
            (is (= (+ (at "DDT") 3) (aref (memory cpu) pcm)))
            (is (= 0 (ldb +st-t+ (aref (memory cpu) statm)))))
          (let ((second (type-in step)))
            (is (/= (+ (at "DDT") 3) (aref (memory cpu) pcm)) "the NEXT went somewhere")
            (is (search (funcall stop (aref (memory cpu) pcm)) second) "second step: ~S" second)
            (is (= 0 (ldb +st-t+ (aref (memory cpu) statm)))))
          (is (search "ok" (type-in (format nil "~CP" (code-char #o33)))))
          (is (search "<3> 1 2 3" (type-in (format nil ".S~C" #\Return))))
          (is (eq :running (state cpu)))
          (is (= 0 (ldb +st-t+ (st cpu))))
          (is (= isp (isp cpu))))))))

;;; DDT's RAM is zero when DDT is first entered: COLD clears the DDTRL
;;; words at DDTRAM, where the breakpoint table and its flags live.

(test cold-zeroes-ddts-ram-and-nothing-either-side
  "With RAM full of garbage at reset, COLD leaves the DDTRL words at
DDTRAM zero, the words on either side untouched, and DDT's breakpoint
table inside them."
  (let* ((assembly (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
         (table (assembly-symbols assembly))
         (cpu (cpu-reset (make-instance 'j18-cpu)))
         (garbage #o525252))
    (is (null (assembly-errors assembly)))
    (flet ((at (name) (sym-value (lookup table name))))
      (make-uart cpu :output (make-broadcast-stream) :input (lambda () nil))
      (replace (memory cpu) (assembly-words assembly) :start1 (assembly-origin assembly))
      (fill (memory cpu) garbage :start #o30100)
      (run cpu :budget 300000)
      (let ((base (aref (memory cpu) (at "DDTRAM")))
            (size (at "DDTRL")))
        (is (every #'zerop (subseq (memory cpu) base (+ base size))))
        (is (= garbage (aref (memory cpu) (1- base))))
        (is (= garbage (aref (memory cpu) (+ base size))))
        (is (< (at "BPPRCF") size) "the table and its flags fit")))))

;;; Breakpoint slots. A breakpoint is always in one of eight numbered
;;; slots, BPADR's, and an address is never in two. addr$nB names the
;;; slot; addr$B takes the highest free one, or keeps the slot that
;;; already holds the address; 0$nB and $B alone empty. Every set clears
;;; the slot's BPCNT. Nothing is planted: BPCHK's probe puts the word
;;; back. None of these proceeds; each comes back to DDT's * prompt.

(defun ddt-session (&key (memory-words +memory-words+))
  "A machine running the ROM, cold-started, then in DDT through the
Forth's DDT word. Returns the CPU, a function that types a string and
returns what DDT printed, and a function from a symbol name to its value."
  (let* ((assembly (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
         (table (assembly-symbols assembly))
         (output (make-string-output-stream))
         (queue '())
         (cpu (cpu-reset (make-instance 'j18-cpu :memory-words memory-words))))
    (assert (null (assembly-errors assembly)))
    (make-uart cpu :output output :input (lambda () (pop queue)))
    (replace (memory cpu) (assembly-words assembly) :start1 (assembly-origin assembly))
    (flet ((type-in (text)
             (setf queue (append queue (map 'list #'char-code text)))
             (run cpu :budget 2000000)
             (get-output-stream-string output))
           (at (name) (sym-value (lookup table name))))
      (type-in "")
      (type-in (format nil "DDT~C" #\Return))
      (values cpu #'type-in #'at))))

(defun alt (format &rest args)
  "FORMAT with each $ standing for ESC, the key DDT echoes as $."
  (substitute (code-char #o33) #\$ (apply #'format nil format args)))

(test breakpoint-slots-are-set-by-number-and-cleared-together
  "40000$1b and 40001$8B fill BPADR's first and last slots and leave DDT
at its prompt, echoed as typed, and setting slot 1 again clears its
count; a slot outside 1 to 8 is refused with
B ?, and $1B with no address with ?. 0$8B empties slot 8 alone, and $B
then zeroes the whole table, addresses, saved words and counts."
  (multiple-value-bind (cpu type-in at) (ddt-session)
    (let* ((base (aref (memory cpu) (funcall at "DDTRAM")))
           (bpadr (+ base (funcall at "BPADR")))
           (end (+ base (funcall at "BPCNT") 8)))
      (flet ((slot (n) (aref (memory cpu) (+ bpadr n -1))))
        (let ((set (funcall type-in (alt "40000$1b40001$8B"))))
          (is (search "$1b" set) "echoed as typed: ~S" set)
          (is (= 2 (count #\* set)) "back at the prompt twice: ~S" set)
          (is (not (search "ok" set)) "the Forth did not resume: ~S" set))
        (is (= #o40000 (slot 1)))
        (is (= #o40001 (slot 8)))
        (is (every #'zerop (loop for n from 2 to 7 collect (slot n))))
        (setf (aref (memory cpu) (+ base (funcall at "BPCNT"))) 5)
        (funcall type-in (alt "40000$1B"))
        (is (= 0 (aref (memory cpu) (+ base (funcall at "BPCNT")))) "setting slot 1 again clears its count")
        (is (search " B ?" (funcall type-in (alt "40002$0B"))))
        (is (search " B ?" (funcall type-in (alt "40002$9B"))))
        (is (search "$1 ?" (funcall type-in (alt "$1B"))))
        (funcall type-in (string #\Return))
        (funcall type-in (alt "0$8B"))
        (is (= 0 (slot 8)))
        (is (= #o40000 (slot 1)))
        (fill (memory cpu) #o525252 :start (+ bpadr 8) :end end)
        (is (search "*" (funcall type-in (alt "$b"))))
        (is (every #'zerop (subseq (memory cpu) bpadr end)))
        (is (eq :running (state cpu)))))))

(test breakpoint-addresses-are-one-slot-each-and-every-set-clears-the-count
  "addr$B fills slot 8, then 7, the highest free first; the same address
again keeps its slot and clears the count deposited there; a ninth
address finds the table full, B ?. addr$nB moves an address held in
another slot, emptying that one. The words at the addresses are as they
were: the probe write is undone."
  (multiple-value-bind (cpu type-in at) (ddt-session)
    (let* ((base (aref (memory cpu) (funcall at "DDTRAM")))
           (bpadr (+ base (funcall at "BPADR")))
           (bpcnt (+ base (funcall at "BPCNT"))))
      (flet ((slot (n) (aref (memory cpu) (+ bpadr n -1)))
             (count-of (n) (aref (memory cpu) (+ bpcnt n -1))))
        (loop for a from #o40000 below #o40010 do (setf (aref (memory cpu) a) (+ a #o100000)))
        (funcall type-in (alt "40000$B40001$B"))
        (is (= #o40000 (slot 8)))
        (is (= #o40001 (slot 7)))
        (setf (aref (memory cpu) (+ bpcnt 7)) 5)
        (funcall type-in (alt "40000$B"))
        (is (= #o40000 (slot 8)) "kept its slot")
        (is (= 0 (count-of 8)) "the count is cleared")
        (is (= 1 (count #o40000 (subseq (memory cpu) bpadr (+ bpadr 8)))))
        (funcall type-in (alt "40002$B40003$B40004$B40005$B40006$B40007$B"))
        (is (equal '(#o40007 #o40006 #o40005 #o40004 #o40003 #o40002 #o40001 #o40000)
                   (loop for n from 1 to 8 collect (slot n))))
        (is (search " B ?" (funcall type-in (alt "40010$B"))))
        (funcall type-in (alt "40000$1B"))
        (is (= #o40000 (slot 1)) "moved into slot 1")
        (is (= 0 (slot 8)) "and out of slot 8")
        (is (= 1 (count #o40000 (subseq (memory cpu) bpadr (+ bpadr 8)))))
        (is (loop for a from #o40000 below #o40010
                  always (= (+ a #o100000) (aref (memory cpu) a)))
            "no TRAP left behind")))))

(test breakpoints-are-refused-where-they-cannot-be
  "On a 64K machine: an address above MEMTOP is M ?; ROM in either bank
is W ?, the probe not reading back; the I/O page and a word already
TRAP 40 are B ?. No slot is filled by any of them."
  (multiple-value-bind (cpu type-in at) (ddt-session :memory-words #o200000)
    (let* ((base (aref (memory cpu) (funcall at "DDTRAM")))
           (bpadr (+ base (funcall at "BPADR"))))
      (setf (aref (memory cpu) #o40000) (funcall at "BPTRAP"))
      (is (search " M ?" (funcall type-in (alt "200000$B"))))
      (is (search " W ?" (funcall type-in (alt "1000$B"))))
      (is (search " W ?" (funcall type-in (alt "20000$B"))))
      (is (search " B ?" (funcall type-in (alt "12000$B"))))
      (is (search " B ?" (funcall type-in (alt "40000$3B"))))
      (is (every #'zerop (subseq (memory cpu) bpadr (+ bpadr 8))))
      (is (eq :running (state cpu))))))

;;; Insertion and removal. A proceed ($P, $G) saves each set slot's word
;;; in BPINS and stores the TRAP; every entry to DDT with BPINSF set puts
;;; back each word that still reads TRAP 40 and clears the flag, so
;;; memory is as the program left it whenever DDT has control. A step
;;; (^N) does not insert. A colon word's code field is the breakpoint,
;;; since the Forth's CODE words are ROM.

(defun forth-define-foo (type-in)
  "From DDT, back to the Forth, define FOO and return its code field
address, which the Forth prints in octal; then back into DDT."
  (funcall type-in (alt "$P"))
  (funcall type-in (format nil ": FOO 7 ;~C" #\Return))
  (let* ((text (funcall type-in (format nil "' FOO .~C" #\Return)))
         (start (position-if #'digit-char-p text))
         (cfa (parse-integer text :start start :junk-allowed t :radix 8)))
    (funcall type-in (format nil "DDT~C" #\Return))
    cfa))

(test proceed-plants-the-traps-and-entry-takes-them-out
  "A breakpoint on FOO's code field: after $P the word is TRAP 40, its
original saved in BPINS and BPINSF set; running FOO enters DDT at the
hit, and the code field is the original again, BPINSF clear, the slot
still set and FOO not finished."
  (multiple-value-bind (cpu type-in at) (ddt-session)
    (let* ((base (aref (memory cpu) (funcall at "DDTRAM")))
           (bpadr (+ base (funcall at "BPADR")))
           (bpins (+ base (funcall at "BPINS")))
           (bpinsf (+ base (funcall at "BPINSF")))
           (cfa (forth-define-foo type-in))
           (original (aref (memory cpu) cfa)))
      (is (< #o30100 cfa (aref (memory cpu) (funcall at "DDTRAM"))) "FOO is in RAM: ~O" cfa)
      (funcall type-in (alt "~O$B" cfa))
      (is (= original (aref (memory cpu) cfa)) "setting plants nothing")
      (is (search "ok" (funcall type-in (alt "$P"))))
      (is (= (funcall at "BPTRAP") (aref (memory cpu) cfa)) "planted while the program runs")
      (is (= original (aref (memory cpu) (+ bpins 7))))
      (is (/= 0 (aref (memory cpu) bpinsf)))
      (let ((hit (funcall type-in (format nil "1 FOO .S~C" #\Return))))
        (is (search "$8B>>" hit) "FOO's TRAP entered DDT: ~S" hit)
        (is (not (search "<2>" hit)) "FOO did not finish: ~S" hit))
      (is (= original (aref (memory cpu) cfa)) "taken out on entry")
      (is (= 0 (aref (memory cpu) bpinsf)))
      (is (= cfa (aref (memory cpu) (+ bpadr 7))) "the slot is kept"))))

(test a-failed-insert-takes-out-what-went-in-and-reports-w
  "Slot 8 on FOO's code field and slot 1, put there behind BPCHK's back,
on ROM: the proceed plants slot 8 first, slot 1 does not take, and the
proceed is abandoned with W ?, slot 8's word put back, BPINSF clear and
DDT still in control."
  (multiple-value-bind (cpu type-in at) (ddt-session)
    (let* ((base (aref (memory cpu) (funcall at "DDTRAM")))
           (bpadr (+ base (funcall at "BPADR")))
           (bpinsf (+ base (funcall at "BPINSF")))
           (cfa (forth-define-foo type-in))
           (original (aref (memory cpu) cfa)))
      (funcall type-in (alt "~O$B" cfa))
      (setf (aref (memory cpu) bpadr) #o1000)
      (let ((text (funcall type-in (alt "$P"))))
        (is (search " W ?" text) "~S" text)
        (is (not (search "ok" text)) "the Forth did not resume: ~S" text))
      (is (= original (aref (memory cpu) cfa)))
      (is (= 0 (aref (memory cpu) bpinsf)))
      (is (search "*" (funcall type-in (alt "$B"))) "still DDT's"))))

(test entry-leaves-a-word-the-program-overwrote
  "If the program stores over a planted TRAP, the next entry keeps the
program's word, not the saved original."
  (multiple-value-bind (cpu type-in at) (ddt-session)
    (let* ((base (aref (memory cpu) (funcall at "DDTRAM")))
           (bpinsf (+ base (funcall at "BPINSF")))
           (cfa (forth-define-foo type-in)))
      (funcall type-in (alt "~O$B" cfa))
      (funcall type-in (alt "$P"))
      (is (= (funcall at "BPTRAP") (aref (memory cpu) cfa)))
      (setf (aref (memory cpu) cfa) #o123456)
      (is (search "*" (funcall type-in (format nil "DDT~C" #\Return))))
      (is (= #o123456 (aref (memory cpu) cfa)))
      (is (= 0 (aref (memory cpu) bpinsf))))))

;;; A hit. Each entry stub leaves the cause in R3: TRPENT 40, KEYENT 56,
;;; TRCENT 66. An entry by TRAP with breakpoints in, at an address one
;;; past a slot's, is that slot's hit: DDT sets the saved PC back to the
;;; breakpoint, prints $nB>> and types the location open, as a step does.
;;; Any other TRAP, the Forth's DDT word, is the * prompt, and so is any
;;; other cause, whatever the PC.

(test a-hit-reports-its-slot-and-sets-the-pc-back
  "FOO's code field in slot 3: running FOO prints $3B>> and the code
field typed open with its original word, no * prompt, and the saved PC
is the code field, not one past it."
  (multiple-value-bind (cpu type-in at) (ddt-session)
    (let* ((pcm (+ (funcall at "DDTSAV") 7))
           (cfa (forth-define-foo type-in))
           (original (aref (memory cpu) cfa)))
      (funcall type-in (alt "~O$3B" cfa))
      (funcall type-in (alt "$P"))
      (let ((hit (funcall type-in (format nil "1 FOO .S~C" #\Return))))
        (is (search (format nil "$3B>>~6,'0O/~C~6,'0O~C" cfa #\Tab original #\Tab) hit)
            "the hit: ~S" hit)
        (is (not (search "*" hit)) "no prompt: ~S" hit))
      (is (= cfa (aref (memory cpu) pcm)))
      (is (eq :running (state cpu))))))

(defparameter +spin-source+ "	.ORG 40000
	0		; The breakpoint's word, never run
SPIN:	JRST SPIN
"
  "A word with a breakpoint on it and, just past it, a loop that never
reaches it, so every console key press is taken with the PC one past
the breakpoint.")

(test a-key-press-one-past-a-breakpoint-is-not-a-hit
  "A breakpoint on 40000 and the program spinning at 40001: the console
key enters DDT with the saved PC one past the breakpoint and the TRAP
in memory, which reads as a hit unless DDT knows the cause. It is the *
prompt, the PC is left at 40001, and the TRAP is taken out."
  (let* ((assembly (assemble-file (asdf:system-relative-pathname :j18 "rom/kernel.s")))
         (spin (assemble-string +spin-source+))
         (table (assembly-symbols assembly))
         (output (make-string-output-stream))
         (queue '())
         (cpu (cpu-reset (make-instance 'j18-cpu)))
         (key (make-console-key cpu)))
    (is (null (assembly-errors assembly)))
    (is (null (assembly-errors spin)))
    (make-uart cpu :output output
                   :input (key-filter (lambda () (pop queue)) key))
    (replace (memory cpu) (assembly-words assembly) :start1 (assembly-origin assembly))
    (replace (memory cpu) (assembly-words spin) :start1 (assembly-origin spin))
    (flet ((type-in (text)
             (setf queue (append queue (map 'list #'char-code text)))
             (run cpu :budget 2000000)
             (get-output-stream-string output))
           (at (name) (sym-value (lookup table name))))
      (type-in "")                                        ; COLD sets DDTRAM
      (let ((pcm (+ (at "DDTSAV") 7))
            (bpinsf (+ (aref (memory cpu) (at "DDTRAM")) (at "BPINSF"))))
        (type-in (format nil "DDT~C" #\Return))
        (type-in (alt "40000$B40001$G"))
        (is (= (at "BPTRAP") (aref (memory cpu) #o40000)) "planted while it spins")
        (let ((entry (type-in (string (code-char +key-code+)))))
          (is (search "*" entry) "the prompt: ~S" entry)
          (is (not (search ">>" entry)) "not a hit: ~S" entry))
        (is (= #o40001 (aref (memory cpu) pcm)))
        (is (= 0 (aref (memory cpu) #o40000)) "taken out")
        (is (= 0 (aref (memory cpu) bpinsf)))))))

(test a-step-does-not-insert
  "With a slot set, ^N steps without planting: BPINS keeps the marker put
there, which an insertion would have overwritten, and the code field is
untouched."
  (multiple-value-bind (cpu type-in at) (ddt-session)
    (let* ((base (aref (memory cpu) (funcall at "DDTRAM")))
           (bpins (+ base (funcall at "BPINS")))
           (cfa (forth-define-foo type-in))
           (original (aref (memory cpu) cfa)))
      (funcall type-in (alt "~O$B" cfa))
      (setf (aref (memory cpu) (+ bpins 7)) #o525252)
      (funcall type-in (string (code-char #o16)))
      (is (= #o525252 (aref (memory cpu) (+ bpins 7))))
      (is (= original (aref (memory cpu) cfa))))))

;;; A step that enters DDT by another door. A traced TRAP carries TP in
;;; the ST its entry saves, and so does a console key struck as a traced
;;; instruction ends. DDT clears TP with T in the save area, or the
;;; proceed that follows is answered at once by a trace trap for a step
;;; nobody asked for.

(defparameter +step-onto-trap-source+ "	.ORG 40000
	MOVE R0,#1
	TRAP 1
SPIN:	JRST SPIN
"
  "An instruction of two words to stop on, a TRAP at 40002 to step, and
a loop at 40003 to proceed into.")

(test a-step-of-a-trap-leaves-no-trace-pending
  "A hit at 40000, ^N to the TRAP at 40002, ^N again: the TRAP enters DDT
at its prompt with the saved PC past it, and T and TP are both clear in
the save area. $P then runs the loop and DDT is not entered again."
  (multiple-value-bind (cpu type-in at) (ddt-session)
    (let ((program (assemble-string +step-onto-trap-source+))
          (step (string (code-char #o16)))
          (pcm (+ (funcall at "DDTSAV") 7))
          (statm (+ (funcall at "DDTSAV") #o10)))
      (is (null (assembly-errors program)))
      (replace (memory cpu) (assembly-words program) :start1 (assembly-origin program))
      (funcall type-in (alt "40000$B40000$G"))
      (is (= #o40000 (aref (memory cpu) pcm)) "the hit")
      (funcall type-in step)
      (is (= #o40002 (aref (memory cpu) pcm)) "stepped to the TRAP")
      (let ((entry (funcall type-in step)))
        (is (search "*" entry) "the prompt: ~S" entry))
      (is (= #o40003 (aref (memory cpu) pcm)))
      (is (= 0 (ldb +st-t+ (aref (memory cpu) statm))))
      (is (= 0 (ldb +st-tp+ (aref (memory cpu) statm))))
      (let ((after (funcall type-in (alt "$P"))))
        (is (not (search "40003/" after)) "no step reported: ~S" after))
      (is (= #o40003 (pc cpu)))
      (is (eq :running (state cpu))))))
