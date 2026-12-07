# =============================================================================
# g6_periph_baremetal.S -- Exhaustive bare-metal peripheral & interrupt suite
#                          (Checklist 6.12, core mode with soc_periph_fw_test).
#
# Exercises every SoC peripheral & interrupt source from real Ibex firmware:
#   1. CLINT: MTIME monotonic tick, MSIP software IRQ, MTIMECMP timer IRQ
#   2. APB Timer 0 & 1: normal count, prescaler mode, compare auto-reset,
#      overflow rollover from 0xFFFFFFFF, PLIC source 5 (IRQ_TIMER)
#   3. UART: polled TX, DLAB/DLL/DLM RW+restore, FCR FIFO clear, pin-driven
#      RX polling (0xA5, 0x5A, 0x3C), TX-empty IRQ via PLIC source 1 (IRQ_UART)
#   4. QSPI flash ctrl: JEDEC RDID (0x9F -> 0xEF401600) + flash READ (0x03)
#   5. SPI2 master: CLKDIV, SPILEN, SPICMD, TXFIFO drain (checked on pins),
#      TX-threshold IRQ via PLIC source 2 (IRQ_SPI2)
#   6. GPIO (32 pads): PADDIR/GPIOEN/PADOUT/PADOUTSET/PADOUTCLR/PADIN,
#      pin-driven input read, rising/falling edge IRQs via PLIC source 4
#
# Handshake with soc_periph_fw_test::stimulus() via MB_PROGRESS:
#   10 -> TB sends 3 UART RX bytes (0xA5, 0x5A, 0x3C)
#   20 -> TB drives GPIO[3:0] = 4'h6 (input check)
#   21 -> TB toggles GPIO[1:0] to 2'b01 (pin0 rise + pin1 fall IRQ)
#   22 -> TB releases GPIO pins
#
# Run: cd verif/vip_verif && make test T=soc_periph_fw_test CORE=1
# =============================================================================
    .include "g6_start.S"

    .equ TD_MSI_CNT,    0x00
    .equ TD_MTI_CNT,    0x04
    .equ TD_LAST_PLIC,  0x08
    .equ TD_MEI_CNT,    0x0C
    .equ TD_UART_IIR,   0x10
    .equ TD_GPIO_ISTA,  0x14

test_main:
    addi sp, sp, -32
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    sw   s2, 12(sp)
    sw   s3, 16(sp)

    # Clear TEST_DATA scratch flags
    li   s0, TEST_DATA
    sw   zero, TD_MSI_CNT(s0)
    sw   zero, TD_MTI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_UART_IIR(s0)
    sw   zero, TD_GPIO_ISTA(s0)

    la   a0, periph_hook
    call set_trap_hook

    # =========================================================================
    # 1. CLINT: MTIME monotonic tick, MSIP IRQ, MTIMECMP IRQ
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 1
    sw   t1, MB_PROGRESS(t0)

    li   s1, CLINT_MTIME_LO
    lw   t2, 0(s1)
    li   t3, 40
clint_delay:
    addi t3, t3, -1
    bnez t3, clint_delay
    lw   t4, 0(s1)
    sltu a0, t2, t4                    # t4 > t2
    li   a1, 1
    li   a2, 1
    call check_eq

    # CLINT software interrupt (msip)
    li   t0, MIE_MSIE
    csrs mie, t0
    csrsi mstatus, MSTATUS_MIE
    li   t0, CLINT_MSIP
    li   t1, 1
    sw   t1, 0(t0)
    li   t2, 2000
wait_msi:
    lw   t3, TD_MSI_CNT(s0)
    bnez t3, got_msi
    addi t2, t2, -1
    bnez t2, wait_msi
