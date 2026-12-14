# =============================================================================
# g6_gpio_fw.S -- Exhaustive core-mode APB GPIO + PLIC verification firmware
#                 (runs with soc_gpio_fw_test + active GpioEnv pin driver).
#
# Covers:
#   1. Reset values across all GPIO registers (+0x00..+0x34)
#   2. Full 32-bit bit-toggle patterns + read-only / unimplemented (+0x38..+0x70)
#      + PADDR[11:7] alias (+0xF80)
#   3. Core output drive (PADOUT / PADOUTSET / PADOUTCLR / PADDIR) checked on
#      physical pins by GpioMonitor
#   4. External GpioDriver input drive checked by core via PADIN
#   5. Mixed bidirectional split (half core outputs, half external inputs)
#   6. GPIOEN per-nibble (4-pin group) input clock-gating hold/release behavior
#   7. All 32-pin interrupts across FALL(00), RISE(01), BOTH(10), NONE(11),
#      INTEN masking, clear-on-read INTSTATUS, and PLIC source 4 (IRQ_GPIO)
# =============================================================================
    .include "g6_start.S"

    .equ GP_PADDIR,     0x00
    .equ GP_GPIOEN,     0x04
    .equ GP_PADIN,      0x08
    .equ GP_PADOUT,     0x0C
    .equ GP_PADOUTSET,  0x10
    .equ GP_PADOUTCLR,  0x14
    .equ GP_INTEN,      0x18
    .equ GP_INTTYPE0,   0x1C
    .equ GP_INTTYPE1,   0x20
    .equ GP_INTSTATUS,  0x24
    .equ GP_PADCFG0,    0x28
    .equ GP_PADCFG1,    0x2C
    .equ GP_PADCFG2,    0x30
    .equ GP_PADCFG3,    0x34

    .equ TD_IRQ_CNT,    0x00
    .equ TD_LAST_PLIC,  0x04
    .equ TD_LAST_ISTA,  0x08

test_main:
    addi sp, sp, -32
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    sw   s2, 12(sp)
    sw   s3, 16(sp)
    sw   s4, 20(sp)

    li   s0, TEST_DATA
    li   s1, GPIO_BASE
    sw   zero, TD_IRQ_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    sw   zero, TD_LAST_ISTA(s0)

    # Flush any stale UART RX byte
    li   t0, UART_BASE
gp_flush_rx:
    lw   t1, UART_LSR(t0)
    andi t1, t1, 1
    beqz t1, gp_flush_done
    lw   zero, 0(t0)
    j    gp_flush_rx
gp_flush_done:

    la   a0, gpio_hook
    call set_trap_hook

    # =========================================================================
    # 1. Reset values of registers (+0x00..+0x34)
    # =========================================================================
    li   s2, 0
    li   s3, 0x38
    li   s4, 1                         # check id
gp_rst_loop:
    add  t0, s1, s2
    lw   a0, 0(t0)
    li   a1, 0
    mv   a2, s4
    call check_eq
    addi s2, s2, 4
    addi s4, s4, 1
    blt  s2, s3, gp_rst_loop

    # =========================================================================
    # 2. RW register bit-toggles, RO-0 SET/CLR, upper bank, unmapped +0x70
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 2
    sw   t1, MB_PROGRESS(t0)

    li   s2, 0xAAAAAAAA
    li   s3, 0x55555555

    # Test PADDIR, GPIOEN, PADOUT, INTEN, INTTYPE0, INTTYPE1, PADCFG0..3
    sw   s2, GP_PADCFG0(s1)
    sw   s3, GP_PADCFG1(s1)
    sw   s2, GP_PADCFG2(s1)
    sw   s3, GP_PADCFG3(s1)
    lw   a0, GP_PADCFG0(s1)
    mv   a1, s2
    li   a2, 20
    call check_eq
    lw   a0, GP_PADCFG1(s1)
    mv   a1, s3
    li   a2, 21
    call check_eq
    lw   a0, GP_PADCFG2(s1)
    mv   a1, s2
    li   a2, 22
    call check_eq
    lw   a0, GP_PADCFG3(s1)
    mv   a1, s3
    li   a2, 23
    call check_eq

    li   t2, -1
    sw   t2, GP_PADCFG0(s1)
    sw   t2, GP_PADCFG1(s1)
    sw   t2, GP_PADCFG2(s1)
    sw   t2, GP_PADCFG3(s1)
    lw   a0, GP_PADCFG0(s1)
    li   a1, -1
    li   a2, 24
    call check_eq
    lw   a0, GP_PADCFG3(s1)
    li   a1, -1
    li   a2, 25
    call check_eq
    sw   zero, GP_PADCFG0(s1)
    sw   zero, GP_PADCFG1(s1)
    sw   zero, GP_PADCFG2(s1)
    sw   zero, GP_PADCFG3(s1)

    sw   s2, GP_INTTYPE0(s1)
    sw   s3, GP_INTTYPE1(s1)
    lw   a0, GP_INTTYPE0(s1)
    mv   a1, s2
    li   a2, 26
    call check_eq
    lw   a0, GP_INTTYPE1(s1)
    mv   a1, s3
    li   a2, 27
    call check_eq
    sw   zero, GP_INTTYPE0(s1)
    sw   zero, GP_INTTYPE1(s1)

    # PADOUTSET / PADOUTCLR read back 0
    sw   s2, GP_PADOUTSET(s1)
    lw   a0, GP_PADOUTSET(s1)
    li   a1, 0
    li   a2, 28
    call check_eq
    sw   s2, GP_PADOUTCLR(s1)
    lw   a0, GP_PADOUTCLR(s1)
    li   a1, 0
    li   a2, 29
    call check_eq

    # Upper 32..63 bank (+0x38..+0x6C): writes ignored, reads 0
    li   s2, 0x38
    li   s3, 0x70
    li   s4, 30
