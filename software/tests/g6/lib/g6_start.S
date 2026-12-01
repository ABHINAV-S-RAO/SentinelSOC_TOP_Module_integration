# =============================================================================
# g6_start.S -- common startup for every G6 core-mode firmware test
#
# A test file looks like this:
#
#     .include "g6_start.S"         # FIRST line: entry, vectors, startup
#     test_main:                    # called in Machine mode, return with ret
#         ...  li a0, <got> ; li a1, <expected> ; li a2, <check id> ; call check_eq
#         ret
#     .include "g6_lib.S"           # LAST line: trap handler, check_eq, UART
#
# Build: software/tests/g6/build.sh  (signs every test into verif/vip_verif/images/)
# Run:   cd verif/vip_verif && make fw FW=<test name>
#
# Startup (Machine mode): mtvec -> clear DSRAM (mailbox included) -> stack ->
# park mtimecmp -> all interrupts off -> call test_main -> g6_finish.
# The BootROM has already set up the UART (8N1, sim-fast divisor).
# DIFT policy (TCR/TPR) is left at 0, i.e. off; a test may set it.
#
# Mailbox (DSRAM, read by the UVM test through fw_if):
#   MB_RESULT    0 while running; TEST_PASS, or TEST_FAIL | code when done
#                (written LAST, after the final UART line)
#                  0xDEADC0nn  nn check(s) failed
#                  0xDEAD0000  test_main returned without running any check
#                  0xDEADEccc  unexpected trap, ccc = mcause (bit 11 = interrupt)
#   MB_CHECKS    checks run           MB_FAILS     checks failed
#   MB_FAIL_ID / MB_FAIL_GOT / MB_FAIL_EXP   the first failing check
#   MB_TRAP_HOOK address of the test's trap hook (0 = none: any trap is fatal)
#   MB_TRAP_COUNT, MB_LAST_MCAUSE / MEPC / MTVAL   updated on every trap
#   MB_PROGRESS  free for the test (step number); printed by the TB on timeout
#
# DSRAM layout: 0x2_0000 mailbox | 0x2_0100 TEST_DATA (free for tests, up to
# TEST_DATA_END) | stack grows down from STACK_TOP.
# =============================================================================

    # ---- memory map ----------------------------------------------------------
    .equ BOOTROM_BASE,  0x00000000
    .equ ISRAM_BASE,    0x00010000
    .equ DSRAM_BASE,    0x00020000
    .equ CTRL_BASE,     0x00030000
    .equ VERIFY_BASE,   0x00050000
    .equ CLINT_BASE,    0x02000000
    .equ CLINT_MSIP,    0x02000000
    .equ CLINT_MTIMECMP_LO, 0x02004000
    .equ CLINT_MTIMECMP_HI, 0x02004004
    .equ CLINT_MTIME_LO,    0x0200BFF8
    .equ CLINT_MTIME_HI,    0x0200BFFC
    .equ PLIC_BASE,     0x0C000000     # priority[n] at +4n
    .equ PLIC_PENDING,  0x0C001000
    .equ PLIC_ENABLE,   0x0C002000
    .equ PLIC_THRESH,   0x0C200000
    .equ PLIC_CLAIM,    0x0C200004     # claim (read) / complete (write)
    .equ QSPI_BASE,     0x10500000
    .equ TIMER_BASE,    0x10501000     # timer0: +0 VALUE +4 CTRL +8 CMP
    .equ SPI2_BASE,     0x10502000
    .equ UART_BASE,     0x10503000
    .equ UART_LSR,      0x14
    .equ GPIO_BASE,     0x10600000
    .equ DM_BASE,       0x1A110000

    # PLIC source ids
    .equ IRQ_UART,  1
    .equ IRQ_SPI2,  2
    .equ IRQ_QSPI,  3
    .equ IRQ_GPIO,  4
    .equ IRQ_TIMER, 5
    .equ IRQ_DIFT,  8

    # mcause values
    .equ MCAUSE_ILLEGAL,  2
    .equ MCAUSE_BREAK,    3
    .equ MCAUSE_LD_FAULT, 5
    .equ MCAUSE_ST_FAULT, 7
    .equ MCAUSE_ECALL_U,  8
    .equ MCAUSE_ECALL_M,  11
    .equ MCAUSE_MSI,      0x80000003
    .equ MCAUSE_MTI,      0x80000007
    .equ MCAUSE_MEI,      0x8000000B

    # mie / mstatus bits
    .equ MIE_MSIE,      0x008
    .equ MIE_MTIE,      0x080
    .equ MIE_MEIE,      0x800
    .equ MSTATUS_MIE,   0x8

    # ---- mailbox (keep in step with verif/vip_verif/fw/fw_if.sv) ------------
    .equ MB_BASE,        0x00020000
    .equ MB_RESULT,      0x00
    .equ MB_CHECKS,      0x04
    .equ MB_FAILS,       0x08
    .equ MB_FAIL_ID,     0x0C
    .equ MB_FAIL_GOT,    0x10
    .equ MB_FAIL_EXP,    0x14
    .equ MB_TRAP_HOOK,   0x18
    .equ MB_TRAP_COUNT,  0x1C
    .equ MB_LAST_MCAUSE, 0x20
    .equ MB_LAST_MEPC,   0x24
    .equ MB_LAST_MTVAL,  0x28
    .equ MB_PROGRESS,    0x2C

    .equ TEST_PASS,      0xB007B007
    .equ TEST_FAIL,      0xDEAD0000

    .equ TEST_DATA,      0x00020100
    .equ TEST_DATA_END,  0x00020800
    .equ STACK_TOP,      0x00021000

    # trap hook return values (a0)
    .equ TRAP_RETURN,    0             # mret to mepc (interrupts)
    .equ TRAP_SKIP,      1             # mret to mepc + 4 (skip the faulting instruction)
    .equ TRAP_FATAL,     2             # unexpected: end the test as FAILED

    .text
_start:
    j    g6_init

# Ibex mtvec is vectored with a 256-byte aligned base: exceptions go to
# base+0, interrupt n to base+4n. Every entry goes to the common handler.
    .align 8
g6_vectors:
    .rept 32
    j    g6_trap_entry
    .endr

g6_init:
    la   t0, g6_vectors
    csrw mtvec, t0
    csrw mie, zero
    csrci mstatus, MSTATUS_MIE
    li   t0, DSRAM_BASE                # clear DSRAM: mailbox, test data, stack
    li   t1, STACK_TOP
g6_clear:
    sw   zero, 0(t0)
    addi t0, t0, 4
    bltu t0, t1, g6_clear
    li   sp, STACK_TOP
    li   t0, CLINT_MTIMECMP_HI         # park the machine timer
    li   t1, -1
    sw   t1, 0(t0)
    li   t0, CLINT_MTIMECMP_LO
    sw   t1, 0(t0)
    la   a0, g6_msg_start
    call puts
    call test_main
    j    g6_finish
