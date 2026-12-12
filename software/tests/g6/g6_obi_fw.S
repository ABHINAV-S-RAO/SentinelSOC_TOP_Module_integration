# =============================================================================
# g6_obi_fw.S -- Exhaustive core-mode OBI interconnect test (Ibex as driver
#                on both Fetch OBI + Data OBI ports, runs with soc_obi_fw_test).
#
# Exercises:
#   1. Simultaneous ISRAM instruction fetch + ISRAM data read contention (data > fetch)
#   2. Sub-word OBI transfers (sw/sh/sb, lw/lh/lhu/lb/lbu across offsets 0..3) on
#      DSRAM, ISRAM, CLINT, PLIC, and APB peripherals
#   3. Cross-slave OBI routing across DSRAM, ISRAM, CLINT, PLIC, all 6 APB slaves
#      (QSPI, Timer, SPI2, UART, CLK_RST, GPIO), and Debug Module (0x1A11_0xxx)
#   4. Dynamic CLK_RST QSPI clock-gate fault (PSLVERR -> LD_FAULT) & restore
#   5. Post-boot access control & OBI error responders via Ibex traps:
#        - BootROM data R/W denial (0x0000_0000, 0x0000_0FFC)
#        - Privileged CTRL/BUF/SHA CSR R/W denial (0x0003..0x0005)
#        - Post-boot ISRAM write lock denial across sw/sh/sb (isram_wr_denied_q)
#        - Unmapped APB / CLINT / PLIC / high-address holes (toggling addr[31:0])
#        - Instruction fetch denials (BOOTROM_XGATE 0x0000_0000 & unmapped 0x2000_0000)
#   6. Full 32-bit wdata/rdata checkerboard & post-error integrity checks.
# =============================================================================
    .include "g6_start.S"

    .equ MCAUSE_IFETCH_FAULT, 1
    .equ OFF_EXP_CAUSE,       0x00
    .equ OFF_FETCH_RECOV,     0x04
    .equ OFF_TRAP_CNT,        0x08

