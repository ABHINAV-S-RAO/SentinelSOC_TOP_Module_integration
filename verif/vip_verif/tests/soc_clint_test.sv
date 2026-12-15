// =============================================================================
// soc_clint_test.sv -- Dedicated CLINT (clint_obi) verification test
//
// Accountable: Vibhu
// DUT:         final_soc_top.u_clint (rtl/Interrupts/clint.sv)
// Base addr:   0x0200_0000 (64 KB OBI slave window, SEL_CLINT)
// Interrupts:  msip_o -> irq_msoft -> Ibex irq_software_i
//              mtip_o -> irq_mtimer -> Ibex irq_timer_i
//
// Phases:
//   1. Post-reset defaults (msip=0, mtimecmp=64'hFFFF_FFFF_FFFF_FFFF, mtime ticking)
//   2. MSIP RAZ/WI upper bits, byte-enable lane 0 masking, irq_msoft assert/clear
//   3. Byte-enable sweep across MTIMECMP_LO/HI and MTIME_LO/HI + 64-bit toggle sweep
//   4. 64-bit unsigned compare corner cases (high-word dominance, MSB=1 unsigned,
//      safe 64-bit update, tick-across threshold, clear via mtimecmp & via mtime)
//   5. 32->64-bit carry and full 64-bit rollover across 64'hFFFF_FFFF_FFFF_FFFF
//   6. Independent {msip, mtip} 4-state matrix: (0,0), (0,1), (1,0), (1,1)
//   7. Unmapped offsets (reads and writes): err=1, rdata=0, no register corruption
// =============================================================================

