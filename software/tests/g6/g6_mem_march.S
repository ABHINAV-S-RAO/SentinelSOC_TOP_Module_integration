# =============================================================================
# g6_mem_march.S -- Exhaustive bare-metal memory march & CPU datapath test
#                   (Checklist 6.12, firmware mode).
#
# Covers:
#   1. Full March C- across DSRAM TEST_DATA (0x0002_0100 .. 0x0002_07FC,
#      448 words = 1792 bytes; leaves Mailbox 0x2_0000 and active stack safe):
#        Pass 1: up   W(0)
#        Pass 2: up   R(0), W(0xFFFFFFFF)
#        Pass 3: up   R(0xFFFFFFFF), W(0)
#        Pass 4: down R(0), W(0xFFFFFFFF)
#        Pass 5: down R(0xFFFFFFFF), W(0)
#        Pass 6: down R(0)
#   2. Checkerboard 0xAAAAAAAA / 0x55555555 (both polarities) across TEST_DATA
#   3. Address-as-data uniqueness (addr ^ 0xA5A55A5A) across TEST_DATA
#   4. Walking-1 and Walking-0 across 32-bit word data bits
#   5. Sub-word byte (sb/lb/lbu) & halfword (sh/lh/lhu) lane isolation and
#      sign/zero-extension across all 4 byte lanes & 2 halfword lanes
#   6. RV32M multiplier/divider edge cases (signed, unsigned, div0, overflow)
#   7. Post-boot access protection (BootROM read fault, ISRAM write-lock fault,
#      CTRL/VERIFY privileged window fault, unmapped address fault)
#
# Run: cd verif/vip_verif && make fw FW=g6_mem_march
# =============================================================================
    .include "g6_start.S"

test_main:
    addi sp, sp, -32
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    sw   s2, 12(sp)
    sw   s3, 16(sp)
    sw   s4, 20(sp)

    li   s0, TEST_DATA                 # start of scratch DSRAM (0x0002_0100)
    li   s1, TEST_DATA_END             # exclusive end         (0x0002_0800)
    li   s2, -1                        # 0xFFFFFFFF

    # -------------------------------------------------------------------------
    # 1. March C- across all 448 words of TEST_DATA
    # -------------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 1
    sw   t1, MB_PROGRESS(t0)

    # Pass 1: ascending W(0)
    mv   t4, s0
mc_p1:
    sw   zero, 0(t4)
    addi t4, t4, 4
    bltu t4, s1, mc_p1

    # Pass 2: ascending R(0), W(1)
    mv   t4, s0
    li   t5, 0                         # mismatch counter
mc_p2:
    lw   t6, 0(t4)
    beqz t6, mc_p2_ok
    addi t5, t5, 1
mc_p2_ok:
    sw   s2, 0(t4)
    addi t4, t4, 4
    bltu t4, s1, mc_p2
    mv   a0, t5
    li   a1, 0
    li   a2, 1
    call check_eq

    # Pass 3: ascending R(1), W(0)
    mv   t4, s0
    li   t5, 0
mc_p3:
    lw   t6, 0(t4)
    beq  t6, s2, mc_p3_ok
    addi t5, t5, 1
mc_p3_ok:
    sw   zero, 0(t4)
    addi t4, t4, 4
    bltu t4, s1, mc_p3
    mv   a0, t5
    li   a1, 0
    li   a2, 2
    call check_eq

    # Pass 4: descending R(0), W(1)
    addi t4, s1, -4
    li   t5, 0
mc_p4:
    lw   t6, 0(t4)
    beqz t6, mc_p4_ok
    addi t5, t5, 1
mc_p4_ok:
    sw   s2, 0(t4)
    addi t4, t4, -4
    bgeu t4, s0, mc_p4
    mv   a0, t5
    li   a1, 0
    li   a2, 3
    call check_eq

    # Pass 5: descending R(1), W(0)
    addi t4, s1, -4
    li   t5, 0
mc_p5:
    lw   t6, 0(t4)
    beq  t6, s2, mc_p5_ok
    addi t5, t5, 1
mc_p5_ok:
    sw   zero, 0(t4)
    addi t4, t4, -4
    bgeu t4, s0, mc_p5
    mv   a0, t5
    li   a1, 0
    li   a2, 4
    call check_eq

    # Pass 6: descending R(0)
    addi t4, s1, -4
    li   t5, 0
mc_p6:
    lw   t6, 0(t4)
    beqz t6, mc_p6_ok
    addi t5, t5, 1