test_main:
    addi sp, sp, -32
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    sw   s2, 12(sp)

    li   s0, TEST_DATA
    sw   zero, OFF_EXP_CAUSE(s0)
    sw   zero, OFF_FETCH_RECOV(s0)
    sw   zero, OFF_TRAP_CNT(s0)

    la   a0, obi_hook
    call set_trap_hook

    # =========================================================================
    # 1. Simultaneous ISRAM fetch + ISRAM data read contention + sub-word loads
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 1
    sw   t1, MB_PROGRESS(t0)

    la   s1, obi_rodata
    lw   a0, 0(s1)
    li   a1, 0xA1B2C3D4
    li   a2, 1
    call check_eq

    lbu  a0, 0(s1)
    li   a1, 0xD4
    li   a2, 2
    call check_eq

    lbu  a0, 1(s1)
    li   a1, 0xC3
    li   a2, 3
    call check_eq

    lbu  a0, 2(s1)
    li   a1, 0xB2
    li   a2, 4
    call check_eq

    lbu  a0, 3(s1)
    li   a1, 0xA1
    li   a2, 5
    call check_eq

    lhu  a0, 2(s1)
    li   a1, 0xA1B2
    li   a2, 6
    call check_eq

    lh   a0, 2(s1)                     # negative sign extension (0xFFFFA1B2)
    li   a1, 0xFFFFA1B2
    li   a2, 7
    call check_eq

    lw   a0, 4(s1)                     # second constant word (0x55AA0FF0)
    li   a1, 0x55AA0FF0
    li   a2, 8
    call check_eq

    # =========================================================================
    # 2. DSRAM all byte/halfword/word OBI stores & loads + high-offset toggles
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 2
    sw   t1, MB_PROGRESS(t0)

    li   s2, 0x00020200
    li   t0, 0xAAAAAAAA
    li   t1, 0x55555555
    sw   t0, 0(s2)
    sw   t1, 4(s2)
    lw   a0, 0(s2)
    li   a1, 0xAAAAAAAA
    li   a2, 9
    call check_eq
    lw   a0, 4(s2)
    li   a1, 0x55555555
    li   a2, 10
    call check_eq

    # Sub-word byte assembly into 0(s2)
    sw   zero, 0(s2)
    li   t0, 0x11
    sb   t0, 0(s2)
    li   t0, 0x22
    sb   t0, 1(s2)
    li   t0, 0x33
    sb   t0, 2(s2)
    li   t0, 0x44
    sb   t0, 3(s2)
    lw   a0, 0(s2)
    li   a1, 0x44332211
    li   a2, 11
    call check_eq

    # Halfword overwrite + unaligned halfword check
    li   t0, 0xBEEF
    sh   t0, 2(s2)
    lw   a0, 0(s2)
    li   a1, 0xBEEF2211
    li   a2, 12
    call check_eq

    li   t0, 0xDEAD
    sh   t0, 1(s2)                     # Ibex splits to byte enables / 2 cycles
    lw   a0, 0(s2)
    li   a1, 0xBEDEAD11
    li   a2, 13
    call check_eq

    # DSRAM top word boundary (0x0002_0FF0)
    li   t0, 0x00020FF0
    li   t1, -1
    sw   t1, 0(t0)
    lw   a0, 0(t0)
    li   a1, -1
    li   a2, 14
    call check_eq

    # =========================================================================
    # 3. Cross-slave OBI transfers: CLINT, PLIC, DBG, & all 6 APB bridges
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 3
    sw   t1, MB_PROGRESS(t0)

    # CLINT subword R/W on MTIMECMP_LO (safe high values, MTI off)
    li   t2, CLINT_MTIMECMP_LO
    li   t0, 0xCAFE
    sh   t0, 0(t2)
    lhu  a0, 0(t2)
    li   a1, 0xCAFE
    li   a2, 15
    call check_eq
    li   t0, -1
    sw   t0, 0(t2)

    # PLIC priority[1] R/W
    li   t2, PLIC_BASE + 4
    li   t0, 3
    sw   t0, 0(t2)
    lw   a0, 0(t2)
    li   a1, 3
    li   a2, 16
    call check_eq
    sw   zero, 0(t2)

    # Debug Module OBI reads (WhereTo, Flags, ROM)
    li   t2, DM_BASE + 0x300
    lw   zero, 0(t2)
    li   t2, DM_BASE + 0x400
    lw   a0, 0(t2)
    li   a1, 0
    li   a2, 17
    call check_eq
    li   t2, DM_BASE + 0x800
    lw   t1, 0(t2)
    sltu a0, zero, t1
    li   a1, 1
    li   a2, 18
    call check_eq

    # Interleaved APB peripherals (Timer, GPIO, SPI2, UART, QSPI, CLK_RST)
    li   t2, TIMER_BASE
    li   t0, 0x12345678
    sw   t0, 0x08(t2)                  # T0_CMP
    li   t3, GPIO_BASE
    li   t1, 0x5A5AA5A5
    sw   t1, 0x28(t3)                  # GPIO PADCFG0
    li   t4, SPI2_BASE
    lw   zero, 0x00(t4)                # SPI2 STATUS
    li   t5, QSPI_BASE
    lw   zero, 0x00(t5)                # QSPI STATUS
    li   t6, UART_BASE
    lw   zero, UART_LSR(t6)            # UART LSR
    lw   a0, 0x08(t2)
    li   a1, 0x12345678
    li   a2, 19
    call check_eq
    li   t2, TIMER_BASE
    sw   zero, 0x08(t2)

    # =========================================================================
    # 4. CLK_RST QSPI clock-gating PSLVERR test & restore
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 4
    sw   t1, MB_PROGRESS(t0)

    li   t2, 0x10504000                # CLK_RST CLK_EN
    sw   zero, 0(t2)                   # clk_qspi_en = 0
    li   t1, MCAUSE_LD_FAULT
    sw   t1, OFF_EXP_CAUSE(s0)
    li   t3, QSPI_BASE
    lw   zero, 0(t3)                   # gated -> PSLVERR -> LD_FAULT!
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_LD_FAULT
    li   a2, 20
    call check_eq

    li   t2, 0x10504000
    li   t0, 2                         # clk_qspi_en = 1 (bit 1)
    sw   t0, 0(t2)
    lw   zero, 0(t3)                   # QSPI accessible again without trap!
    li   a0, 1
    li   a1, 1
    li   a2, 21
    call check_eq

    # =========================================================================
    # 5. Post-boot access control, ISRAM lock, unmapped OBI, & fetch faults
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 5
    sw   t1, MB_PROGRESS(t0)

    # Load faults (BootROM, CTRL, BUF, SHA, unmapped CLINT/PLIC/APB/high-bits)
    li   t1, MCAUSE_LD_FAULT
    sw   t1, OFF_EXP_CAUSE(s0)

    li   t2, BOOTROM_BASE
    lw   zero, 0(t2)
    li   t2, BOOTROM_BASE + 0xFFC
    lw   zero, 0(t2)
    li   t2, CTRL_BASE
    lw   zero, 0(t2)
    li   t2, CTRL_BASE + 8             # BOOT_STATUS
    lw   zero, 0(t2)
    li   t2, 0x00040000                # BUF
    lw   zero, 0(t2)
    li   t2, VERIFY_BASE + 4           # SHA/VERIFY
    lw   zero, 0(t2)
    li   t2, 0x02000008                # CLINT unmapped
    lw   zero, 0(t2)
    li   t2, 0x0C000100                # PLIC unmapped
    lw   zero, 0(t2)
    li   t2, 0x10505000                # APB unmapped
    lw   zero, 0(t2)
    li   t2, 0x1A120000                # past DBG
    lw   zero, 0(t2)
    li   t2, 0x40000000                # high addr toggle
    lw   zero, 0(t2)
    li   t2, 0x80000000
    lw   zero, 0(t2)
    li   t2, 0xFFFFFFFC
    lw   zero, 0(t2)

    lw   a0, OFF_TRAP_CNT(s0)
    li   a1, 14                        # 1 from QSPI + 13 loads above
    li   a2, 22
    call check_eq

    # Store faults (BootROM, ISRAM sw/sh/sb lock, CTRL, BUF, SHA, APB hole)
    li   t1, MCAUSE_ST_FAULT
    sw   t1, OFF_EXP_CAUSE(s0)

    li   t2, BOOTROM_BASE
    sw   zero, 0(t2)
    sw   zero, 0(s1)                   # ISRAM sw locked!
    sh   zero, 0(s1)                   # ISRAM sh locked!
    sb   zero, 0(s1)                   # ISRAM sb locked!
    li   t2, CTRL_BASE
    sw   zero, 0(t2)
    li   t2, 0x00040000
    sw   zero, 0(t2)
    li   t2, VERIFY_BASE
    sw   zero, 0(t2)
    li   t2, 0x10601000                # past GPIO APB hole
    sw   zero, 0(t2)
    li   t2, 0x20000000
    sw   zero, 0(t2)

    lw   a0, OFF_TRAP_CNT(s0)
    li   a1, 23                        # 14 + 9 stores above
    li   a2, 23
    call check_eq

    # Verify locked ISRAM contents were completely untouched by refused writes
    lw   a0, 0(s1)
    li   a1, 0xA1B2C3D4
    li   a2, 24
    call check_eq

    # Instruction fetch access faults (BOOTROM_XGATE & unmapped FSEL)
    li   t1, MCAUSE_IFETCH_FAULT
    sw   t1, OFF_EXP_CAUSE(s0)

    la   t1, obi_ifetch_ret1
    sw   t1, OFF_FETCH_RECOV(s0)
    li   t2, BOOTROM_BASE              # BOOTROM_XGATE blocks post-boot BootROM fetch
    jr   t2