gp_upper_loop:
    add  t0, s1, s2
    li   t1, -1
    sw   t1, 0(t0)
    lw   a0, 0(t0)
    li   a1, 0
    mv   a2, s4
    call check_eq
    addi s2, s2, 4
    addi s4, s4, 1
    blt  s2, s3, gp_upper_loop

    # Unimplemented offset +0x70 (hits default: PRDATA = 0) & PADDR[11:7] alias +0xF80
    li   t0, -1
    sw   t0, 0x70(s1)
    lw   a0, 0x70(s1)
    li   a1, 0
    li   a2, 45
    call check_eq

    li   t0, GPIO_BASE + 0xF80         # alias for PADDIR
    li   s2, 0xA5A55A5A
    sw   s2, 0(t0)
    lw   a0, GP_PADDIR(s1)
    mv   a1, s2
    li   a2, 46
    call check_eq
    sw   zero, GP_PADDIR(s1)
    sw   zero, GP_PADOUT(s1)

    # =========================================================================
    # 3. Core Output -> Physical Pins (verified by GpioMonitor in soc_gpio_fw_test)
    # =========================================================================
    li   t0, -1
    sw   t0, GP_GPIOEN(s1)
    sw   t0, GP_PADDIR(s1)

    li   s2, 0xAAAAAAAA
    sw   s2, GP_PADOUT(s1)
    li   a0, 10
    call sync_tb

    li   s2, 0x55555555
    sw   s2, GP_PADOUT(s1)
    li   a0, 11
    call sync_tb

    li   s2, -1
    sw   s2, GP_PADOUT(s1)
    li   a0, 12
    call sync_tb

    li   t0, 0x0F0F0F0F
    sw   t0, GP_PADOUTCLR(s1)          # -> 0xF0F0F0F0
    li   t0, 0x00000F0F
    sw   t0, GP_PADOUTSET(s1)          # -> 0xF0F0FFFF
    lw   a0, GP_PADOUT(s1)
    li   a1, 0xF0F0FFFF
    li   a2, 50
    call check_eq
    li   a0, 13
    call sync_tb

    sw   zero, GP_PADDIR(s1)           # release outputs (pulldown -> 0)
    sw   zero, GP_PADOUT(s1)
    li   a0, 14
    call sync_tb

    # =========================================================================
    # 4. External GpioDriver Inputs -> Core PADIN
    # =========================================================================
    li   a0, 20
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, 0xAAAAAAAA
    li   a2, 51
    call check_eq

    li   a0, 21
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, 0x55555555
    li   a2, 52
    call check_eq

    li   a0, 22
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, -1
    li   a2, 53
    call check_eq

    li   a0, 23
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, 0x12345678
    li   a2, 54
    call check_eq

    li   a0, 24
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, 0x87654321
    li   a2, 55
    call check_eq

    li   a0, 25
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, 0
    li   a2, 56
    call check_eq

    # =========================================================================
    # 5. Mixed Bidirectional Split (core + external VIP driving simultaneously)
    # =========================================================================
    li   t0, 0xFFFF0000
    sw   t0, GP_PADDIR(s1)
    li   t0, 0xA55A0000
    sw   t0, GP_PADOUT(s1)
    li   a0, 30
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, 0xA55A5AA5
    li   a2, 57
    call check_eq

    # Release core outputs before VIP switches sides (zero pad contention)
    sw   zero, GP_PADDIR(s1)
    li   a0, 31
    call sync_tb
    li   t0, 0x0000FFFF
    sw   t0, GP_PADDIR(s1)
    li   t0, 0x00003CC3
    sw   t0, GP_PADOUT(s1)
    li   a0, 32
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, 0xC33C3CC3
    li   a2, 58
    call check_eq

    sw   zero, GP_PADDIR(s1)
    sw   zero, GP_PADOUT(s1)
    li   a0, 33
    call sync_tb

    # =========================================================================
    # 6. GPIOEN per-nibble (4-pin group) input clock gating
    # =========================================================================
    li   t0, -1
    sw   t0, GP_GPIOEN(s1)
    li   a0, 40                        # TB drives 0xFFFFFFFF
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, -1
    li   a2, 59
    call check_eq

    li   t0, 0x0F0FF0F0                # alternate nibbles clock-gated off
    sw   t0, GP_GPIOEN(s1)
    li   a0, 41                        # TB flips all pins -> 0x00000000
    call sync_tb
    lw   a0, GP_PADIN(s1)
    li   a1, 0xF0F00F0F                # gated nibbles hold 1, enabled read 0
    li   a2, 60
    call check_eq

    li   t0, -1
    sw   t0, GP_GPIOEN(s1)
    li   t1, 16
