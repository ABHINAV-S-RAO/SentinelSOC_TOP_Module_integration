# =============================================================================
# g6_lib.S -- shared routines for G6 core-mode firmware tests.
# Include it as the LAST line of a test (see g6_start.S for the layout).
#
#   check_eq       a0 = got, a1 = expected, a2 = check id
#                  counts the check; on a mismatch counts a failure, records the
#                  first one in the mailbox and prints it. Clobbers t0-t3.
#   set_trap_hook  a0 = hook address (0 = none). Clobbers t0.
#   puts           a0 = NUL-terminated string. Clobbers t0, t1, a0.
#   puthex         a0 = value, printed as 0xXXXXXXXX. Clobbers t0-t3, a0.
#   putc           a0 = character. Clobbers t0.
#
# Trap hook (optional, per test): called by the trap handler in Machine mode
# with a0 = mcause, a1 = mepc, a2 = mtval, interrupts off. It may use t0-t6
# and a0-a7 freely; it must keep s0-s11 and sp. Return in a0:
#   TRAP_RETURN  resume at mepc (interrupts)
#   TRAP_SKIP    resume at mepc + 4 (skip the faulting instruction)
#   TRAP_FATAL   unexpected trap: the test ends FAILED
# The handler saves mepc and mstatus on the stack, so a hook may re-enable
# interrupts (csrsi mstatus, MSTATUS_MIE) to test nesting.
# =============================================================================

# -----------------------------------------------------------------------------
# Trap handler (all vectors land here)
# -----------------------------------------------------------------------------
    .align 2
g6_trap_entry:
    addi sp, sp, -80
    sw   ra,  0(sp)
    sw   t0,  4(sp)
    sw   t1,  8(sp)
    sw   t2, 12(sp)
    sw   t3, 16(sp)
    sw   t4, 20(sp)
    sw   t5, 24(sp)
    sw   t6, 28(sp)
    sw   a0, 32(sp)
    sw   a1, 36(sp)
    sw   a2, 40(sp)
    sw   a3, 44(sp)
    sw   a4, 48(sp)
    sw   a5, 52(sp)
    sw   a6, 56(sp)
    sw   a7, 60(sp)
    csrr t0, mepc
    sw   t0, 64(sp)
    csrr t0, mstatus
    sw   t0, 68(sp)

    li   t1, MB_BASE
    lw   t2, MB_TRAP_COUNT(t1)
    addi t2, t2, 1
    sw   t2, MB_TRAP_COUNT(t1)
    csrr a0, mcause
    csrr a1, mepc
    csrr a2, mtval
    sw   a0, MB_LAST_MCAUSE(t1)
    sw   a1, MB_LAST_MEPC(t1)
    sw   a2, MB_LAST_MTVAL(t1)
    lw   t0, MB_TRAP_HOOK(t1)
    beqz t0, g6_trap_fatal
    jalr ra, 0(t0)

    lw   t0, 64(sp)                    # saved mepc
    li   t1, TRAP_RETURN
    beq  a0, t1, g6_trap_resume
    li   t1, TRAP_SKIP
    bne  a0, t1, g6_trap_fatal
    addi t0, t0, 4
g6_trap_resume:
    csrw mepc, t0
    lw   t0, 68(sp)
    csrw mstatus, t0
    lw   ra,  0(sp)
    lw   t0,  4(sp)
    lw   t1,  8(sp)
    lw   t2, 12(sp)
    lw   t3, 16(sp)
    lw   t4, 20(sp)
    lw   t5, 24(sp)
    lw   t6, 28(sp)
    lw   a0, 32(sp)
    lw   a1, 36(sp)
    lw   a2, 40(sp)
    lw   a3, 44(sp)
    lw   a4, 48(sp)
    lw   a5, 52(sp)
    lw   a6, 56(sp)
    lw   a7, 60(sp)
    addi sp, sp, 80
    mret

# Unexpected trap: report it, end the test as FAILED, stay here.
g6_trap_fatal:
    csrci mstatus, MSTATUS_MIE
    la   a0, g6_msg_trap
    call puts
    li   t1, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t1)
    call puthex
    la   a0, g6_msg_mepc
    call puts
    li   t1, MB_BASE
    lw   a0, MB_LAST_MEPC(t1)
    call puthex
    la   a0, g6_msg_mtval
    call puts
    li   t1, MB_BASE
    lw   a0, MB_LAST_MTVAL(t1)
    call puthex
    la   a0, g6_msg_nl
    call puts
    li   t1, MB_BASE
    lw   t0, MB_LAST_MCAUSE(t1)
    andi t2, t0, 0x7FF                 # cause code
    bgez t0, g6_trap_fatal_code
    li   t0, 0x800                     # interrupt
    or   t2, t2, t0
g6_trap_fatal_code:
    li   t0, 0xDEADE000
    or   t0, t0, t2
    sw   t0, MB_RESULT(t1)
    j    g6_idle

# -----------------------------------------------------------------------------
# End of test: called when test_main returns
# -----------------------------------------------------------------------------
g6_finish:
    csrci mstatus, MSTATUS_MIE
    li   s1, MB_BASE
    lw   t1, MB_FAILS(s1)
    bnez t1, g6_finish_fail
    lw   t2, MB_CHECKS(s1)
    beqz t2, g6_finish_nochecks
    la   a0, g6_msg_pass
    call puts
    lw   a0, MB_CHECKS(s1)
    call puthex
    la   a0, g6_msg_nl
    call puts
    li   t0, TEST_PASS
    sw   t0, MB_RESULT(s1)
    j    g6_idle
