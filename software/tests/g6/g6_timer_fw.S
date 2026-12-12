# =============================================================================
# g6_timer_fw.S -- Exhaustive APB Timer 0 & 1 core-mode verification firmware
#                  (Checklist 6.4 / 6.16, runs with soc_timer_fw_test).
#
# Exercises APB Timer 0 (0x1050_1000) & Timer 1 (0x1050_1010) from Ibex:
#   1. Reset state (VALUE, CTRL, CMP == 0 on both timers)
#   2. Full 32-bit toggle patterns (0xAAAAAAAA, 0x55555555, 0xFFFFFFFF, 0x0)
#      on VALUE and CMP for T0 and T1; writing CMP clears VALUE to 0
#   3. Unimplemented APB offsets (+0x0C, +0x1C) read/write isolation
#   4. Prescalers 0..7 + mid-run prescaler shrink (cycle_counter > prescaler)
#      + pause/resume VALUE retention
#   5. All 4 raw timer IRQs routed through PLIC source 5 (IRQ_TIMER) -> Ibex MEI:
#        - Timer 0 overflow (timer_irqs[0])
#        - Timer 0 compare  (timer_irqs[1])
#        - Timer 1 overflow (timer_irqs[2])
#        - Timer 1 compare  (timer_irqs[3])
#   6. Concurrent dual-timer execution (T0 CMP=80 & T1 CMP=400 staggered IRQs)
#
# Monitored externally via timer_irq_if VIP in soc_timer_fw_test.
# =============================================================================
    .include "g6_start.S"

    .equ TD_MEI_CNT,    0x00
    .equ TD_LAST_PLIC,  0x04
    .equ TD_CONCUR,     0x08