class soc_clint_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_clint_seq)

  virtual irq_mon_if vif_irq;

  int n_checks;
  int n_fail;

  localparam logic [31:0] CLINT_BASE        = 32'h0200_0000;
  localparam logic [31:0] CLINT_MSIP        = CLINT_BASE + 32'h0000;
  localparam logic [31:0] CLINT_MTIMECMP_LO = CLINT_BASE + 32'h4000;
  localparam logic [31:0] CLINT_MTIMECMP_HI = CLINT_BASE + 32'h4004;
  localparam logic [31:0] CLINT_MTIME_LO    = CLINT_BASE + 32'hBFF8;
  localparam logic [31:0] CLINT_MTIME_HI    = CLINT_BASE + 32'hBFFC;

  // Functional coverage for CLINT verification plan
  covergroup cg_clint_irq with function sample(bit msip, bit mtip);
    option.per_instance = 1;
    cp_msip : coverpoint msip;
    cp_mtip : coverpoint mtip;
    x_irqs  : cross cp_msip, cp_mtip;
  endgroup

  covergroup cg_clint_access with function sample(logic [15:0] off, bit we, logic [3:0] be, bit err);
    option.per_instance = 1;
    cp_reg : coverpoint off {
      bins msip        = {16'h0000};
      bins mtimecmp_lo = {16'h4000};
      bins mtimecmp_hi = {16'h4004};
      bins mtime_lo    = {16'hBFF8};
      bins mtime_hi    = {16'hBFFC};
      bins unmapped    = {16'h0004, 16'h0008, 16'h3FFC, 16'h4008,
                          16'hBFF4, 16'hC000, 16'hFFFC};
    }
    cp_we : coverpoint we {
      bins rd = {1'b0};
      bins wr = {1'b1};
    }
    cp_be : coverpoint be {
      bins full = {4'b1111};
      bins b0   = {4'b0001};
      bins b1   = {4'b0010};
      bins b2   = {4'b0100};
      bins b3   = {4'b1000};
      bins h_lo = {4'b0011};
      bins h_hi = {4'b1100};
      bins mid  = {4'b0110};
      bins none = {4'b0000};
      bins no_l0 = {4'b1110};
    }
    cp_err : coverpoint err;
    x_reg_we : cross cp_reg, cp_we;
  endgroup

  function new(string name = "soc_clint_seq");
    super.new(name);
    cg_clint_irq    = new();
    cg_clint_access = new();
  endfunction

  // ------------------------------------------------------------------ helpers
  task bus(logic [31:0] a, bit we, logic [3:0] be, logic [31:0] wd,
           output logic [31:0] rdata, output bit err);
    obi_seq_item it;
    it = obi_seq_item::type_id::create("it");
    start_item(it);
    it.addr = a;
    it.we   = we;
    it.be   = be;
    it.data = wd;
    finish_item(it);
    rdata = it.data;
    err   = it.err;
    cg_clint_access.sample(a[15:0], we, be, err);
  endtask

  task wr_be(logic [31:0] a, logic [3:0] be, logic [31:0] wd);
    logic [31:0] unused;
    bit          err;
    bus(a, 1'b1, be, wd, unused, err);
    check(err === 1'b0, $sformatf("W %08h be=%04b wd=%08h err=0", a, be, wd));
  endtask

  task wr(logic [31:0] a, logic [31:0] wd);
    wr_be(a, 4'hF, wd);
  endtask

  task rd(logic [31:0] a, output logic [31:0] rdata);
    bit err;
    bus(a, 1'b0, 4'hF, 32'h0, rdata, err);
    check(err === 1'b0, $sformatf("R %08h err=0 (rdata=%08h)", a, rdata));
  endtask

  task cycles(int n);
    repeat (n) @(posedge vif_irq.clk_i);
  endtask

  function void check(bit ok, string what);
    n_checks++;
    if (ok) `uvm_info("CLINT", $sformatf("[PASS] %s", what), UVM_MEDIUM)
    else begin
      n_fail++;
      `uvm_error("CLINT", $sformatf("[FAIL] %s", what))
    end
  endfunction

  function automatic logic [31:0] apply_be_ref(logic [31:0] cur, logic [31:0] wd, logic [3:0] be);
    logic [31:0] res;
    for (int b = 0; b < 4; b++)
      res[b*8 +: 8] = be[b] ? wd[b*8 +: 8] : cur[b*8 +: 8];
    return res;
  endfunction

  // Safe RISC-V 64-bit mtimecmp write (parks HI=all-ones first to avoid glitches)
  task set_mtimecmp64(logic [63:0] cmp_val);
    wr(CLINT_MTIMECMP_HI, 32'hFFFF_FFFF);
    wr(CLINT_MTIMECMP_LO, cmp_val[31:0]);
    wr(CLINT_MTIMECMP_HI, cmp_val[63:32]);
  endtask

  // Write 64-bit mtime (parks mtimecmp_hi if desired by caller)
  task set_mtime64(logic [63:0] t_val);
    wr(CLINT_MTIME_HI, t_val[63:32]);
    wr(CLINT_MTIME_LO, t_val[31:0]);
  endtask

  task check_irqs(bit exp_msip, bit exp_mtip, string tag);
    cycles(2);
    cg_clint_irq.sample(vif_irq.irq_msoft, vif_irq.irq_mtimer);
    check(vif_irq.irq_msoft === exp_msip && vif_irq.irq_mtimer === exp_mtip,
          $sformatf("%s: msip=%b (exp %b), mtip=%b (exp %b)",
                    tag, vif_irq.irq_msoft, exp_msip, vif_irq.irq_mtimer, exp_mtip));
  endtask

  // ------------------------------------------------------------------ Phase 1
  task phase1_reset_state();
    logic [31:0] d, t0, t1;
    `uvm_info("CLINT", "=== Phase 1: Post-reset defaults ===", UVM_LOW)
    check_irqs(1'b0, 1'b0, "post-reset IRQs low");
    rd(CLINT_MSIP, d);
    check(d === 32'h0, $sformatf("MSIP reset == 0 (got %08h)", d));
    rd(CLINT_MTIMECMP_LO, d);
    check(d === 32'hFFFF_FFFF, $sformatf("MTIMECMP_LO reset == FFFFFFFF (got %08h)", d));
    rd(CLINT_MTIMECMP_HI, d);
    check(d === 32'hFFFF_FFFF, $sformatf("MTIMECMP_HI reset == FFFFFFFF (got %08h)", d));
    rd(CLINT_MTIME_HI, d);
    check(d === 32'h0, $sformatf("MTIME_HI reset == 0 (got %08h)", d));
    rd(CLINT_MTIME_LO, t0);
    cycles(10);
    rd(CLINT_MTIME_LO, t1);
    check(t1 > t0, $sformatf("MTIME_LO free-running (%08h -> %08h)", t0, t1));
  endtask

  // ------------------------------------------------------------------ Phase 2
  task phase2_msip();
    logic [31:0] d;
    `uvm_info("CLINT", "=== Phase 2: MSIP RAZ/WI, byte enables & irq_msoft ===", UVM_LOW)

    // Upper 31 bits must be RAZ/WI
    wr(CLINT_MSIP, 32'hFFFF_FFFF);
    rd(CLINT_MSIP, d);
    check(d === 32'h0000_0001, $sformatf("MSIP upper 31b RAZ/WI (got %08h)", d));
    check_irqs(1'b1, 1'b0, "MSIP=1 raises irq_msoft only");

    // Lane 0 masked (be=1110) must NOT clear msip_q
    wr_be(CLINT_MSIP, 4'b1110, 32'h0000_0000);
    rd(CLINT_MSIP, d);
    check(d === 32'h1 && vif_irq.irq_msoft === 1'b1, "MSIP be=1110 preserves msip=1");

    // Write 0xFFFF_FFFE (bit 0 = 0) clears msip_q
    wr(CLINT_MSIP, 32'hFFFF_FFFE);
    rd(CLINT_MSIP, d);
    check(d === 32'h0, $sformatf("MSIP cleared by bit0=0 (got %08h)", d));
    check_irqs(1'b0, 1'b0, "MSIP=0 clears irq_msoft");

    // Lane 0 masked (be=1110) must NOT set msip_q
    wr_be(CLINT_MSIP, 4'b1110, 32'hFFFF_FFFF);
    rd(CLINT_MSIP, d);
    check(d === 32'h0 && vif_irq.irq_msoft === 1'b0, "MSIP be=1110 preserves msip=0");

    // Single-byte write on lane 0 sets and clears msip_q
    wr_be(CLINT_MSIP, 4'b0001, 32'h0000_0001);
    check_irqs(1'b1, 1'b0, "MSIP be=0001 sets irq_msoft");
    wr_be(CLINT_MSIP, 4'b0001, 32'h0000_0000);
    check_irqs(1'b0, 1'b0, "MSIP be=0001 clears irq_msoft");
  endtask

  // ------------------------------------------------------------------ Phase 3
  task phase3_byte_enables_and_toggles();
    logic [31:0] d, exp, t0, t1;
    logic [3:0]  be_list[8] = '{4'b0001, 4'b0010, 4'b0100, 4'b1000,
                                4'b0011, 4'b1100, 4'b0110, 4'b0000};
    logic [31:0] pats[4]    = '{32'hAAAA_AAAA, 32'h5555_5555, 32'hFFFF_FFFF, 32'h0000_0000};

    `uvm_info("CLINT", "=== Phase 3: Byte enables & 64-bit toggle sweep ===", UVM_LOW)

    // Keep mtime small so mtimecmp writes don't spuriously assert during HI tests
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    set_mtime64(64'h0);

    // MTIMECMP_LO byte enables
    foreach (be_list[i]) begin
      wr(CLINT_MTIMECMP_LO, 32'hFFFF_FFFF);
      wr_be(CLINT_MTIMECMP_LO, be_list[i], 32'h1234_5678);
      rd(CLINT_MTIMECMP_LO, d);
      exp = apply_be_ref(32'hFFFF_FFFF, 32'h1234_5678, be_list[i]);
      check(d === exp, $sformatf("MTIMECMP_LO be=%04b got=%08h exp=%08h", be_list[i], d, exp));
    end

    // MTIMECMP_HI byte enables
    foreach (be_list[i]) begin
      wr(CLINT_MTIMECMP_HI, 32'hFFFF_FFFF);
      wr_be(CLINT_MTIMECMP_HI, be_list[i], 32'h89AB_CDEF);
      rd(CLINT_MTIMECMP_HI, d);
      exp = apply_be_ref(32'hFFFF_FFFF, 32'h89AB_CDEF, be_list[i]);
      check(d === exp, $sformatf("MTIMECMP_HI be=%04b got=%08h exp=%08h", be_list[i], d, exp));
    end

    // Park MTIMECMP high while testing MTIME byte enables
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);

    // MTIME_HI byte enables + verify MTIME_LO keeps ticking
    foreach (be_list[i]) begin
      wr(CLINT_MTIME_LO, 32'h0000_1000);
      wr(CLINT_MTIME_HI, 32'h5A5A_A5A5);
      rd(CLINT_MTIME_LO, t0);
      wr_be(CLINT_MTIME_HI, be_list[i], 32'h1357_2468);
      rd(CLINT_MTIME_HI, d);
      rd(CLINT_MTIME_LO, t1);
      exp = apply_be_ref(32'h5A5A_A5A5, 32'h1357_2468, be_list[i]);
      check(d === exp, $sformatf("MTIME_HI be=%04b got=%08h exp=%08h", be_list[i], d, exp));
      check(t1 > t0, $sformatf("MTIME_LO kept ticking across MTIME_HI write (%08h -> %08h)", t0, t1));
    end

    // MTIME_LO byte enables (upper bytes checked against reference, byte 0 within small tick window)
    foreach (be_list[i]) begin
      wr(CLINT_MTIME_HI, 32'h0000_00AA);
      wr(CLINT_MTIME_LO, 32'hA0B0_C000);
      wr_be(CLINT_MTIME_LO, be_list[i], 32'h1122_3300);
      rd(CLINT_MTIME_LO, d);
      exp = apply_be_ref(32'hA0B0_C000, 32'h1122_3300, be_list[i]);
      check(d[31:8] === exp[31:8] && d[7:0] < 8'h40,
            $sformatf("MTIME_LO be=%04b got=%08h exp_hi24=%06h", be_list[i], d, exp[31:8]));
      rd(CLINT_MTIME_HI, d);
      check(d === 32'h0000_00AA, $sformatf("MTIME_HI preserved on MTIME_LO write (got %08h)", d));
    end

    // Full 64-bit toggle patterns on MTIMECMP and MTIME
    foreach (pats[p]) begin
      wr(CLINT_MTIMECMP_LO, pats[p]);
      wr(CLINT_MTIMECMP_HI, pats[p]);
      rd(CLINT_MTIMECMP_LO, d);
      check(d === pats[p], $sformatf("MTIMECMP_LO pat %08h", pats[p]));
      rd(CLINT_MTIMECMP_HI, d);
      check(d === pats[p], $sformatf("MTIMECMP_HI pat %08h", pats[p]));
    end
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    foreach (pats[p]) begin
      wr(CLINT_MTIME_HI, pats[p]);
      wr(CLINT_MTIME_LO, pats[p] & 32'hFFFF_FF00);
      rd(CLINT_MTIME_HI, d);
      check(d === pats[p], $sformatf("MTIME_HI pat %08h", pats[p]));
    end
    set_mtime64(64'h0);
  endtask

  // ------------------------------------------------------------------ Phase 4
  task phase4_compare_corner_cases();
    `uvm_info("CLINT", "=== Phase 4: 64-bit unsigned compare corner cases ===", UVM_LOW)

    // 4a. High-word dominance (mtime_hi > mtimecmp_hi, mtime_lo < mtimecmp_lo) -> mtip = 1
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    set_mtime64(64'h0000_0002_0000_0010);
    set_mtimecmp64(64'h0000_0001_FFFF_FFFF);
    check_irqs(1'b0, 1'b1, "64b compare: hi greater, lo less -> mtip=1");

    // 4b. High-word dominance reverse (mtime_hi < mtimecmp_hi, mtime_lo > mtimecmp_lo) -> mtip = 0
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    set_mtime64(64'h0000_0001_FFFF_0000);
    set_mtimecmp64(64'h0000_0002_0000_0000);
    check_irqs(1'b0, 1'b0, "64b compare: hi less, lo greater -> mtip=0");

    // 4c. Unsigned MSB=1 check (0x8000_0000_0000_0010 >= 0x7FFF_FFFF_FFFF_FFFF) -> mtip = 1
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    set_mtime64(64'h8000_0000_0000_0010);
    set_mtimecmp64(64'h7FFF_FFFF_FFFF_FFFF);
    check_irqs(1'b0, 1'b1, "64b compare: unsigned MSB=1 > MSB=0 -> mtip=1");

    // 4d. Tick across threshold (mtime < mtimecmp -> waits -> mtime >= mtimecmp)
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    set_mtime64(64'h0000_0000_0000_1000);
    set_mtimecmp64(64'h0000_0000_0000_10C0);
    check_irqs(1'b0, 1'b0, "before threshold: mtip=0");
    cycles(220);
    check_irqs(1'b0, 1'b1, "after crossing threshold: mtip=1");

    // 4e. Clear mtip by advancing mtimecmp
    set_mtimecmp64(64'h0000_0000_0001_0000);
    check_irqs(1'b0, 1'b0, "cleared mtip by advancing mtimecmp");

    // 4f. Clear mtip by rewinding mtime below mtimecmp
    set_mtime64(64'h0000_0000_0002_0000);
    check_irqs(1'b0, 1'b1, "re-asserted mtip by advancing mtime");
    set_mtime64(64'h0000_0000_0000_0000);
    check_irqs(1'b0, 1'b0, "cleared mtip by rewinding mtime below mtimecmp");
  endtask

  // ------------------------------------------------------------------ Phase 5
  task phase5_carry_and_rollover();
    logic [31:0] hi, lo;
    bit          saw_max_pulse;
    `uvm_info("CLINT", "=== Phase 5: 32->64-bit carry & 64-bit rollover ===", UVM_LOW)

    // 5a. 32->64-bit carry: 0x0000_0005_FFFF_FFE0 -> 0x0000_0006_0000_00xx
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    set_mtime64(64'h0000_0005_FFFF_FFE0);
    cycles(64);
    rd(CLINT_MTIME_HI, hi);
    rd(CLINT_MTIME_LO, lo);
    check(hi === 32'h0000_0006 && lo < 32'h0000_0200,
          $sformatf("32->64 carry: hi=%08h (exp 00000006) lo=%08h", hi, lo));

    // 5b. Full 64-bit rollover across 64'hFFFF_FFFF_FFFF_FFFF -> 64'h0000_0000_0000_0000
    // With mtimecmp = 64'hFFFF_FFFF_FFFF_FFFF, mtip_o must pulse high for 1 cycle at max
    // and drop back to 0 immediately on rollover.
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    set_mtime64(64'hFFFF_FFFF_FFFF_FFE0);
    saw_max_pulse = 1'b0;
    for (int c = 0; c < 80; c++) begin
      @(posedge vif_irq.clk_i);
      if (vif_irq.irq_mtimer === 1'b1) saw_max_pulse = 1'b1;
    end
    rd(CLINT_MTIME_HI, hi);
    check(saw_max_pulse === 1'b1, "64-bit max boundary: mtip pulsed at mtime == FFFF_FFFF_FFFF_FFFF");
    check(hi === 32'h0 && vif_irq.irq_mtimer === 1'b0,
          $sformatf("64-bit rollover: hi=%08h (exp 0), mtip=%b (exp 0)", hi, vif_irq.irq_mtimer));
  endtask

  // ------------------------------------------------------------------ Phase 6
  task phase6_irq_independence();
    `uvm_info("CLINT", "=== Phase 6: Independent {msip, mtip} 4-state matrix ===", UVM_LOW)

    // (0, 0)
    wr(CLINT_MSIP, 32'h0);
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    check_irqs(1'b0, 1'b0, "matrix (0,0)");

    // (0, 1)
    set_mtimecmp64(64'h0);
    check_irqs(1'b0, 1'b1, "matrix (0,1)");

    // (1, 1)
    wr(CLINT_MSIP, 32'h1);
    check_irqs(1'b1, 1'b1, "matrix (1,1)");

    // (1, 0) -- clearing mtip must not affect msip
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    check_irqs(1'b1, 1'b0, "matrix (1,0)");

    // Back to (1, 1) then clear msip -> (0, 1)
    set_mtimecmp64(64'h0);
    check_irqs(1'b1, 1'b1, "matrix (1,1) again");
    wr(CLINT_MSIP, 32'h0);
    check_irqs(1'b0, 1'b1, "clearing msip preserves mtip");

    // Quiesce back to (0, 0)
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    check_irqs(1'b0, 1'b0, "quiesced to (0,0)");
  endtask

  // ------------------------------------------------------------------ Phase 7
  task phase7_unmapped_offsets();
    logic [31:0] rdata, d;
    bit          err;
    logic [15:0] bad_offs[7] = '{16'h0004, 16'h0008, 16'h3FFC, 16'h4008,
                                 16'hBFF4, 16'hC000, 16'hFFFC};

    `uvm_info("CLINT", "=== Phase 7: Unmapped offsets (R & W) + non-corruption ===", UVM_LOW)

    // Program known state
    set_mtimecmp64(64'hDEAD_BEEF_CAFE_BABE);
    wr(CLINT_MSIP, 32'h1);

    foreach (bad_offs[i]) begin
      logic [31:0] a = CLINT_BASE | {16'h0, bad_offs[i]};
      // Read unmapped
      bus(a, 1'b0, 4'hF, 32'h0, rdata, err);
      check(err === 1'b1 && rdata === 32'h0,
            $sformatf("Unmapped R %08h: err=%b (exp 1) rdata=%08h (exp 0)", a, err, rdata));
      // Write unmapped (obi_driver keeps wdata in req.data on writes, so check err only)
      bus(a, 1'b1, 4'hF, 32'hBAD0_C0DE, rdata, err);
      check(err === 1'b1,
            $sformatf("Unmapped W %08h: err=%b (exp 1)", a, err));
    end

    // Verify mapped registers were NOT corrupted
    rd(CLINT_MSIP, d);
    check(d === 32'h1, $sformatf("MSIP uncorrupted (got %08h)", d));
    rd(CLINT_MTIMECMP_LO, d);
    check(d === 32'hCAFE_BABE, $sformatf("MTIMECMP_LO uncorrupted (got %08h)", d));
    rd(CLINT_MTIMECMP_HI, d);
    check(d === 32'hDEAD_BEEF, $sformatf("MTIMECMP_HI uncorrupted (got %08h)", d));

    // Cleanly quiesce
    wr(CLINT_MSIP, 32'h0);
    set_mtimecmp64(64'hFFFF_FFFF_FFFF_FFFF);
    check_irqs(1'b0, 1'b0, "final quiesce");
  endtask

  // ------------------------------------------------------------------ body
  task body();
    n_checks = 0;
    n_fail   = 0;

    phase1_reset_state();
    phase2_msip();
    phase3_byte_enables_and_toggles();
    phase4_compare_corner_cases();
    phase5_carry_and_rollover();
    phase6_irq_independence();
    phase7_unmapped_offsets();

    `uvm_info("CLINT", $sformatf("Functional coverage: cg_clint_irq=%.1f%%, cg_clint_access=%.1f%%",
                                 cg_clint_irq.get_coverage(), cg_clint_access.get_coverage()), UVM_LOW)
  endtask
endclass

class sentinel_soc_vip_clint_test extends sentinel_soc_vip_base_test;
  `uvm_component_utils(sentinel_soc_vip_clint_test)

  virtual irq_mon_if vif_irq;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual irq_mon_if)::get(this, "", "vif_irq", vif_irq))
      `uvm_fatal("CLINT", "vif_irq not found in config_db")
  endfunction

  task run_phase(uvm_phase phase);
    soc_clint_seq seq;
    phase.raise_objection(this);

    wait (vif_obi.rst_ni === 1'b1);
    repeat (10) @(posedge vif_obi.clk_i);

    `uvm_info("CLINT", "--- Starting dedicated CLINT verification test ---", UVM_LOW)
    seq = soc_clint_seq::type_id::create("seq");
    seq.vif_irq = vif_irq;
    seq.start(cpu_agent.sequencer);

    if (seq.n_fail == 0)
      `uvm_info("CLINT", $sformatf(">>> CLINT TEST PASSED: %0d checks <<<", seq.n_checks), UVM_LOW)
    else
      `uvm_error("CLINT", $sformatf(">>> CLINT TEST FAILED: %0d of %0d checks <<<", seq.n_fail, seq.n_checks))

    repeat (20) @(posedge vif_obi.clk_i);
    phase.drop_objection(this);
  endtask
endclass