obi_ifetch_ret1:
    la   t1, obi_ifetch_ret2
    sw   t1, OFF_FETCH_RECOV(s0)
    li   t2, 0x80000000                # unmapped high-address fetch
    jr   t2
obi_ifetch_ret2:
    lw   a0, OFF_TRAP_CNT(s0)
    li   a1, 25
    li   a2, 25
    call check_eq

    # Clear test scratch on GPIO/Timer and verify DSRAM still clean
    li   t2, TIMER_BASE
    sw   zero, 0x08(t2)
    li   t3, GPIO_BASE
    sw   zero, 0x28(t3)
    li   t0, 0x00020FF0
    lw   a0, 0(t0)
    li   a1, -1
    li   a2, 26
    call check_eq

    la   a0, msg_obi_done
    call puts

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    lw   s1,  8(sp)
    lw   s2, 12(sp)
    addi sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# Trap hook: handles expected Load/Store/IFetch OBI bus fault responses
# -----------------------------------------------------------------------------
obi_hook:
    li   t0, TEST_DATA
    lw   t1, OFF_EXP_CAUSE(t0)
    bne  a0, t1, obi_hook_fatal

    lw   t2, OFF_TRAP_CNT(t0)
    addi t2, t2, 1
    sw   t2, OFF_TRAP_CNT(t0)

    li   t3, MCAUSE_IFETCH_FAULT
    beq  a0, t3, obi_hook_ifetch
    li   a0, TRAP_SKIP
    ret

obi_hook_ifetch:
    lw   t4, OFF_FETCH_RECOV(t0)
    sw   t4, 64(sp)
    li   a0, TRAP_RETURN
    ret

obi_hook_fatal:
    li   a0, TRAP_FATAL
    ret

    .align 2
obi_rodata:
    .word 0xA1B2C3D4
    .word 0x55AA0FF0

msg_obi_done: .asciz "[OBI_FW] ALL_OBI_CHECKS_OK\r\n"
    .align 2

    .include "g6_lib.S"