test_main:
    addi sp, sp, -32
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    sw   s2, 12(sp)
    sw   s3, 16(sp)

    li   s0, TEST_DATA
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    sw   zero, TD_CONCUR(s0)

    la   a0, timer_hook
    call set_trap_hook

    li   s1, TIMER_BASE

    # =========================================================================
    # 1. Reset state check (VALUE, CTRL, CMP == 0 on T0 & T1)
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 1
    sw   t1, MB_PROGRESS(t0)

    lw   a0, 0x00(s1)
    li   a1, 0
    li   a2, 1
    call check_eq

    lw   a0, 0x04(s1)
    li   a1, 0
    li   a2, 2
    call check_eq

    lw   a0, 0x08(s1)
    li   a1, 0
    li   a2, 3
    call check_eq

    lw   a0, 0x10(s1)
    li   a1, 0
    li   a2, 4
    call check_eq

    lw   a0, 0x14(s1)
    li   a1, 0
    li   a2, 5
    call check_eq

    lw   a0, 0x18(s1)
    li   a1, 0
    li   a2, 6
    call check_eq

    # =========================================================================
    # 2. Full 32-bit bit-toggle patterns + CMP write-clears-VALUE (T0 & T1)
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 2
    sw   t1, MB_PROGRESS(t0)

    # T0: 0xAAAAAAAA & 0x55555555 (write CMP first because CMP write clears VALUE)
    li   s2, 0xAAAAAAAA
    li   s3, 0x55555555
    sw   s2, 0x08(s1)                  # T0_CMP
    sw   s3, 0x00(s1)                  # T0_VALUE
    lw   a0, 0x08(s1)
    mv   a1, s2
    li   a2, 7
    call check_eq
    lw   a0, 0x00(s1)
    mv   a1, s3
    li   a2, 8
    call check_eq

    sw   s3, 0x08(s1)                  # T0_CMP = 0x55555555 (also clears T0_VALUE)
    lw   a0, 0x00(s1)                  # check CMP write cleared VALUE
    li   a1, 0
    li   a2, 9
    call check_eq
    sw   s2, 0x00(s1)                  # T0_VALUE = 0xAAAAAAAA
    lw   a0, 0x08(s1)
    mv   a1, s3
    li   a2, 10
    call check_eq
    lw   a0, 0x00(s1)
    mv   a1, s2
    li   a2, 11
    call check_eq

    # T0: 0xFFFFFFFF on CMP and 0xFFFFFFFE on VALUE (0xFFFFFFFF on VALUE triggers hw rollover)
    li   s2, -1
    li   s3, 0xFFFFFFFE
    sw   s2, 0x08(s1)
    sw   s3, 0x00(s1)
    lw   a0, 0x08(s1)
    mv   a1, s2
    li   a2, 12
    call check_eq
    lw   a0, 0x00(s1)
    mv   a1, s3
    li   a2, 13
    call check_eq
    sw   zero, 0x08(s1)                # T0_CMP=0, clears T0_VALUE

    # T1: 0xAAAAAAAA & 0x55555555
    li   s2, 0xAAAAAAAA
    li   s3, 0x55555555
    sw   s2, 0x18(s1)                  # T1_CMP
    sw   s3, 0x10(s1)                  # T1_VALUE
    lw   a0, 0x18(s1)
    mv   a1, s2
    li   a2, 14
    call check_eq
    lw   a0, 0x10(s1)
    mv   a1, s3
    li   a2, 15
    call check_eq

    sw   s3, 0x18(s1)                  # T1_CMP write clears T1_VALUE
    lw   a0, 0x10(s1)
    li   a1, 0
    li   a2, 16
    call check_eq
    sw   s2, 0x10(s1)
    lw   a0, 0x18(s1)
    mv   a1, s3
    li   a2, 17
    call check_eq
    lw   a0, 0x10(s1)
    mv   a1, s2
    li   a2, 18
    call check_eq

    # T1: 0xFFFFFFFF on CMP and 0xFFFFFFFE on VALUE (0xFFFFFFFF on VALUE triggers hw rollover)
    li   s2, -1
    li   s3, 0xFFFFFFFE
    sw   s2, 0x18(s1)
    sw   s3, 0x10(s1)
    lw   a0, 0x18(s1)
    mv   a1, s2
    li   a2, 19
    call check_eq
    lw   a0, 0x10(s1)
    mv   a1, s3
    li   a2, 20
    call check_eq
    sw   zero, 0x18(s1)                # T1_CMP=0, clears T1_VALUE

    # =========================================================================
    # 3. Unimplemented register offsets (+0x0C, +0x1C) R/W isolation
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 3
    sw   t1, MB_PROGRESS(t0)

    li   s2, 0x12345678
    li   s3, 0xCAFEBABE
    sw   s2, 0x08(s1)                  # T0_CMP
    sw   s3, 0x00(s1)                  # T0_VALUE
    sw   s3, 0x18(s1)                  # T1_CMP
    sw   s2, 0x10(s1)                  # T1_VALUE

    li   t0, 0xA5A55A5A
    sw   t0, 0x0C(s1)                  # write T0 unimplemented
    lw   zero, 0x0C(s1)                # read  T0 unimplemented
    sw   t0, 0x1C(s1)                  # write T1 unimplemented
    lw   zero, 0x1C(s1)                # read  T1 unimplemented

    lw   a0, 0x08(s1)
    mv   a1, s2
    li   a2, 21
    call check_eq
    lw   a0, 0x00(s1)
    mv   a1, s3
    li   a2, 22
    call check_eq
    lw   a0, 0x18(s1)
    mv   a1, s3
    li   a2, 23
    call check_eq
    lw   a0, 0x10(s1)
    mv   a1, s2
    li   a2, 24
    call check_eq

    sw   zero, 0x08(s1)
    sw   zero, 0x18(s1)

    # =========================================================================
    # 4. Pause/resume, prescalers 0..7, and mid-run prescaler shrink
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 4
    sw   t1, MB_PROGRESS(t0)

    # Pause & resume on T0
    li   t0, 1
    sw   t0, 0x04(s1)
    li   t1, 25
t0_pause_spin1:
    addi t1, t1, -1
    bnez t1, t0_pause_spin1
    sw   zero, 0x04(s1)                # pause
    lw   s2, 0x00(s1)                  # snapshot while paused
    li   t1, 25
t0_pause_spin2:
    addi t1, t1, -1
    bnez t1, t0_pause_spin2
    lw   a0, 0x00(s1)
    mv   a1, s2
    li   a2, 25
    call check_eq                      # must stay frozen while paused

    li   t0, 1
    sw   t0, 0x04(s1)                  # resume
    li   t1, 25
