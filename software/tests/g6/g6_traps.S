# =============================================================================
# g6_traps.S -- Checklist 6.13: Trap Robustness (fw mode)
#
# Exercises Ibex + SentinelSoC trap/exception/interrupt handling end to end:
#   1. Illegal instructions (0xFFFFFFFF, 0x00000000, unimplemented CSR 0xBFF,
#      write to read-only CSR mhartid, M-mode access to debug CSR dcsr)
#      with mcause / mepc / mtval verification.
#   2. ecall (M-mode mcause=11) & ebreak (mcause=3).
#   3. Misaligned load/store:
#        - Inside DSRAM: verified HW-split via Ibex LSU without trapping.
#        - Crossing DSRAM end boundary (0x0002_0FFE -> 0x0002_1000): verified
#          Load/Store Access Fault (mcause=5/7, mtval=0x0002_1000).
#   4. Load, Store, and Instruction Fetch Access Faults (mcause=5, 7, 1):
#        - Unmapped 0x0006_0000, BUF 0x0004_0000, APB hole 0x1050_4000,
#          post-boot BootROM read/write/exec denial, VERIFY priv denial.
#   5. User-mode (U-mode) execution, U-mode ecall (mcause=8), U-mode illegal
#      CSR access (mcause=2), clean trap-hook escalation back to M-mode.
#   6. Interrupt masking (mstatus.MIE=0 & mie bits) + 3-level deep nested IRQ
#      chain (MTI -> MEI -> MSI -> synchronous ecall inside ISR) with exact
#      entry/exit trace verification and callee-saved register checks (s0..s5).
# =============================================================================
    .include "g6_start.S"

    .equ MCAUSE_IFETCH_FAULT, 1
    .equ UART_IER,  0x04
    .equ UART_IIR,  0x08
    .equ UART_LCR,  0x0C

    # TEST_DATA scratch offsets
    .equ OFF_TRACE_IDX,   32
    .equ OFF_NEST_MODE,   36
    .equ OFF_GOT_MTI,     40
    .equ OFF_GOT_MEI,     44
    .equ OFF_GOT_MSI,     48
    .equ OFF_EXP_CAUSE,   52
    .equ OFF_FETCH_RECOV, 56
    .equ OFF_EXIT_UMODE,  60
    .equ OFF_TRACE_BUF,   64

test_main:
    addi sp, sp, -32
    sw   ra, 0(sp)                     # leave 0x0002_0FFC unused padding

    # Callee-saved sentinels preserved across all traps & nested ISRs
    li   s0, 0xCAFE0000
    li   s1, 0xCAFE0001
    li   s2, 0xCAFE0002
    li   s3, 0xCAFE0003
    li   s4, 0xCAFE0004
    li   s5, 0xCAFE0005

    li   t0, MB_BASE
    li   t1, 1
    sw   t1, MB_PROGRESS(t0)

    la   a0, trap_hook
    call set_trap_hook

    # ------------------------------------------------------------------
    # 1. Illegal instruction exceptions (mcause = 2)
    # ------------------------------------------------------------------
    li   t0, TEST_DATA
    li   t1, MCAUSE_ILLEGAL
    sw   t1, OFF_EXP_CAUSE(t0)

ill_all1:
    .word 0xFFFFFFFF
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ILLEGAL
    li   a2, 1
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0xFFFFFFFF
    li   a2, 2
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MEPC(t0)
    la   a1, ill_all1
    li   a2, 3
    call check_eq

ill_zero:
    .word 0x00000000
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ILLEGAL
    li   a2, 4
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0
    li   a2, 5
    call check_eq

ill_csr_unimp:
    csrr t2, 0xBFF
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ILLEGAL
    li   a2, 6
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MEPC(t0)
    la   a1, ill_csr_unimp
    li   a2, 7
    call check_eq

    li   t2, 1
ill_csr_ro:
    csrw mhartid, t2
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ILLEGAL
    li   a2, 8
    call check_eq

ill_csr_dbg:
    csrr t2, dcsr
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ILLEGAL
    li   a2, 9
    call check_eq

    # ------------------------------------------------------------------
    # 2. ecall (M-mode mcause=11) & ebreak (mcause=3)
    # ------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 2
    sw   t1, MB_PROGRESS(t0)

    li   t0, TEST_DATA
    li   t1, MCAUSE_ECALL_M
    sw   t1, OFF_EXP_CAUSE(t0)