mc_p6_ok:
    addi t4, t4, -4
    bgeu t4, s0, mc_p6
    mv   a0, t5
    li   a1, 0
    li   a2, 5
    call check_eq

    # -------------------------------------------------------------------------
    # 2. Checkerboard 0xAAAAAAAA / 0x55555555 (both polarities)
    # -------------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 2
    sw   t1, MB_PROGRESS(t0)

    li   s3, 0xAAAAAAAA
    li   s4, 0x55555555

    mv   t4, s0
    li   t5, 0
cb_w1:
    andi t6, t4, 4
    beqz t6, cb_w1_even
    sw   s4, 0(t4)
    j    cb_w1_next
cb_w1_even:
    sw   s3, 0(t4)
cb_w1_next:
    addi t4, t4, 4
    bltu t4, s1, cb_w1

    mv   t4, s0
cb_r1:
    lw   a3, 0(t4)
    andi t6, t4, 4
    beqz t6, cb_r1_even
    beq  a3, s4, cb_r1_ok
    addi t5, t5, 1
    j    cb_r1_ok
cb_r1_even:
    beq  a3, s3, cb_r1_ok
    addi t5, t5, 1
cb_r1_ok:
    addi t4, t4, 4
    bltu t4, s1, cb_r1
    mv   a0, t5
    li   a1, 0
    li   a2, 6
    call check_eq

    # Inverted checkerboard
    mv   t4, s0
    li   t5, 0
cb_w2:
    andi t6, t4, 4
    beqz t6, cb_w2_even
    sw   s3, 0(t4)
    j    cb_w2_next
cb_w2_even:
    sw   s4, 0(t4)
cb_w2_next:
    addi t4, t4, 4
    bltu t4, s1, cb_w2

    mv   t4, s0
cb_r2:
    lw   a3, 0(t4)
    andi t6, t4, 4
    beqz t6, cb_r2_even
    beq  a3, s3, cb_r2_ok
    addi t5, t5, 1
    j    cb_r2_ok
cb_r2_even:
    beq  a3, s4, cb_r2_ok
    addi t5, t5, 1
cb_r2_ok:
    addi t4, t4, 4
    bltu t4, s1, cb_r2
    mv   a0, t5
    li   a1, 0
    li   a2, 7
    call check_eq

    # -------------------------------------------------------------------------
    # 3. Address-as-data uniqueness test (detects address-decoder aliasing)
    # -------------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 3
    sw   t1, MB_PROGRESS(t0)

    li   s3, 0xA5A55A5A
    mv   t4, s0
ad_w:
    xor  t6, t4, s3
    sw   t6, 0(t4)
    addi t4, t4, 4
    bltu t4, s1, ad_w

    mv   t4, s0
    li   t5, 0
ad_r:
    lw   a3, 0(t4)
    xor  t6, t4, s3
    beq  a3, t6, ad_ok
    addi t5, t5, 1
ad_ok:
    addi t4, t4, 4
    bltu t4, s1, ad_r
    mv   a0, t5
    li   a1, 0
    li   a2, 8
    call check_eq

    # -------------------------------------------------------------------------
    # 4. Walking-1 and Walking-0 across all 32 data bits
    # -------------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 4
    sw   t1, MB_PROGRESS(t0)

    li   t4, 1                         # walking bit
    li   t5, 0                         # bit index
    li   a4, 32
    li   a5, 0                         # walking-1 errors
    li   a6, 0                         # walking-0 errors
walk_loop:
    sw   t4, 0(s0)
    not  t6, t4
    sw   t6, 4(s0)
    lw   a3, 0(s0)
    beq  a3, t4, walk1_ok
    addi a5, a5, 1
walk1_ok:
    lw   a3, 4(s0)
    beq  a3, t6, walk0_ok
    addi a6, a6, 1