t0_pause_spin3:
    addi t1, t1, -1
    bnez t1, t0_pause_spin3
    sw   zero, 0x04(s1)
    lw   s3, 0x00(s1)
    sltu a0, s2, s3                    # s3 > s2
    li   a1, 1
    li   a2, 26
    call check_eq

    # Toggle CTRL upper unused bits [31:6] & [2:1] (enable=0) on T0 & T1,
    # plus PADDR[11:5] via mirrored alias +0xFE0 / +0xFF0
    li   s2, 0xFFFFFFFE
    sw   s2, 0x04(s1)                  # T0_CTRL all upper/presc bits=1, en=0
    lw   a0, 0x04(s1)
    mv   a1, s2
    li   a2, 27
    call check_eq
    sw   zero, 0x04(s1)

    sw   s2, 0x14(s1)                  # T1_CTRL all upper/presc bits=1, en=0
    lw   a0, 0x14(s1)
    mv   a1, s2
    li   a2, 28
    call check_eq
    sw   zero, 0x14(s1)

    li   t0, TIMER_BASE + 0xFE0        # toggles PADDR[11:5] = 7'h7F (T0 alias)
    li   s2, 0xA5A55A5A
    sw   s2, 0x00(t0)
    lw   a0, 0x00(t0)
    mv   a1, s2
    li   a2, 29
    call check_eq
    sw   zero, 0x08(s1)                # clear T0_VALUE

    li   t0, TIMER_BASE + 0xFF0        # toggles PADDR[11:5] = 7'h7F (T1 alias)
    sw   s2, 0x00(t0)
    lw   a0, 0x00(t0)
    mv   a1, s2
    li   a2, 69
    call check_eq
    sw   zero, 0x18(s1)                # clear T1_VALUE

    # Prescaler sweep 0..7 on T0 (each runs briefly, must advance >= 1)
    li   s2, 0                         # prescaler index
    li   s3, 8
t0_presc_loop:
    sw   zero, 0x08(s1)                # clear VALUE
    slli t0, s2, 3
    ori  t0, t0, 1
    sw   t0, 0x04(s1)                  # enable with prescaler = s2
    lw   t2, 0x04(s1)                  # readback CTRL
    mv   a0, t2
    mv   a1, t0
    addi a2, s2, 30                    # check ids 30..37
    call check_eq
    li   t1, 60
t0_presc_spin:
    addi t1, t1, -1
    bnez t1, t0_presc_spin
    sw   zero, 0x04(s1)
    lw   t3, 0x00(s1)
    sltu a0, zero, t3
    li   a1, 1
    addi a2, s2, 40                    # check ids 40..47
    call check_eq
    addi s2, s2, 1
    blt  s2, s3, t0_presc_loop

    # Mid-run prescaler shrink (p=7 -> p=0) on T0 & T1 to hit cycle_counter >= prescaler
    sw   zero, 0x08(s1)
    li   t0, 0x39                      # prescaler=7, en=1
    sw   t0, 0x04(s1)
    nop
    nop
    nop
    li   t0, 0x01                      # shrink to prescaler=0 while active
    sw   t0, 0x04(s1)
    li   t1, 20
t0_shrink_spin:
    addi t1, t1, -1
    bnez t1, t0_shrink_spin
    sw   zero, 0x04(s1)
    lw   t2, 0x00(s1)
    sltu a0, zero, t2
    li   a1, 1
    li   a2, 50
    call check_eq

    sw   zero, 0x18(s1)
    li   t0, 0x39                      # T1 prescaler=7, en=1
    sw   t0, 0x14(s1)
    nop
    nop
    nop
    li   t0, 0x09                      # T1 shrink to prescaler=1 while active
    sw   t0, 0x14(s1)
    li   t1, 40
t1_shrink_spin:
    addi t1, t1, -1
    bnez t1, t1_shrink_spin
    sw   zero, 0x14(s1)
    lw   t2, 0x10(s1)
    sltu a0, zero, t2
    li   a1, 1
    li   a2, 51
    call check_eq
    sw   zero, 0x18(s1)

    # =========================================================================
    # 5. All 4 hardware timer IRQs via PLIC source 5 (IRQ_TIMER) -> Ibex MEI
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 10
    sw   t1, MB_PROGRESS(t0)

    li   t0, PLIC_BASE + (IRQ_TIMER * 4)
    li   t1, 1
    sw   t1, 0(t0)
    li   t0, PLIC_THRESH
    sw   zero, 0(t0)
    li   t0, PLIC_ENABLE
    li   t1, (1 << IRQ_TIMER)
    sw   t1, 0(t0)
    li   t0, MIE_MEIE
    csrs mie, t0
    csrsi mstatus, MSTATUS_MIE

    # 5a. Timer 0 Overflow IRQ (timer_irqs[0])
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    sw   zero, 0x08(s1)                # T0_CMP = 0
    li   t0, 0xFFFFFFE0
    sw   t0, 0x00(s1)                  # T0_VALUE near rollover
    li   t0, 0x01                      # prescaler=0, en=1
    sw   t0, 0x04(s1)
    li   t2, 4000
wait_t0_ovf:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_t0_ovf
    addi t2, t2, -1
    bnez t2, wait_t0_ovf
got_t0_ovf:
    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 60
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_TIMER
    li   a2, 61
    call check_eq

    # 5b. Timer 0 Compare IRQ (timer_irqs[1]) with prescaler=1
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    li   t0, 40
    sw   t0, 0x08(s1)                  # T0_CMP = 40
    li   t0, 0x09                      # prescaler=1, en=1
    sw   t0, 0x04(s1)
    li   t2, 4000
