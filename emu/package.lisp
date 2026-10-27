(defpackage #:j18/emu
  (:use #:cl #:j18/isa)
  (:export #:j18-cpu #:with-cpu #:cpu-reset
           #:regs #:pc #:isp #:st #:memory
           #:state #:halt-code #:irq #:pi-enable
           #:lbase #:llim #:hbase #:hlim #:hprot #:fault-addr #:fault-kind
           #:icount
           #:*xct-depth* #:*pxct-reads* #:*pxct-writes*
           #:+st-c+ #:+st-v+ #:+st-nd+ #:+st-t+ #:+st-u+ #:+st-pri+
           ;; memory
           #:machine-trap #:trap-kind #:trap-address #:trap
           #:reg #:translate #:read-word #:write-word #:fetch-extension
           ;; operands
           #:operand #:operand-kind #:operand-address #:operand-value
           #:evaluate-operand))