walk0_ok:
    slli t4, t4, 1
    addi t5, t5, 1
    bltu t5, a4, walk_loop

    mv   a0, a5
    li   a1, 0
    li   a2, 9
    call check_eq
    mv   a0, a6
    li   a1, 0
    li   a2, 10
    call check_eq

    # -------------------------------------------------------------------------
    # 5. Sub-word byte (sb/lb/lbu) & halfword (sh/lh/lhu) lane isolation
    # -------------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 5
    sw   t1, MB_PROGRESS(t0)

    li   t4, 0x11223344
    sw   t4, 0(s0)

    li   t4, 0x80
    sb   t4, 0(s0)
    lw   a0, 0(s0)
    li   a1, 0x11223380
    li   a2, 11
    call check_eq

    li   t4, 0x7F
    sb   t4, 1(s0)
    lw   a0, 0(s0)
    li   a1, 0x11227F80
    li   a2, 12
    call check_eq

    li   t4, 0xAA
    sb   t4, 2(s0)
    lw   a0, 0(s0)
    li   a1, 0x11AA7F80
    li   a2, 13
    call check_eq

    li   t4, 0x55
    sb   t4, 3(s0)
    lw   a0, 0(s0)
    li   a1, 0x55AA7F80
    li   a2, 14
    call check_eq

    lb   a0, 0(s0)
    li   a1, 0xFFFFFF80
    li   a2, 15
    call check_eq

    lbu  a0, 0(s0)
    li   a1, 0x00000080
    li   a2, 16
    call check_eq

    lb   a0, 2(s0)
    li   a1, 0xFFFFFFAA
    li   a2, 17
    call check_eq

    lbu  a0, 3(s0)
    li   a1, 0x00000055
    li   a2, 18
    call check_eq

    # Halfword stores & loads
    li   t4, 0xCAFEBABE
    sw   t4, 4(s0)
    li   t4, 0x8001
    sh   t4, 4(s0)
    lw   a0, 4(s0)
    li   a1, 0xCAFE8001
    li   a2, 19
    call check_eq

    lh   a0, 4(s0)
    li   a1, 0xFFFF8001
    li   a2, 20
    call check_eq

    lhu  a0, 4(s0)
    li   a1, 0x00008001
    li   a2, 21
    call check_eq

    li   t4, 0x7FFE
    sh   t4, 6(s0)
    lw   a0, 4(s0)
    li   a1, 0x7FFE8001
    li   a2, 22
    call check_eq

    lh   a0, 6(s0)
    li   a1, 0x00007FFE
    li   a2, 23
    call check_eq

    # -------------------------------------------------------------------------
    # 6. RV32M edge cases
    # -------------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 6
    sw   t1, MB_PROGRESS(t0)

    li   t4, -7
    li   t5, 9
    mul  a0, t4, t5
    li   a1, -63
    li   a2, 24
    call check_eq

    li   t4, -1
    li   t5, -1
    mulh a0, t4, t5
    li   a1, 0
    li   a2, 25
    call check_eq

    mulhu a0, t4, t5                   # 0xFFFFFFFF * 0xFFFFFFFF high = 0xFFFFFFFE
    li   a1, 0xFFFFFFFE
    li   a2, 26
    call check_eq

    li   t4, 0x80000000                # INT_MIN / -1 == INT_MIN, rem == 0
    li   t5, -1
    div  a0, t4, t5
    li   a1, 0x80000000
    li   a2, 27
    call check_eq

    rem  a0, t4, t5
    li   a1, 0
    li   a2, 28
    call check_eq

    li   t4, 12345                     # div by 0: quotient = -1, rem = dividend
    divu a0, t4, zero
    li   a1, -1
    li   a2, 29
    call check_eq

    remu a0, t4, zero
    li   a1, 12345
    li   a2, 30
    call check_eq

    # -------------------------------------------------------------------------
    # 7. Post-boot access protection & bus fault traps
    # -------------------------------------------------------------------------
    li   t0, MB_BASE
    li   t1, 7
    sw   t1, MB_PROGRESS(t0)

    la   a0, mm_fault_hook
    call set_trap_hook

    # 7a. BootROM data read post-boot -> Load Access Fault (mcause = 5)
    li   t0, BOOTROM_BASE
    lw   zero, 0(t0)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_LD_FAULT
    li   a2, 31
    call check_eq

    # 7b. ISRAM write lock -> Store Access Fault (mcause = 7)
    li   t0, ISRAM_BASE
    sw   zero, 0(t0)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ST_FAULT
    li   a2, 32
    call check_eq

    # 7c. Privileged CTRL read post-boot -> Load Access Fault (mcause = 5)
    li   t0, CTRL_BASE
    lw   zero, 0(t0)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_LD_FAULT
    li   a2, 33
    call check_eq

    # 7d. Unmapped address store -> Store Access Fault (mcause = 7)
    li   t0, 0x20000000
    sw   zero, 0(t0)
    li   t0, MB_BASE
    lw   a0, MB_LAST_MCAUSE(t0)
    li   a1, MCAUSE_ST_FAULT
    li   a2, 34
    call check_eq

    li   a0, 0
    call set_trap_hook

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    lw   s1,  8(sp)
    lw   s2, 12(sp)
    lw   s3, 16(sp)
    lw   s4, 20(sp)
    addi sp, sp, 32
    ret

# Trap hook: accept only Load/Store access faults and skip the faulting insn
mm_fault_hook:
    li   t0, MCAUSE_LD_FAULT
    beq  a0, t0, mm_fault_skip
    li   t0, MCAUSE_ST_FAULT
    beq  a0, t0, mm_fault_skip
    li   a0, TRAP_FATAL
    ret
mm_fault_skip:
    li   a0, TRAP_SKIP
    ret

    .include "g6_lib.S"