got_msi:
    csrci mstatus, MSTATUS_MIE
    li   t0, MIE_MSIE
    csrc mie, t0
    lw   a0, TD_MSI_CNT(s0)
    li   a1, 1
    li   a2, 2
    call check_eq

    # CLINT timer interrupt (mtimecmp = mtime + 40)
    li   s1, CLINT_MTIME_LO
    lw   t2, 0(s1)
    addi t2, t2, 40
    li   t0, CLINT_MTIMECMP_HI
    sw   zero, 0(t0)
    li   t0, CLINT_MTIMECMP_LO
    sw   t2, 0(t0)
    li   t0, MIE_MTIE
    csrs mie, t0
    csrsi mstatus, MSTATUS_MIE
    li   t2, 4000
wait_mti:
    lw   t3, TD_MTI_CNT(s0)
    bnez t3, got_mti
    addi t2, t2, -1
    bnez t2, wait_mti
got_mti:
    csrci mstatus, MSTATUS_MIE
    li   t0, MIE_MTIE
    csrc mie, t0
    lw   a0, TD_MTI_CNT(s0)
    li   a1, 1
    li   a2, 3
    call check_eq

    # =========================================================================
    # 2. APB Timer 0 & 1 + PLIC source 5 (IRQ_TIMER)
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 2
    sw   t1, MB_PROGRESS(t0)

    li   s1, TIMER_BASE
    # Timer 0 free-running count (prescaler=0, enable=1)
    sw   zero, 0x08(s1)                # T0_CMP = 0 (also clears VALUE)
    li   t0, 1
    sw   t0, 0x04(s1)                  # T0_CTRL = enable
    li   t2, 30
t0_cnt_wait:
    addi t2, t2, -1
    bnez t2, t0_cnt_wait
    lw   t3, 0x00(s1)                  # T0_VALUE
    sw   zero, 0x04(s1)                # stop T0
    sltu a0, zero, t3                  # must have incremented (> 0)
    li   a1, 1
    li   a2, 4
    call check_eq

    # Timer 0 prescaler=3 (CTRL = (3<<3)|1 = 0x19)
    sw   zero, 0x00(s1)
    li   t0, 0x19
    sw   t0, 0x04(s1)
    li   t2, 40
t0_pre_wait:
    addi t2, t2, -1
    bnez t2, t0_pre_wait
    lw   t3, 0x00(s1)
    sw   zero, 0x04(s1)
    sltu a0, zero, t3
    li   a1, 1
    li   a2, 5
    call check_eq

    # Enable PLIC source 5 (IRQ_TIMER)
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

    # Timer 0 Compare Match IRQ
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    li   t0, 50
    sw   t0, 0x08(s1)                  # T0_CMP = 50
    li   t0, 1
    sw   t0, 0x04(s1)                  # T0_CTRL = 1
    li   t2, 4000
wait_t0_irq:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_t0_irq
    addi t2, t2, -1
    bnez t2, wait_t0_irq
got_t0_irq:
    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 6
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_TIMER
    li   a2, 7
    call check_eq

    # Timer 1 Overflow IRQ (VALUE = 0xFFFFFFE0, CMP = 0, CTRL = 1)
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    sw   zero, 0x18(s1)                # T1_CMP = 0
    li   t0, 0xFFFFFFE0
    sw   t0, 0x10(s1)                  # T1_VALUE
    li   t0, 1
    sw   t0, 0x14(s1)                  # T1_CTRL = 1
    li   t2, 4000
wait_t1_irq:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_t1_irq
    addi t2, t2, -1
    bnez t2, wait_t1_irq
got_t1_irq:
    csrci mstatus, MSTATUS_MIE
    li   t0, MIE_MEIE
    csrc mie, t0
    li   t0, PLIC_ENABLE
    sw   zero, 0(t0)
    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 8
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_TIMER
    li   a2, 9
    call check_eq

    # =========================================================================
    # 3. UART: TX banner, DLAB RW+restore, FCR, pin-driven RX, PLIC IRQ_UART
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 3
    sw   t1, MB_PROGRESS(t0)

    li   s1, UART_BASE
    # Wait TX completely empty (LSR[6] TEMT) before touching DLAB
