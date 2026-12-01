# =============================================================================
# g6_smoke.S -- smoke test for the G6 core-mode setup, and the example to copy.
#
# Checks that the framework itself works: firmware boots through secure boot,
# check_eq counts, the trap hook handles an exception (ecall -> skip) and an
# interrupt (CLINT software interrupt -> return), and the mailbox reports PASS.
#
# Run: cd verif/vip_verif && make fw FW=g6_smoke
# =============================================================================
    .include "g6_start.S"

test_main:
    addi sp, sp, -16
    sw   ra, 0(sp)

    # 1. M extension
    li   a0, 7
    li   t0, 6
    mul  a0, a0, t0
    li   a1, 42
    li   a2, 1
    call check_eq

    # 2. DSRAM word write / read-back, then a byte store into it
    li   t0, TEST_DATA
    li   t1, 0x12345678
    sw   t1, 0(t0)
    lw   a0, 0(t0)
    li   a1, 0x12345678
    li   a2, 2
    call check_eq
    li   t0, TEST_DATA
    li   t1, 0xAB
    sb   t1, 1(t0)
    lw   a0, 0(t0)
    li   a1, 0x1234AB78
    li   a2, 3
    call check_eq

    # 3. Exception: ecall from Machine mode, the hook skips it
    la   a0, smoke_hook
    call set_trap_hook
    ecall
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ECALL_M
    li   a2, 4
    call check_eq

    # 4. Interrupt: CLINT software interrupt (msip), the hook clears it
    li   t0, MIE_MSIE
    csrs mie, t0
    csrsi mstatus, MSTATUS_MIE
    li   t0, CLINT_MSIP
    li   t1, 1
    sw   t1, 0(t0)
    li   t2, 1000                      # bounded wait
smoke_wait:
    li   t0, TEST_DATA
    lw   t1, 4(t0)
    bnez t1, smoke_got_irq
    addi t2, t2, -1
    bnez t2, smoke_wait
smoke_got_irq:
    csrci mstatus, MSTATUS_MIE
    li   t0, TEST_DATA
    lw   a0, 4(t0)
    li   a1, 1
    li   a2, 5
    call check_eq                      # exactly one interrupt taken
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_MSI
    li   a2, 6
    call check_eq

    li   a0, 0
    call set_trap_hook
    lw   ra, 0(sp)
    addi sp, sp, 16
    ret

# Trap hook: a0 = mcause. Expected: one ecall, one software interrupt.
smoke_hook:
    li   t0, MCAUSE_ECALL_M
    beq  a0, t0, smoke_hook_ecall
    li   t0, MCAUSE_MSI
    beq  a0, t0, smoke_hook_msi
    li   a0, TRAP_FATAL
    ret
smoke_hook_ecall:
    li   a0, TRAP_SKIP
    ret
smoke_hook_msi:
    li   t0, CLINT_MSIP
    sw   zero, 0(t0)                   # drop the request
    li   t0, TEST_DATA
    lw   t1, 4(t0)
    addi t1, t1, 1
    sw   t1, 4(t0)
    li   a0, TRAP_RETURN
    ret

    .include "g6_lib.S"