gp_en_settle:
    addi t1, t1, -1
    bnez t1, gp_en_settle
    lw   a0, GP_PADIN(s1)
    li   a1, 0
    li   a2, 61
    call check_eq

    # =========================================================================
    # 7. All-32-pin Interrupts x All 4 Edge Types via PLIC IRQ_GPIO (source 4)
    # =========================================================================
    li   t0, PLIC_BASE + (IRQ_GPIO * 4)
    li   t1, 1
    sw   t1, 0(t0)
    li   t0, PLIC_THRESH
    sw   zero, 0(t0)
    li   t0, PLIC_ENABLE
    li   t1, (1 << IRQ_GPIO)
    sw   t1, 0(t0)
    li   t0, MIE_MEIE
    csrs mie, t0
    csrsi mstatus, MSTATUS_MIE

    # 7a. FALL (00): rise must NOT fire; fall MUST fire INTSTATUS=0xFFFFFFFF
    sw   zero, GP_INTEN(s1)
    sw   zero, GP_INTTYPE0(s1)
    sw   zero, GP_INTTYPE1(s1)
    lw   zero, GP_INTSTATUS(s1)
    li   a0, 50                        # TB ensures pins = 0
    call sync_tb

    sw   zero, TD_IRQ_CNT(s0)
    sw   zero, TD_LAST_ISTA(s0)
    li   t0, -1
    sw   t0, GP_INTEN(s1)
    li   a0, 51                        # TB drives 0 -> 0xFFFFFFFF (no fall IRQ)
    call sync_tb
    lw   a0, TD_IRQ_CNT(s0)
    li   a1, 0
    li   a2, 62
    call check_eq

    sw   zero, TD_IRQ_CNT(s0)
    sw   zero, TD_LAST_ISTA(s0)
    li   a0, 52                        # TB drives 0xFFFFFFFF -> 0 (fall IRQ!)
    call sync_tb
    lw   a0, TD_IRQ_CNT(s0)
    li   a1, 1
    li   a2, 63
    call check_eq
    lw   a0, TD_LAST_ISTA(s0)
    li   a1, -1
    li   a2, 64
    call check_eq
    lw   a0, GP_INTSTATUS(s1)          # clear-on-read -> 0
    li   a1, 0
    li   a2, 65
    call check_eq

    # 7b. RISE (01): fall must NOT fire; rise MUST fire INTSTATUS=0xFFFFFFFF
    sw   zero, GP_INTEN(s1)
    li   t0, 0x55555555
    sw   t0, GP_INTTYPE0(s1)
    sw   t0, GP_INTTYPE1(s1)
    lw   zero, GP_INTSTATUS(s1)
    li   a0, 53                        # TB drives 0xFFFFFFFF cleanly while INTEN=0
    call sync_tb

    sw   zero, TD_IRQ_CNT(s0)
    sw   zero, TD_LAST_ISTA(s0)
    li   t0, -1
    sw   t0, GP_INTEN(s1)
    li   a0, 54                        # TB drives 0xFFFFFFFF -> 0 (no rise IRQ)
    call sync_tb
    lw   a0, TD_IRQ_CNT(s0)
    li   a1, 0
    li   a2, 66
    call check_eq

    sw   zero, TD_IRQ_CNT(s0)
    sw   zero, TD_LAST_ISTA(s0)
    li   a0, 55                        # TB drives 0 -> 0xFFFFFFFF (rise IRQ!)
    call sync_tb
    lw   a0, TD_IRQ_CNT(s0)
    li   a1, 1
    li   a2, 67
    call check_eq
    lw   a0, TD_LAST_ISTA(s0)
    li   a1, -1
    li   a2, 68
    call check_eq

    # 7c. BOTH (10): fires on BOTH 1->0 and 0->1
    sw   zero, GP_INTEN(s1)
    li   t0, 0xAAAAAAAA
    sw   t0, GP_INTTYPE0(s1)
    sw   t0, GP_INTTYPE1(s1)
    lw   zero, GP_INTSTATUS(s1)
    sw   zero, TD_IRQ_CNT(s0)
    li   t0, -1
    sw   t0, GP_INTEN(s1)

    li   a0, 56                        # TB drives 0xFFFFFFFF -> 0 (IRQ #1)
    call sync_tb
    lw   a0, TD_LAST_ISTA(s0)
    li   a1, -1
    li   a2, 69
    call check_eq

    li   a0, 57                        # TB drives 0 -> 0xFFFFFFFF (IRQ #2)
    call sync_tb
    lw   a0, TD_IRQ_CNT(s0)
    li   a1, 2
    li   a2, 70
    call check_eq
    lw   a0, TD_LAST_ISTA(s0)
    li   a1, -1
    li   a2, 71
    call check_eq

    # 7d. NONE (11) + INTEN mask: no IRQ on edges
    sw   zero, GP_INTEN(s1)
    li   t0, -1
    sw   t0, GP_INTTYPE0(s1)
    sw   t0, GP_INTTYPE1(s1)
    lw   zero, GP_INTSTATUS(s1)
    sw   zero, TD_IRQ_CNT(s0)
    li   t0, 0xA5A55A5A
    sw   t0, GP_INTEN(s1)
    li   a0, 58                        # TB toggles and releases
    call sync_tb
    lw   a0, TD_IRQ_CNT(s0)
    li   a1, 0
    li   a2, 72
    call check_eq

    # Teardown interrupts
    csrci mstatus, MSTATUS_MIE
    li   t0, MIE_MEIE
    csrc mie, t0
    li   t0, PLIC_ENABLE
    sw   zero, 0(t0)
    sw   zero, GP_INTEN(s1)
    sw   zero, GP_GPIOEN(s1)

    la   a0, msg_gpio_done
    call puts

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    lw   s1,  8(sp)
    lw   s2, 12(sp)
    lw   s3, 16(sp)
    lw   s4, 20(sp)
    addi sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# sync_tb: write a0 -> MB_PROGRESS and wait for matching UART RX byte (a0)