ecall_m_pc:
    ecall
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ECALL_M
    li   a2, 10
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MEPC(t0)
    la   a1, ecall_m_pc
    li   a2, 11
    call check_eq

    li   t0, TEST_DATA
    li   t1, MCAUSE_BREAK
    sw   t1, OFF_EXP_CAUSE(t0)
ebreak_m_pc:
    ebreak
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_BREAK
    li   a2, 12
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MEPC(t0)
    la   a1, ebreak_m_pc
    li   a2, 13
    call check_eq

    # ------------------------------------------------------------------
    # 3. Misaligned load/store: HW split in DSRAM vs boundary fault
    # ------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 3
    sw   t1, MB_PROGRESS(t0)

    lw   t6, MB_TRAP_COUNT(t0)
    li   t0, TEST_DATA
    li   t1, 0x11223344
    sw   t1, 0(t0)
    li   t1, 0x55667788
    sw   t1, 4(t0)

    lw   a0, 1(t0)
    li   a1, 0x88112233
    li   a2, 14
    call check_eq

    li   t0, TEST_DATA
    lw   a0, 2(t0)
    li   a1, 0x77881122
    li   a2, 15
    call check_eq

    li   t0, TEST_DATA
    lh   a0, 3(t0)
    li   a1, 0xFFFF8811
    li   a2, 16
    call check_eq

    li   t0, TEST_DATA
    lhu  a0, 3(t0)
    li   a1, 0x00008811
    li   a2, 17
    call check_eq

    li   t0, TEST_DATA
    li   t1, 0xAABBCCDD
    sw   t1, 1(t0)
    lw   a0, 0(t0)
    li   a1, 0xBBCCDD44
    li   a2, 18
    call check_eq
    li   t0, TEST_DATA
    lw   a0, 4(t0)
    li   a1, 0x556677AA
    li   a2, 19
    call check_eq

    li   t0, MB_BASE
    lw   a0, MB_TRAP_COUNT(t0)
    mv   a1, t6
    li   a2, 20                        # zero traps during aligned/unaligned DSRAM
    call check_eq

    # Misaligned load straddling DSRAM end (0x0002_0FFE -> 0x0002_1000 fault)
    li   t0, TEST_DATA
    li   t1, MCAUSE_LD_FAULT
    sw   t1, OFF_EXP_CAUSE(t0)
    li   t2, 0x00020FFC
    lw   t3, 2(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_LD_FAULT
    li   a2, 21
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0x00021000
    li   a2, 22
    call check_eq

    # Misaligned store straddling DSRAM end (0x0002_0FFE -> 0x0002_1000 fault)
    li   t0, TEST_DATA
    li   t1, MCAUSE_ST_FAULT
    sw   t1, OFF_EXP_CAUSE(t0)
    li   t2, 0x00020FFC
    sw   zero, 2(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ST_FAULT
    li   a2, 23
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0x00021000
    li   a2, 24
    call check_eq

    # ------------------------------------------------------------------
    # 4. Load, Store, and Instruction Fetch Access Faults (mcause = 5, 7, 1)
    # ------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 4
    sw   t1, MB_PROGRESS(t0)

    li   t0, TEST_DATA
    li   t1, MCAUSE_LD_FAULT
    sw   t1, OFF_EXP_CAUSE(t0)

    li   t2, 0x00060000                # unmapped hole load
    lw   t3, 0(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0x00060000
    li   a2, 25
    call check_eq

    li   t2, 0x00040000                # unimplemented BUF load
    lb   t3, 0(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0x00040000
    li   a2, 26
    call check_eq

    li   t2, BOOTROM_BASE              # post-boot BootROM data read denied
    lw   t3, 0(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_LD_FAULT
    li   a2, 27
    call check_eq

    li   t2, 0x10504000                # unmapped APB PSLVERR load
    lw   t3, 0(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0x10504000
    li   a2, 28
    call check_eq

    li   t0, TEST_DATA
    li   t1, MCAUSE_ST_FAULT
    sw   t1, OFF_EXP_CAUSE(t0)

    li   t2, BOOTROM_BASE              # BootROM store denied
    sb   zero, 0(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ST_FAULT
    li   a2, 29
    call check_eq

    li   t2, VERIFY_BASE               # post-boot VERIFY write priv_denied
    sw   zero, 0(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, VERIFY_BASE
    li   a2, 30
    call check_eq

    li   t2, 0x10504000                # unmapped APB PSLVERR store
    sw   zero, 0(t2)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0x10504000
    li   a2, 31
    call check_eq

    # Instruction fetch access fault (unmapped 0x0006_0000 & post-boot BootROM)
    li   t0, TEST_DATA
    li   t1, MCAUSE_IFETCH_FAULT
    sw   t1, OFF_EXP_CAUSE(t0)
    la   t1, fetch_fault_ok1
    sw   t1, OFF_FETCH_RECOV(t0)
    li   t2, 0x00060000
    jr   t2
fetch_fault_ok1:
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_IFETCH_FAULT
    li   a2, 32
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MTVAL(t0)
    li   a1, 0x00060000
    li   a2, 33
    call check_eq

    li   t0, TEST_DATA
    la   t1, fetch_fault_ok2
    sw   t1, OFF_FETCH_RECOV(t0)
    li   t2, BOOTROM_BASE
    jr   t2
fetch_fault_ok2:
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_IFETCH_FAULT
    li   a2, 34
    call check_eq

    # ------------------------------------------------------------------
    # 5. User mode (U-mode): ecall (mcause=8) & CSR priv fault (mcause=2)
    # ------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 5
    sw   t1, MB_PROGRESS(t0)

    li   t0, TEST_DATA
    li   t1, MCAUSE_ECALL_U
    sw   t1, OFF_EXP_CAUSE(t0)
    sw   zero, OFF_EXIT_UMODE(t0)

    la   t2, umode_entry
    csrw mepc, t2
    li   t2, 0x1800                    # clear MPP -> PRIV_LVL_U
    csrc mstatus, t2
    mret

umode_entry:
    ecall                              # mcause = 8 (stay in U-mode)
    li   t0, TEST_DATA
    li   t1, 1
    sw   t1, 12(t0)                    # ran in U-mode after ecall

    li   t1, MCAUSE_ILLEGAL
    sw   t1, OFF_EXP_CAUSE(t0)
    li   t1, 1
    sw   t1, OFF_EXIT_UMODE(t0)        # hook restores MPP=M on this trap
    csrr t2, mstatus                   # illegal in U-mode -> back to M-mode

    # Now back in Machine mode
    li   t0, TEST_DATA
    lw   a0, 12(t0)
    li   a1, 1
    li   a2, 35
    call check_eq
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ILLEGAL
    li   a2, 36
    call check_eq

    # ------------------------------------------------------------------
    # 6. IRQ masking + 3-level nested IRQ (MTI -> MEI -> MSI -> ecall)
    # ------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 6
    sw   t1, MB_PROGRESS(t0)

    # Drain UART TX FIFO before using THRE IRQ
uart_wait_tx:
    li   t0, UART_BASE
    lw   t1, UART_LSR(t0)
    andi t1, t1, 0x20
    beqz t1, uart_wait_tx

    # Test mstatus.MIE masking & mie masking using CLINT_MSIP
    li   t0, TEST_DATA
    li   t1, MCAUSE_MSI
    sw   t1, OFF_EXP_CAUSE(t0)
    sw   zero, OFF_NEST_MODE(t0)
    li   t0, MB_BASE
    lw   t6, MB_TRAP_COUNT(t0)

    csrci mstatus, MSTATUS_MIE
    li   t1, MIE_MSIE
    csrw mie, t1
    li   t0, CLINT_MSIP
    li   t1, 1
    sw   t1, 0(t0)
    li   t2, 30
mask_spin1:
    addi t2, t2, -1
    bnez t2, mask_spin1

    li   t0, MB_BASE
    lw   a0, MB_TRAP_COUNT(t0)
    mv   a1, t6                        # must still be masked (MIE=0)
    li   a2, 37
    call check_eq

    csrw mie, zero
    csrsi mstatus, MSTATUS_MIE
    li   t2, 30
mask_spin2:
    addi t2, t2, -1
    bnez t2, mask_spin2

    li   t0, MB_BASE
    lw   a0, MB_TRAP_COUNT(t0)
    mv   a1, t6                        # must still be masked (mie.MSIE=0)
    li   a2, 38
    call check_eq

    li   t1, MIE_MSIE
    csrs mie, t1                       # fires immediately
    li   t2, 50
wait_msi_fire:
    addi t2, t2, -1
    bnez t2, wait_msi_fire
    csrci mstatus, MSTATUS_MIE

    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_MSI
    li   a2, 39
    call check_eq

    # Setup PLIC UART source (id=1) for nested MEI
    li   t0, PLIC_BASE
    li   t1, 1
    sw   t1, 4(t0)                     # priority[1] = 1
    li   t0, PLIC_ENABLE
    li   t1, 2
    sw   t1, 0(t0)                     # enable source 1 (bit 1)
    li   t0, PLIC_THRESH
    sw   zero, 0(t0)

    # Clear nested trace state
    li   t0, TEST_DATA
    sw   zero, OFF_TRACE_IDX(t0)
    sw   zero, OFF_GOT_MTI(t0)
    sw   zero, OFF_GOT_MEI(t0)
    sw   zero, OFF_GOT_MSI(t0)
    li   t1, 1
    sw   t1, OFF_NEST_MODE(t0)

    # Arm CLINT mtimecmp = 0 -> immediate MTI
    li   t1, MIE_MEIE | MIE_MTIE | MIE_MSIE
    csrw mie, t1
    li   t0, CLINT_MTIMECMP_HI
    sw   zero, 0(t0)
    li   t0, CLINT_MTIMECMP_LO
    sw   zero, 0(t0)
    csrsi mstatus, MSTATUS_MIE

    li   t2, 500
nest_wait_done:
    li   t0, TEST_DATA
    lw   t1, OFF_TRACE_IDX(t0)
    li   t3, 7
    beq  t1, t3, nest_finished
    addi t2, t2, -1
    bnez t2, nest_wait_done

nest_finished:
    csrci mstatus, MSTATUS_MIE
    csrw mie, zero

    li   t0, TEST_DATA
    lw   a0, OFF_TRACE_IDX(t0)
    li   a1, 7
    li   a2, 40
    call check_eq

    # Expected exact trace: [0x11, 0x22, 0x33, 0xEE, 0x34, 0x24, 0x14]
    li   t0, TEST_DATA
    lw   a0, OFF_TRACE_BUF+0(t0)
    li   a1, 0x11
    li   a2, 41
    call check_eq
    li   t0, TEST_DATA
    lw   a0, OFF_TRACE_BUF+4(t0)
    li   a1, 0x22
    li   a2, 42
    call check_eq
    li   t0, TEST_DATA
    lw   a0, OFF_TRACE_BUF+8(t0)
    li   a1, 0x33
    li   a2, 43
    call check_eq
    li   t0, TEST_DATA
    lw   a0, OFF_TRACE_BUF+12(t0)
    li   a1, 0xEE
    li   a2, 44
    call check_eq
    li   t0, TEST_DATA
    lw   a0, OFF_TRACE_BUF+16(t0)
    li   a1, 0x34
    li   a2, 45
    call check_eq
    li   t0, TEST_DATA
    lw   a0, OFF_TRACE_BUF+20(t0)
    li   a1, 0x24
    li   a2, 46
    call check_eq
    li   t0, TEST_DATA
    lw   a0, OFF_TRACE_BUF+24(t0)
    li   a1, 0x14
    li   a2, 47
    call check_eq

    # Verify callee-saved sentinels s0..s5 intact after all traps
    mv   a0, s0
    li   a1, 0xCAFE0000
    li   a2, 48
    call check_eq
    mv   a0, s1
    li   a1, 0xCAFE0001
    li   a2, 49
    call check_eq
    mv   a0, s2
    li   a1, 0xCAFE0002
    li   a2, 50
    call check_eq
    mv   a0, s3
    li   a1, 0xCAFE0003
    li   a2, 51
    call check_eq
    mv   a0, s4
    li   a1, 0xCAFE0004
    li   a2, 52
    call check_eq
    mv   a0, s5
    li   a1, 0xCAFE0005
    li   a2, 53
    call check_eq

    li   a0, 0
    call set_trap_hook
    lw   ra, 0(sp)
    addi sp, sp, 32
    ret

# ---------------------------------------------------------------------
# Helpers (must only clobber t0-t6 / a0-a7)
# ---------------------------------------------------------------------
log_trace:                             # a3 = event code
    li   t0, TEST_DATA
    lw   t1, OFF_TRACE_IDX(t0)
    slli t2, t1, 2
    add  t3, t0, t2
    sw   a3, OFF_TRACE_BUF(t3)
    addi t1, t1, 1
    sw   t1, OFF_TRACE_IDX(t0)
    ret

# ---------------------------------------------------------------------
# Unified trap hook: a0 = mcause, a1 = mepc, a2 = mtval
# ---------------------------------------------------------------------
trap_hook:
    li   t0, TEST_DATA
    lw   t1, OFF_NEST_MODE(t0)
    bnez t1, hook_nested

    # Normal exception / MSI mode
    lw   t2, OFF_EXP_CAUSE(t0)
    bne  a0, t2, hook_fatal

    li   t3, MCAUSE_MSI
    beq  a0, t3, hook_clear_msi

    li   t3, MCAUSE_IFETCH_FAULT
    beq  a0, t3, hook_ifetch_recover

    lw   t3, OFF_EXIT_UMODE(t0)
    beqz t3, hook_skip
    lw   t4, 68(sp)                    # saved mstatus in g6_trap_entry frame
    li   t5, 0x1800                    # MPP = PRIV_LVL_M
    or   t4, t4, t5
    sw   t4, 68(sp)
    sw   zero, OFF_EXIT_UMODE(t0)
hook_skip:
    li   a0, TRAP_SKIP
    ret

hook_ifetch_recover:
    lw   t4, OFF_FETCH_RECOV(t0)
    sw   t4, 64(sp)                    # overwrite saved mepc
    li   a0, TRAP_RETURN
    ret

hook_clear_msi:
    li   t4, CLINT_MSIP
    sw   zero, 0(t4)
    li   a0, TRAP_RETURN
    ret

hook_nested:
    li   t3, MCAUSE_MTI
    beq  a0, t3, nest_mti
    li   t3, MCAUSE_MEI
    beq  a0, t3, nest_mei
    li   t3, MCAUSE_MSI
    beq  a0, t3, nest_msi
    li   t3, MCAUSE_ECALL_M
    beq  a0, t3, nest_ecall
hook_fatal:
    li   a0, TRAP_FATAL
    ret

nest_mti:
    addi sp, sp, -16
    sw   ra, 0(sp)
    li   t4, CLINT_MTIMECMP_HI
    li   t5, -1
    sw   t5, 0(t4)
    li   t4, CLINT_MTIMECMP_LO
    sw   t5, 0(t4)
    li   a3, 0x11
    call log_trace
    li   t0, TEST_DATA
    li   t1, 1
    sw   t1, OFF_GOT_MTI(t0)
    csrsi mstatus, MSTATUS_MIE         # allow MEI inside MTI
    li   t4, UART_BASE
    li   t5, 3
    sw   t5, UART_LCR(t4)
    li   t5, 2
    sw   t5, UART_IER(t4)              # trigger UART THRE -> PLIC MEI
    li   t2, 200
nest_mti_wait:
    li   t0, TEST_DATA
    lw   t1, OFF_GOT_MEI(t0)
    bnez t1, nest_mti_exit
    addi t2, t2, -1
    bnez t2, nest_mti_wait
nest_mti_exit:
    csrci mstatus, MSTATUS_MIE
    li   a3, 0x14
    call log_trace
    lw   ra, 0(sp)
    addi sp, sp, 16
    li   a0, TRAP_RETURN
    ret

nest_mei:
    addi sp, sp, -16
    sw   ra, 0(sp)
    li   t4, PLIC_CLAIM
    lw   t5, 0(t4)                     # claim IRQ_UART
    li   t6, UART_BASE
    sw   zero, UART_IER(t6)            # disable UART THRE enable
    lw   zero, UART_IIR(t6)            # read IIR to clear latched THRE interrupt
    sw   t5, 0(t4)                     # complete PLIC after source is low
    li   a3, 0x22
    call log_trace
    li   t0, TEST_DATA
    li   t1, 1
    sw   t1, OFF_GOT_MEI(t0)
    csrsi mstatus, MSTATUS_MIE         # allow MSI inside MEI
    li   t4, CLINT_MSIP
    li   t5, 1
    sw   t5, 0(t4)                     # trigger CLINT MSI
    li   t2, 200
nest_mei_wait:
    li   t0, TEST_DATA
    lw   t1, OFF_GOT_MSI(t0)
    bnez t1, nest_mei_exit
    addi t2, t2, -1
    bnez t2, nest_mei_wait
nest_mei_exit:
    csrci mstatus, MSTATUS_MIE
    li   a3, 0x24
    call log_trace
    lw   ra, 0(sp)
    addi sp, sp, 16
    li   a0, TRAP_RETURN
    ret

nest_msi:
    addi sp, sp, -16
    sw   ra, 0(sp)
    li   t4, CLINT_MSIP
    sw   zero, 0(t4)
    li   a3, 0x33
    call log_trace
    li   t0, TEST_DATA
    li   t1, 1
    sw   t1, OFF_GOT_MSI(t0)
    ecall                              # synchronous exception inside Level-3 ISR
    li   a3, 0x34
    call log_trace
    lw   ra, 0(sp)
    addi sp, sp, 16
    li   a0, TRAP_RETURN
    ret

nest_ecall:
    addi sp, sp, -16
    sw   ra, 0(sp)
    li   a3, 0xEE
    call log_trace
    lw   ra, 0(sp)
    addi sp, sp, 16
    li   a0, TRAP_SKIP
    ret

    .include "g6_lib.S"

