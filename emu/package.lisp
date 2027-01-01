(defpackage #:j18/emu
  (:use #:cl #:j18/isa)
  (:export #:j18-cpu #:with-cpu #:cpu-reset
           #:regs #:pc #:isp #:st #:memory
           #:state #:halt-code #:irq #:pi-enable #:isplim #:stack-crossed
           #:lbase #:llim #:hbase #:hlim #:hprot #:apr-mode #:fault-addr #:fault-kind
           #:icount #:memtop #:npages
           #:*xct-depth* #:*pxct-reads* #:*pxct-writes* #:*executed-address*
           #:+st-c+ #:+st-v+ #:+st-nd+ #:+st-t+ #:+st-skip+ #:+st-tp+ #:+st-u+ #:+st-pri+
           ;; memory
           #:machine-trap #:trap-kind #:trap-address #:trap
           #:reg #:translate #:read-word #:write-word #:fetch #:fetch-extension #:load-image
           ;; operands
           #:operand #:operand-kind #:operand-address #:operand-value
           #:evaluate-operand
           ;; cycle
           #:*executors* #:define-executor #:check-word #:execute
           #:enter #:trap-slot #:level-slot #:+trap-slot+ #:+stack-halt+ #:move-isp
           #:pending-level #:take-interrupt #:cycle #:run #:*trap-hook*
           #:sreg #:user-mode-p #:require-exec
           ;; devices
           #:+io-base+ #:+io-limit+ #:io-page-p #:io-read #:io-write
           #:devices #:device #:device-cpu #:device-block #:csr
           #:device-read #:device-write #:device-poll #:device-reset
           #:+csr-ready+ #:+csr-error+ #:+csr-enable+ #:+csr-level+
           #:ready #:requesting-p #:refresh-requests #:install-device #:poll-devices
           #:apr #:pi-device #:+apr-block+ #:+pi-block+
           #:uart #:uart-rx #:uart-tx #:make-uart #:stream-input #:divisor #:buffer #:+uart-level+ #:+second-uart-block+
           #:console-key #:make-console-key #:press-key #:key-filter
           #:+key-level+ #:+key-block+ #:+key-code+
           #:disk #:make-disk #:disk-octets #:disk-path #:disk-read-only #:disk-latency #:disk-size
           #:+disk-block+ #:+disk-level+ #:+disk-present+ #:+block-words+ #:+block-octets+ #:+disk-errors+
           #:clock #:make-clock #:clock-interval #:clock-due-in
           #:+clock-block+ #:+clock-level+ #:+clock-hz+ #:+clock-glance+
           #:net #:net-rx #:net-tx #:make-net #:net-address #:net-input #:net-output #:net-latency #:net-glance #:receive-frame
           #:+net-block+ #:+net-level+ #:+net-accept+ #:+net-address+))