wait_t0_cmp:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_t0_cmp
    addi t2, t2, -1
    bnez t2, wait_t0_cmp
got_t0_cmp:
    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 62
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_TIMER
    li   a2, 63
    call check_eq

    # 5c. Timer 1 Overflow IRQ (timer_irqs[2]) with prescaler=1
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    sw   zero, 0x18(s1)                # T1_CMP = 0
    li   t0, 0xFFFFFFE0
    sw   t0, 0x10(s1)                  # T1_VALUE near rollover
    li   t0, 0x09                      # prescaler=1, en=1
    sw   t0, 0x14(s1)
    li   t2, 4000
wait_t1_ovf:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_t1_ovf
    addi t2, t2, -1
    bnez t2, wait_t1_ovf
got_t1_ovf:
    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 64
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_TIMER
    li   a2, 65
    call check_eq

    # 5d. Timer 1 Compare IRQ (timer_irqs[3])
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    li   t0, 40
    sw   t0, 0x18(s1)                  # T1_CMP = 40
    li   t0, 0x01                      # prescaler=0, en=1
    sw   t0, 0x14(s1)
    li   t2, 4000
wait_t1_cmp:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_t1_cmp
    addi t2, t2, -1
    bnez t2, wait_t1_cmp
got_t1_cmp:
    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 66
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_TIMER
    li   a2, 67
    call check_eq

    # =========================================================================
    # 6. Concurrent dual-timer phase (staggered compare IRQs T0=80, T1=400)
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 20
    sw   t1, MB_PROGRESS(t0)

    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    li   t0, 1
    sw   t0, TD_CONCUR(s0)

    li   t0, 400
    sw   t0, 0x18(s1)                  # T1_CMP = 400
    li   t0, 80
    sw   t0, 0x08(s1)                  # T0_CMP = 80
    li   t0, 1
    sw   t0, 0x14(s1)                  # start T1
    sw   t0, 0x04(s1)                  # start T0

    li   t2, 8000
wait_concur:
    lw   t3, TD_MEI_CNT(s0)
    li   t4, 2
    beq  t3, t4, got_concur
    addi t2, t2, -1
    bnez t2, wait_concur
got_concur:
    sw   zero, TD_CONCUR(s0)
    csrci mstatus, MSTATUS_MIE
    li   t0, MIE_MEIE
    csrc mie, t0
    li   t0, PLIC_ENABLE
    sw   zero, 0(t0)

    lw   a0, TD_MEI_CNT(s0)
    li   a1, 2
    li   a2, 68
    call check_eq

    la   a0, msg_timer_done
    call puts

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    lw   s1,  8(sp)
    lw   s2, 12(sp)
    lw   s3, 16(sp)
    addi sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# Trap hook: handles PLIC IRQ_TIMER (source 5)
# -----------------------------------------------------------------------------
timer_hook:
    li   t0, TEST_DATA
    li   t1, MCAUSE_MEI
    beq  a0, t1, hook_timer_mei
    li   a0, TRAP_FATAL
    ret

hook_timer_mei:
    li   t1, PLIC_CLAIM
    lw   t3, 0(t1)                     # claim PLIC source
    sw   t3, TD_LAST_PLIC(t0)
    lw   t2, TD_MEI_CNT(t0)
    addi t2, t2, 1
    sw   t2, TD_MEI_CNT(t0)

    li   t1, IRQ_TIMER
    bne  t3, t1, hook_timer_done

    li   t1, TIMER_BASE
    lw   t4, TD_CONCUR(t0)
    beqz t4, hook_stop_both

    # Concurrent phase: first IRQ stops only T0; second IRQ stops T1
    li   t4, 1
    beq  t2, t4, hook_stop_t0_only
    sw   zero, 0x14(t1)
    sw   zero, 0x18(t1)
    j    hook_timer_done

hook_stop_t0_only:
    sw   zero, 0x04(t1)
    sw   zero, 0x08(t1)
    j    hook_timer_done

hook_stop_both:
    sw   zero, 0x04(t1)                # stop T0
    sw   zero, 0x08(t1)                # clear T0_CMP
    sw   zero, 0x14(t1)                # stop T1
    sw   zero, 0x18(t1)                # clear T1_CMP

hook_timer_done:
    li   t1, PLIC_CLAIM
    sw   t3, 0(t1)                     # complete PLIC source
    li   a0, TRAP_RETURN
    ret

msg_timer_done: .asciz "[TIMER_FW] ALL_TIMER_CHECKS_OK\r\n"
    .align 2

    .include "g6_lib.S"