uart_wait_idle_1:
    lw   t0, UART_LSR(s1)
    andi t0, t0, 0x40
    beqz t0, uart_wait_idle_1

    # Brief DLAB=1 divisor RW check, then restore DLL=15, DLM=0, LCR=0x03
    li   t0, 0x83
    sw   t0, 0x0C(s1)                  # LCR DLAB=1
    li   t0, 0x5A
    sw   t0, 0x00(s1)                  # DLL
    li   t0, 0xA5
    sw   t0, 0x04(s1)                  # DLM
    lw   a0, 0x00(s1)
    li   a1, 0x5A
    li   a2, 10
    call check_eq
    lw   a0, 0x04(s1)
    li   a1, 0xA5
    li   a2, 11
    call check_eq
    li   t0, 15                        # Restore BootROM divisor (15)
    sw   t0, 0x00(s1)
    sw   zero, 0x04(s1)
    li   t0, 0x03
    sw   t0, 0x0C(s1)                  # DLAB=0, 8N1
    li   t0, 0x06                      # FCR: clear RX+TX FIFOs
    sw   t0, 0x08(s1)

    la   a0, msg_uart_tx
    call puts
uart_wait_idle_2:
    lw   t0, UART_LSR(s1)
    andi t0, t0, 0x40
    beqz t0, uart_wait_idle_2

    # Signal UVM stimulus() to send 3 bytes (0xA5, 0x5A, 0x3C)
    li   t0, MB_BASE
    li   t1, 10
    sw   t1, MB_PROGRESS(t0)

    # Receive byte 1: 0xA5
    call uart_getc_poll
    li   a1, 0xA5
    li   a2, 12
    call check_eq

    # Receive byte 2: 0x5A
    call uart_getc_poll
    li   a1, 0x5A
    li   a2, 13
    call check_eq

    # Receive byte 3: 0x3C
    call uart_getc_poll
    li   a1, 0x3C
    li   a2, 14
    call check_eq

    # Test UART THRE interrupt via PLIC source 1 (IRQ_UART)
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    sw   zero, TD_UART_IIR(s0)
    li   t0, PLIC_BASE + (IRQ_UART * 4)
    li   t1, 1
    sw   t1, 0(t0)
    li   t0, PLIC_ENABLE
    li   t1, (1 << IRQ_UART)
    sw   t1, 0(t0)
    li   t0, MIE_MEIE
    csrs mie, t0
    csrsi mstatus, MSTATUS_MIE
    li   t0, 0x02                      # IER = THRE enable (TX FIFO is empty)
    sw   t0, 0x04(s1)
    li   t2, 4000
wait_uart_irq:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_uart_irq
    addi t2, t2, -1
    bnez t2, wait_uart_irq
got_uart_irq:
    csrci mstatus, MSTATUS_MIE
    li   t0, MIE_MEIE
    csrc mie, t0
    li   t0, PLIC_ENABLE
    sw   zero, 0(t0)
    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 15
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_UART
    li   a2, 16
    call check_eq
    lw   a0, TD_UART_IIR(s0)
    andi a0, a0, 0x0F                  # IIR[3:0] == 4'h4 (THRE)
    li   a1, 4
    li   a2, 17
    call check_eq

    # =========================================================================
    # 4. QSPI flash controller: JEDEC RDID (0x9F) + Flash READ (0x03)
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 4
    sw   t1, MB_PROGRESS(t0)

    li   s1, QSPI_BASE
    sw   zero, 0x04(s1)                # CLKDIV = 0
    li   t0, 0x9F000000                # JEDEC RDID
    sw   t0, 0x08(s1)                  # SPICMD
    sw   zero, 0x0C(s1)                # SPIADR = 0
    li   t0, 0x00200008                # data=32b, addr=0b, cmd=8b
    sw   t0, 0x10(s1)                  # SPILEN
    sw   zero, 0x14(s1)                # SPIDUM = 0
    li   t0, 0x101                     # RD + CS0
    sw   t0, 0x00(s1)                  # STATUS