#          from soc_gpio_fw_test. Clobbers t0-t2, a0-a2.
# -----------------------------------------------------------------------------
sync_tb:
    li   t0, MB_BASE
    sw   a0, MB_PROGRESS(t0)
    mv   t2, a0
    li   t0, UART_BASE
    li   a2, 200000
sync_poll:
    lw   t1, UART_LSR(t0)
    andi t1, t1, 1
    bnez t1, sync_got
    addi a2, a2, -1
    bnez a2, sync_poll
    ret
sync_got:
    lw   t1, 0(t0)
    andi t1, t1, 0xFF
    bne  t1, t2, sync_poll
    ret

# -----------------------------------------------------------------------------
# Trap hook: handles PLIC IRQ_GPIO (source 4)
# -----------------------------------------------------------------------------
gpio_hook:
    li   t0, TEST_DATA
    li   t1, MCAUSE_MEI
    beq  a0, t1, hook_gpio_mei
    li   a0, TRAP_FATAL
    ret

hook_gpio_mei:
    li   t1, PLIC_CLAIM
    lw   t3, 0(t1)
    sw   t3, TD_LAST_PLIC(t0)
    li   t2, IRQ_GPIO
    bne  t3, t2, hook_gpio_done
    li   t1, GPIO_BASE
    lw   t2, GP_INTSTATUS(t1)          # clear-on-read in apb_gpio
    sw   t2, TD_LAST_ISTA(t0)
    lw   t2, TD_IRQ_CNT(t0)
    addi t2, t2, 1
    sw   t2, TD_IRQ_CNT(t0)

hook_gpio_done:
    li   t1, PLIC_CLAIM
    sw   t3, 0(t1)
    li   a0, TRAP_RETURN
    ret

msg_gpio_done: .asciz "[GPIO_FW] ALL_GPIO_CHECKS_OK\r\n"
    .align 2

    .include "g6_lib.S"