g6_finish_fail:
    la   a0, g6_msg_failed
    call puts
    lw   a0, MB_FAILS(s1)
    call puthex
    la   a0, g6_msg_nl
    call puts
    lw   t1, MB_FAILS(s1)
    andi t1, t1, 0xFF
    li   t0, 0xDEADC000
    or   t0, t0, t1
    sw   t0, MB_RESULT(s1)
    j    g6_idle
g6_finish_nochecks:
    la   a0, g6_msg_nochecks
    call puts
    li   t0, TEST_FAIL
    sw   t0, MB_RESULT(s1)
g6_idle:
    wfi
    j    g6_idle

# -----------------------------------------------------------------------------
# check_eq: a0 = got, a1 = expected, a2 = check id
# -----------------------------------------------------------------------------
check_eq:
    li   t0, MB_BASE
    lw   t1, MB_CHECKS(t0)
    addi t1, t1, 1
    sw   t1, MB_CHECKS(t0)
    beq  a0, a1, check_eq_ok
    lw   t1, MB_FAILS(t0)
    bnez t1, check_eq_count
    sw   a2, MB_FAIL_ID(t0)
    sw   a0, MB_FAIL_GOT(t0)
    sw   a1, MB_FAIL_EXP(t0)
check_eq_count:
    addi t1, t1, 1
    sw   t1, MB_FAILS(t0)
    addi sp, sp, -16
    sw   ra,  0(sp)
    sw   a0,  4(sp)
    sw   a1,  8(sp)
    sw   a2, 12(sp)
    la   a0, g6_msg_chkfail
    call puts
    lw   a0, 12(sp)
    call puthex
    la   a0, g6_msg_got
    call puts
    lw   a0, 4(sp)
    call puthex
    la   a0, g6_msg_exp
    call puts
    lw   a0, 8(sp)
    call puthex
    la   a0, g6_msg_nl
    call puts
    lw   ra,  0(sp)
    lw   a0,  4(sp)
    lw   a1,  8(sp)
    lw   a2, 12(sp)
    addi sp, sp, 16
check_eq_ok:
    ret

# -----------------------------------------------------------------------------
# set_trap_hook: a0 = hook address (0 = none)
# -----------------------------------------------------------------------------
set_trap_hook:
    li   t0, MB_BASE
    sw   a0, MB_TRAP_HOOK(t0)
    ret

# -----------------------------------------------------------------------------
# UART output (polled; the BootROM configured the UART)
# -----------------------------------------------------------------------------
putc:
    li   t0, UART_BASE
putc_wait:
    lw   t0, UART_LSR(t0)
    andi t0, t0, 0x20                  # THR empty
    beqz t0, putc
    li   t0, UART_BASE
    sw   a0, 0(t0)
    ret

puts:
    lbu  t1, 0(a0)
    beqz t1, puts_done
puts_wait:
    li   t0, UART_BASE
    lw   t0, UART_LSR(t0)
    andi t0, t0, 0x20
    beqz t0, puts_wait
    li   t0, UART_BASE
    sw   t1, 0(t0)
    addi a0, a0, 1
    j    puts
puts_done:
    ret

puthex:
    mv   t3, a0
    li   t2, 8
    li   t1, '0'
puthex_0x:
    li   t0, UART_BASE
    lw   t0, UART_LSR(t0)
    andi t0, t0, 0x20
    beqz t0, puthex_0x
    li   t0, UART_BASE
    sw   t1, 0(t0)
    li   t0, 'x'
    beq  t1, t0, puthex_digit
    li   t1, 'x'
    j    puthex_0x
puthex_digit:
    srli t1, t3, 28
    slli t3, t3, 4
    li   t0, 10
    bltu t1, t0, puthex_num
    addi t1, t1, 'A' - 10
    j    puthex_send
puthex_num:
    addi t1, t1, '0'
puthex_send:
    li   t0, UART_BASE
    lw   t0, UART_LSR(t0)
    andi t0, t0, 0x20
    beqz t0, puthex_send
    li   t0, UART_BASE
    sw   t1, 0(t0)
    addi t2, t2, -1
    bnez t2, puthex_digit
    ret

# -----------------------------------------------------------------------------
# Messages
# -----------------------------------------------------------------------------
g6_msg_start:    .asciz "[FW] test start\r\n"
g6_msg_pass:     .asciz "[FW] PASS, checks: "
g6_msg_failed:   .asciz "[FW] FAILED, failed checks: "
g6_msg_nochecks: .asciz "[FW] FAILED: test_main ran no checks\r\n"
g6_msg_chkfail:  .asciz "[FW] FAIL check "
g6_msg_got:      .asciz " got "
g6_msg_exp:      .asciz " expected "
g6_msg_trap:     .asciz "[FW] UNEXPECTED TRAP mcause="
g6_msg_mepc:     .asciz " mepc="
g6_msg_mtval:    .asciz " mtval="
g6_msg_nl:       .asciz "\r\n"
    .align 2