qspi_rdid_wait:
    lw   t0, 0x00(s1)
    andi t0, t0, 1
    beqz t0, qspi_rdid_wait
    lw   a0, 0x20(s1)                  # RXFIFO
    li   a1, 0xEF401600                # spi_flash_model W25Q32 JEDEC ID
    li   a2, 18
    call check_eq

    # Flash READ word at offset 0 (must not be erased 0xFFFFFFFF)
    li   t0, 0x03000000
    sw   t0, 0x08(s1)                  # SPICMD = 0x03
    sw   zero, 0x0C(s1)                # SPIADR = 0
    li   t0, 0x00201808                # data=32b, addr=24b, cmd=8b
    sw   t0, 0x10(s1)
    li   t0, 0x101
    sw   t0, 0x00(s1)
qspi_rd_wait:
    lw   t0, 0x00(s1)
    andi t0, t0, 1
    beqz t0, qspi_rd_wait
    lw   t1, 0x20(s1)
    li   t2, -1
    sne_qspi:                          # check word != 0xFFFFFFFF
    beq  t1, t2, qspi_bad_word
    li   a0, 1
    j    qspi_chk_word
qspi_bad_word:
    li   a0, 0
qspi_chk_word:
    li   a1, 1
    li   a2, 19
    call check_eq

    # =========================================================================
    # 5. SPI2 master: TX transfer + PLIC source 2 (IRQ_SPI2)
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 5
    sw   t1, MB_PROGRESS(t0)

    li   s1, SPI2_BASE
    li   t0, 1
    sw   t0, 0x04(s1)                  # CLKDIV = 1
    li   t0, 0xA5000000                # cmd byte = 0xA5
    sw   t0, 0x08(s1)                  # SPICMD
    sw   zero, 0x0C(s1)                # SPIADR = 0
    li   t0, 0x00200008                # cmd=8b, addr=0b, data=32b
    sw   t0, 0x10(s1)                  # SPILEN
    sw   zero, 0x14(s1)                # SPIDUM = 0
    li   t0, 0x12345678
    sw   t0, 0x18(s1)                  # TXFIFO
    li   t0, 0x102                     # WR + CS0
    sw   t0, 0x00(s1)                  # STATUS
spi2_tx_wait:
    lw   t0, 0x00(s1)
    andi t1, t0, 1
    beqz t1, spi2_tx_wait
    srli a0, t0, 24                    # TX FIFO elements must be 0
    andi a0, a0, 0x1F
    li   a1, 0
    li   a2, 20
    call check_eq

    # SPI2 interrupt via PLIC source 2 (IRQ_SPI2)
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    li   t0, PLIC_BASE + (IRQ_SPI2 * 4)
    li   t1, 1
    sw   t1, 0(t0)
    li   t0, PLIC_ENABLE
    li   t1, (1 << IRQ_SPI2)
    sw   t1, 0(t0)
    li   t0, MIE_MEIE
    csrs mie, t0
    csrsi mstatus, MSTATUS_MIE
    li   t0, 0x80000800                # INTCFG: en=1, th_tx=0 (TX empty), th_rx=8
    sw   t0, 0x24(s1)
    li   t2, 4000
wait_spi2_irq:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_spi2_irq
    addi t2, t2, -1
    bnez t2, wait_spi2_irq
got_spi2_irq:
    csrci mstatus, MSTATUS_MIE
    li   t0, MIE_MEIE
    csrc mie, t0
    li   t0, PLIC_ENABLE
    sw   zero, 0(t0)
    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 21
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_SPI2
    li   a2, 22
    call check_eq

    # =========================================================================
    # 6. GPIO: output SET/CLR + pin-driven input read + PLIC source 4 IRQ
    # =========================================================================
    li   t0, MB_BASE
    li   t1, 6
    sw   t1, MB_PROGRESS(t0)

    li   s1, GPIO_BASE
    li   t0, 0x00FF0000                # [23:16] outputs, [3:0] inputs
    sw   t0, 0x00(s1)                  # PADDIR
    li   t0, 0x00FF000F                # enable input sync on [23:16] & [3:0]
    sw   t0, 0x04(s1)                  # GPIOEN
    li   t0, 0x00A50000
    sw   t0, 0x0C(s1)                  # PADOUT
    li   t0, 0x005A0000
    sw   t0, 0x10(s1)                  # PADOUTSET -> 0x00FF0000
    lw   a0, 0x0C(s1)
    li   a1, 0x00FF0000
    li   a2, 23
    call check_eq
    li   t0, 0x000F0000
    sw   t0, 0x14(s1)                  # PADOUTCLR -> 0x00F00000
    lw   a0, 0x0C(s1)
    li   a1, 0x00F00000
    li   a2, 24
    call check_eq

    # Wait a couple cycles for input synchronizer on [23:16]
    nop
    nop
    nop
    nop
    lw   a0, 0x08(s1)                  # PADIN
    srli a0, a0, 16
    andi a0, a0, 0xFF
    li   a1, 0xF0
    li   a2, 25
    call check_eq

    # Signal UVM stimulus() to drive GPIO[3:0] = 4'h6
    li   t0, MB_BASE
    li   t1, 20
    sw   t1, MB_PROGRESS(t0)

    li   t2, 10000
