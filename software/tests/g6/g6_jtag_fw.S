# =============================================================================
# g6_jtag_fw.S -- Concurrent JTAG VIP + Ibex core verification firmware
#                 (Checklist 6.4 / 6.16, runs with soc_jtag_fw_test).
#
# Runs real Ibex firmware concurrently with JtagEnv VIP sequences (+JTAG_TCK):
#   1. Exercises Debug Module OBI memory-mapped interface from Ibex:
#      - Verifies DM_DATA0 (0x1A11_0380) & DM_DATA1 (0x1A11_0384) remain
#        reset-gated (0) while dmactive=0 even under OBI writes
#      - Reads DM_WHERETO (0x1A11_0300), DM_FLAGS0 (0x1A11_0400), and
#        Debug ROM base (0x1A11_0800 != 0)
#   2. Initializes DSRAM canary words and starts APB Timer 0 as active workload
#   3. Signals soc_jtag_fw_test (MB_PROGRESS = 10) to run JTAG VIP sequences:
#      TRST_n reset, IDCODE, BYPASS toggles, BYPASS random vectors,
#      DTMCS read + dmireset + dmihardreset, and safe DMI NOP scan
#   4. Polls UART RX for completion token 0xA5 from TB (vif_fw.uart_send)
#   5. Verifies JTAG resets/traffic never corrupted DSRAM, Timer 0 progression,
#      or DM OBI accesses.
# =============================================================================
    .include "g6_start.S"

    .equ DM_WHERETO,  DM_BASE + 0x300
    .equ DM_DATA0,    DM_BASE + 0x380
    .equ DM_DATA1,    DM_BASE + 0x384
    .equ DM_FLAGS0,   DM_BASE + 0x400
    .equ DM_ROM0,     DM_BASE + 0x800

    .equ TD_CANARY0,  0x00
    .equ TD_CANARY1,  0x04
    .equ TD_T0_SNAP,  0x08

test_main:
    addi sp, sp, -32
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    sw   s2, 12(sp)
    sw   s3, 16(sp)

    li   s0, TEST_DATA

    # Flush any stale byte from UART RX FIFO before handshaking
    li   t0, UART_BASE
flush_rx:
    lw   t1, UART_LSR(t0)
    andi t1, t1, 1
    beqz t1, flush_rx_done
    lw   zero, 0(t0)
    j    flush_rx
flush_rx_done:

    # =========================================================================
    # 1. Debug Module OBI access checks from Ibex (reset-gated DATA0/1, ROM)
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 1
    sw   t1, MB_PROGRESS(t0)

    li   s1, DM_DATA0
    li   s2, DM_DATA1

    # Write toggle patterns to DM_DATA0/DM_DATA1; held at 0 while dmactive=0
    li   t2, 0xAAAAAAAA
    li   t3, 0x55555555
    sw   t2, 0(s1)
    sw   t3, 0(s2)
    lw   a0, 0(s1)
    li   a1, 0
    li   a2, 1
    call check_eq
    lw   a0, 0(s2)
    li   a1, 0
    li   a2, 2
    call check_eq

    li   t2, 0x55555555
    li   t3, 0xAAAAAAAA
    sw   t2, 0(s1)
    sw   t3, 0(s2)
    lw   a0, 0(s1)
    li   a1, 0
    li   a2, 3
    call check_eq
    lw   a0, 0(s2)
    li   a1, 0
    li   a2, 4
    call check_eq

    # Exercise dm_mem WhereTo, Flags, and Debug ROM OBI read paths
    li   t0, DM_WHERETO
    lw   zero, 0(t0)
    li   t0, DM_FLAGS0
    lw   a0, 0(t0)
    li   a1, 0
    li   a2, 5
    call check_eq

    li   t0, DM_ROM0
    lw   t1, 0(t0)
    sltu a0, zero, t1                  # Debug ROM word0 != 0
    li   a1, 1
    li   a2, 6
    call check_eq

    # =========================================================================
    # 2. Seed DSRAM canary + start Timer 0, then trigger JTAG VIP (progress=10)
    # =========================================================================
    li   t2, 0x13579BDF
    li   t3, 0x2468ACE0
    sw   t2, TD_CANARY0(s0)
    sw   t3, TD_CANARY1(s0)

    li   s3, TIMER_BASE
    sw   zero, 0x08(s3)                # T0_CMP = 0 (resets T0_VALUE)
    li   t0, 1
    sw   t0, 0x04(s3)                  # T0_CTRL = 1 (running during JTAG test)
    lw   t1, 0x00(s3)
    sw   t1, TD_T0_SNAP(s0)

    # Signal UVM testbench to launch JtagEnv sequences
    li   t0, MB_BASE
    li   t1, 10
    sw   t1, MB_PROGRESS(t0)

    # =========================================================================
    # 3. Poll UART RX for completion token 0xA5 from soc_jtag_fw_test
    # =========================================================================
    li   t0, UART_BASE
    li   t2, 200000
    li   t3, 0xFF
wait_uart_rx:
    lw   t1, UART_LSR(t0)
    andi t1, t1, 1
    bnez t1, got_uart_rx
    addi t2, t2, -1
    bnez t2, wait_uart_rx
    j    uart_rx_check
got_uart_rx:
    lw   t3, 0(t0)
    andi t3, t3, 0xFF
uart_rx_check:
    add  a0, t3, zero
    li   a1, 0xA5
    li   a2, 7
    call check_eq

    # =========================================================================
    # 4. Post-JTAG integrity checks: DSRAM canaries, Timer 0, DM ROM intact
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 20
    sw   t1, MB_PROGRESS(t0)

    sw   zero, 0x04(s3)                # stop Timer 0
    lw   t1, 0x00(s3)                  # T0_VALUE after JTAG VIP
    lw   t2, TD_T0_SNAP(s0)
    sltu a0, t2, t1                    # timer continued advancing cleanly
    li   a1, 1
    li   a2, 8
    call check_eq

    lw   a0, TD_CANARY0(s0)
    li   a1, 0x13579BDF
    li   a2, 9
    call check_eq

    lw   a0, TD_CANARY1(s0)
    li   a1, 0x2468ACE0
    li   a2, 10
    call check_eq

    # Re-verify DM OBI remains responsive after JTAG TRST_n and dmihardreset
    li   t2, 0xA55AA55A
    li   t3, 0x5AA55AA5
    sw   t2, 0(s1)
    sw   t3, 0(s2)
    lw   a0, 0(s1)
    li   a1, 0
    li   a2, 11
    call check_eq
    li   t0, DM_ROM0
    lw   t1, 0(t0)
    sltu a0, zero, t1
    li   a1, 1
    li   a2, 12
    call check_eq

    la   a0, msg_jtag_done
    call puts

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    lw   s1,  8(sp)
    lw   s2, 12(sp)
    lw   s3, 16(sp)
    addi sp, sp, 32
    ret

msg_jtag_done: .asciz "[JTAG_FW] CONCURRENT_JTAG_OK\r\n"
    .align 2

    .include "g6_lib.S"