wait_gpio_in:
    lw   t3, 0x08(s1)
    andi t3, t3, 0x0F
    li   t4, 0x06
    beq  t3, t4, got_gpio_in
    addi t2, t2, -1
    bnez t2, wait_gpio_in
got_gpio_in:
    lw   a0, 0x08(s1)
    andi a0, a0, 0x0F
    li   a1, 0x06
    li   a2, 26
    call check_eq

    # GPIO edge interrupts: pin 0 rising (01), pin 1 falling (00), others none (11)
    # INTTYPE0[1:0]=01, INTTYPE0[3:2]=00 -> 0xFFFFFFF1
    sw   zero, TD_MEI_CNT(s0)
    sw   zero, TD_LAST_PLIC(s0)
    sw   zero, TD_GPIO_ISTA(s0)
    li   t0, 0xFFFFFFF1
    sw   t0, 0x1C(s1)                  # INTTYPE0
    li   t0, -1
    sw   t0, 0x20(s1)                  # INTTYPE1
    li   t0, 0x03                      # INTEN pins 0 & 1
    sw   t0, 0x18(s1)
    lw   zero, 0x24(s1)                # clear any stale INTSTATUS before arming

    li   t0, PLIC_BASE + (IRQ_GPIO * 4)
    li   t1, 1
    sw   t1, 0(t0)
    li   t0, PLIC_ENABLE
    li   t1, (1 << IRQ_GPIO)
    sw   t1, 0(t0)
    li   t0, MIE_MEIE
    csrs mie, t0
    csrsi mstatus, MSTATUS_MIE

    # Signal UVM stimulus() to toggle GPIO[1:0] 2'b10 -> 2'b01
    li   t0, MB_BASE
    li   t1, 21
    sw   t1, MB_PROGRESS(t0)

    li   t2, 10000
wait_gpio_irq:
    lw   t3, TD_MEI_CNT(s0)
    bnez t3, got_gpio_irq
    addi t2, t2, -1
    bnez t2, wait_gpio_irq
got_gpio_irq:
    csrci mstatus, MSTATUS_MIE
    li   t0, MIE_MEIE
    csrc mie, t0
    li   t0, PLIC_ENABLE
    sw   zero, 0(t0)

    li   t0, MB_BASE
    li   t1, 22
    sw   t1, MB_PROGRESS(t0)

    lw   a0, TD_MEI_CNT(s0)
    li   a1, 1
    li   a2, 27
    call check_eq
    lw   a0, TD_LAST_PLIC(s0)
    li   a1, IRQ_GPIO
    li   a2, 28
    call check_eq
    lw   a0, TD_GPIO_ISTA(s0)
    andi a0, a0, 0x03                  # both pin 0 (rise) and pin 1 (fall) latched
    li   a1, 0x03
    li   a2, 29
    call check_eq

    # Cleanup
    li   a0, 0
    call set_trap_hook
    la   a0, msg_all_done
    call puts

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    lw   s1,  8(sp)
    lw   s2, 12(sp)
    lw   s3, 16(sp)
    addi sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# uart_getc_poll: bounded poll for UART LSR[0] (DR), return RBR byte in a0
# -----------------------------------------------------------------------------
uart_getc_poll:
    li   t0, UART_BASE
    li   t2, 50000
ugp_loop:
    lw   t1, UART_LSR(t0)
    andi t1, t1, 1
    bnez t1, ugp_ready
    addi t2, t2, -1
    bnez t2, ugp_loop
    li   a0, 0xFF                      # timeout sentinel
    ret
ugp_ready:
    lw   a0, 0x00(t0)
    andi a0, a0, 0xFF
    ret

# -----------------------------------------------------------------------------
# Trap hook: handles MSI, MTI, and PLIC MEI (Timer, UART, SPI2, GPIO)
# -----------------------------------------------------------------------------
periph_hook:
    li   t0, TEST_DATA
    li   t1, MCAUSE_MSI
    beq  a0, t1, hook_msi
    li   t1, MCAUSE_MTI
    beq  a0, t1, hook_mti
    li   t1, MCAUSE_MEI
    beq  a0, t1, hook_mei
    li   a0, TRAP_FATAL
    ret

hook_msi:
    li   t1, CLINT_MSIP
    sw   zero, 0(t1)
    lw   t2, TD_MSI_CNT(t0)
    addi t2, t2, 1
    sw   t2, TD_MSI_CNT(t0)
    li   a0, TRAP_RETURN
    ret

hook_mti:
    li   t1, CLINT_MTIMECMP_HI
    li   t2, -1
    sw   t2, 0(t1)
    li   t1, CLINT_MTIMECMP_LO
    sw   t2, 0(t1)
    lw   t2, TD_MTI_CNT(t0)
    addi t2, t2, 1
    sw   t2, TD_MTI_CNT(t0)
    li   a0, TRAP_RETURN
    ret

hook_mei:
    li   t1, PLIC_CLAIM
    lw   t3, 0(t1)                     # t3 = claimed PLIC source ID
    sw   t3, TD_LAST_PLIC(t0)
    lw   t2, TD_MEI_CNT(t0)
    addi t2, t2, 1
    sw   t2, TD_MEI_CNT(t0)

    li   t1, IRQ_TIMER
    beq  t3, t1, hook_plic_timer
    li   t1, IRQ_UART
    beq  t3, t1, hook_plic_uart
    li   t1, IRQ_SPI2
    beq  t3, t1, hook_plic_spi2
    li   t1, IRQ_GPIO
    beq  t3, t1, hook_plic_gpio
    j    hook_plic_done

hook_plic_timer:
    li   t1, TIMER_BASE
    sw   zero, 0x04(t1)                # stop T0
    sw   zero, 0x08(t1)                # clear T0_CMP
    sw   zero, 0x14(t1)                # stop T1
    sw   zero, 0x18(t1)                # clear T1_CMP
    j    hook_plic_done

hook_plic_uart:
    li   t1, UART_BASE
    sw   zero, 0x04(t1)                # disable IER FIRST so THRE cannot re-latch
    lw   t2, 0x08(t1)                  # read IIR (clears THRE)
    sw   t2, TD_UART_IIR(t0)
    nop
    nop
    j    hook_plic_done

hook_plic_spi2:
    li   t1, SPI2_BASE
    sw   zero, 0x24(t1)                # INTCFG = 0
    lw   zero, 0x28(t1)                # read INTSTA
    j    hook_plic_done

hook_plic_gpio:
    li   t1, GPIO_BASE
    sw   zero, 0x18(t1)                # INTEN = 0
    lw   t2, 0x24(t1)                  # read INTSTATUS (clears on read)
    sw   t2, TD_GPIO_ISTA(t0)

hook_plic_done:
    li   t1, PLIC_CLAIM
    sw   t3, 0(t1)                     # complete PLIC source
    li   a0, TRAP_RETURN
    ret

msg_uart_tx:  .asciz "[PERIPH] UART_TX_BANNER_OK\r\n"
msg_all_done: .asciz "[PERIPH] ALL_PERIPHERALS_OK\r\n"
    .align 2

    .include "g6_lib.S"

