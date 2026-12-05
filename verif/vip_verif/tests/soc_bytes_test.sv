// =============================================================================
// soc_bytes_test.sv -- byte / halfword accesses (checklist 6.6), no-core mode.
//
//   make test T=sentinel_soc_vip_bytes_test        (from verif/vip_verif)
//
// The UVM CPU agent issues partial-word accesses the way Ibex does: a word
// address plus byte enables (be), with data on the enabled byte lanes and
// junk on the others (Ibex rotates the store data, it does not zero lanes).
//
//   1. DSRAM and ISRAM: every be pattern 0001..1111. Only enabled bytes
//      change, junk lanes are ignored, a partial read returns the whole word
//      (Ibex picks the bytes), neighbouring words are untouched. Plus byte-by-
//      byte and halfword assembly and the 0110 halfword Ibex issues for an
//      offset-1 sh.
//   2. CLINT honours be (mtimecmp per byte; msip only takes be[0]).
//   3. Blocks that IGNORE be -- the expected behaviour, not a failure:
//        APB peripherals: PULP APB3 IPs have no PSTRB input, so any write
//          stores the whole PWDATA word (obi_to_apb still drives PSTRB).
//        PLIC: plic_regmap takes wdata and ignores wstrb.
//      Firmware must use word (sw) stores on these registers; byte and
//      halfword LOADS from them work (the whole word comes back).
//   4. CTRL0 lock only reacts when be[0] is set (be=1110 must not lock).
// A covergroup checks every be pattern was read and written on both RAMs.
// PASS = 0 failed checks and the covergroup at 100 %.
// =============================================================================

class soc_bytes_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_bytes_seq)

  int n_checks;
  int n_fail;

  localparam logic [31:0] DSRAM_T   = 32'h0002_0400;   // test area in DSRAM
  localparam logic [31:0] ISRAM_T   = 32'h0001_1000;   // test area in ISRAM (8 KB)
  localparam logic [31:0] CLINT_MSIP = 32'h0200_0000;
  localparam logic [31:0] CLINT_CMP  = 32'h0200_4000;  // mtimecmp low word
  localparam logic [31:0] TIMER1_CMP = 32'h1050_1018;  // APB, plain 32-bit RW
  localparam logic [31:0] PLIC_PRIO2 = 32'h0C00_0008;
  localparam logic [31:0] CTRL0      = 32'h0003_0000;
  localparam logic [31:0] INIT = 32'h8877_6655;
  localparam logic [31:0] DATA = 32'hA1B2_C3D4;

  // every byte-enable pattern, read and written, on both RAMs
  covergroup cg_be with function sample(int ram, bit [3:0] bmask, bit is_wr);
    option.per_instance = 1;
    cp_ram  : coverpoint ram   { bins dsram = {0}; bins isram = {1}; }
    cp_be   : coverpoint bmask { bins lanes[] = {[1:15]}; }
    cp_dir  : coverpoint is_wr { bins rd = {0}; bins wr = {1}; }
    x_all   : cross cp_ram, cp_be, cp_dir;
  endgroup

  function new(string name = "soc_bytes_seq");
    super.new(name);
    cg_be = new();
  endfunction

  // ----------------------------------------------------------------- helpers
  task xfer(logic [31:0] a, bit we, logic [3:0] be, logic [31:0] wd,
            output logic [31:0] rd, output bit err);
    obi_seq_item it;
    it = obi_seq_item::type_id::create("it");
    start_item(it);
    it.addr = a;
    it.we   = we;
    it.be   = be;
    it.data = wd;
    finish_item(it);
    rd  = it.data;
    err = it.err;
    if (a[31:12] == 20'h0_0020)      cg_be.sample(0, be, we);   // DSRAM
    else if (a[31:13] == 19'h0_0008) cg_be.sample(1, be, we);   // ISRAM
  endtask

  function void check(string what, bit ok, string detail);
    n_checks++;
    if (ok) begin
      `uvm_info("BYTES", $sformatf("[PASS] %-46s %s", what, detail), UVM_HIGH)
    end else begin
      n_fail++;
      `uvm_error("BYTES", $sformatf("[FAIL] %-46s %s", what, detail))
    end
  endfunction

  task w(string what, logic [31:0] a, logic [3:0] be, logic [31:0] d);
    logic [31:0] rd;
    bit          err;
    xfer(a, 1'b1, be, d, rd, err);
    check(what, err === 1'b0, $sformatf("W %08h be=%04b <= %08h : err=%b", a, be, d, err));
  endtask

  task r(string what, logic [31:0] a, logic [3:0] be, logic [31:0] exp);
    logic [31:0] rd;
    bit          err;
    xfer(a, 1'b0, be, 32'h0, rd, err);
    check(what, err === 1'b0 && rd === exp,
          $sformatf("R %08h be=%04b => %08h : expected %08h, err=%b", a, be, rd, exp, err));
  endtask

  function logic [31:0] merge(logic [31:0] old, logic [31:0] nw, logic [3:0] be);
    for (int i = 0; i < 4; i++)
      if (be[i]) old[i*8 +: 8] = nw[i*8 +: 8];
    return old;
  endfunction

  // ----------------------------------------------------------------- main
  task body();
    n_checks = 0;
    n_fail   = 0;
    ram_lanes("DSRAM", DSRAM_T);
    ram_lanes("ISRAM", ISRAM_T);
    ram_assembly("DSRAM", DSRAM_T + 32'h80);
    ram_assembly("ISRAM", ISRAM_T + 32'h80);
    clint_be();
    apb_no_strobe();
    plic_no_strobe();
    ctrl_lock_be();
  endtask

  // 1a. every be pattern on a RAM; neighbours untouched
  task ram_lanes(string m, logic [31:0] base);
    logic [31:0] a, exp;
    `uvm_info("BYTES", $sformatf("--- %s: all 15 byte-enable patterns ---", m), UVM_LOW)
    w({m, " neighbour below"}, base,          4'hF, 32'h0BAD_F00D);
    w({m, " neighbour above"}, base + 32'h40, 4'hF, 32'hF00D_0BAD);
    for (int b = 1; b < 16; b++) begin
      a   = base + 4 * b;
      exp = merge(INIT, DATA, b[3:0]);
      w($sformatf("%s be=%04b init", m, b[3:0]),  a, 4'hF, INIT);
      w($sformatf("%s be=%04b write", m, b[3:0]), a, b[3:0], DATA);
      r($sformatf("%s be=%04b word read", m, b[3:0]), a, 4'hF, exp);
      r($sformatf("%s be=%04b partial read", m, b[3:0]), a, b[3:0], exp);
    end
    r({m, " neighbour below untouched"}, base,          4'hF, 32'h0BAD_F00D);
    r({m, " neighbour above untouched"}, base + 32'h40, 4'hF, 32'hF00D_0BAD);
  endtask

  // 1b. build words from bytes and halfwords (junk on the other lanes)
  task ram_assembly(string m, logic [31:0] a);
    `uvm_info("BYTES", $sformatf("--- %s: byte / halfword assembly ---", m), UVM_LOW)
    w({m, " clear"}, a, 4'hF, 32'h0);
    w({m, " sb lane 0"}, a, 4'b0001, 32'hA5A5_A5EF);
    w({m, " sb lane 1"}, a, 4'b0010, 32'hA5A5_BEA5);
    w({m, " sb lane 2"}, a, 4'b0100, 32'hA5AD_A5A5);
    w({m, " sb lane 3"}, a, 4'b1000, 32'hDEA5_A5A5);
    r({m, " 4 bytes = DEADBEEF"}, a, 4'hF, 32'hDEAD_BEEF);
    w({m, " sh low"},  a + 4, 4'b0011, 32'h5A5A_F00D);
    w({m, " sh high"}, a + 4, 4'b1100, 32'hCAFE_5A5A);
    r({m, " 2 halfwords = CAFEF00D"}, a + 4, 4'hF, 32'hCAFE_F00D);
    w({m, " init for offset-1 sh"}, a + 8, 4'hF, 32'h1111_1111);
    w({m, " sh at offset 1 (be=0110)"}, a + 8, 4'b0110, 32'h00BE_EF00);
    r({m, " offset-1 halfword merged"}, a + 8, 4'hF, 32'h11BE_EF11);
  endtask

  // 2. CLINT honours byte enables
  task clint_be();
    `uvm_info("BYTES", "--- CLINT: byte enables honoured ---", UVM_LOW)
    for (int k = 0; k < 7; k++) begin
      logic [3:0] be;
      be = (k == 0) ? 4'b0001 : (k == 1) ? 4'b0010 : (k == 2) ? 4'b0100 : (k == 3) ? 4'b1000 :
           (k == 4) ? 4'b0011 : (k == 5) ? 4'b1100 : 4'b0110;
      w("CLINT mtimecmp lo = FFFFFFFF", CLINT_CMP, 4'hF, 32'hFFFF_FFFF);
      w($sformatf("CLINT mtimecmp lo be=%04b", be), CLINT_CMP, be, 32'h1234_5678);
      r($sformatf("CLINT mtimecmp lo be=%04b merged", be), CLINT_CMP, 4'hF,
        merge(32'hFFFF_FFFF, 32'h1234_5678, be));
    end
    w("CLINT mtimecmp lo restore", CLINT_CMP, 4'hF, 32'hFFFF_FFFF);
    w("CLINT msip, be=1110 (no lane 0)", CLINT_MSIP, 4'b1110, 32'hFFFF_FFFF);
    r("CLINT msip still 0", CLINT_MSIP, 4'hF, 32'h0);
  endtask

  // 3a. APB peripherals store the whole word (no PSTRB in the PULP IPs)
  task apb_no_strobe();
    `uvm_info("BYTES", "--- APB (timer 1 CMP): strobes ignored, whole word written ---", UVM_LOW)
    w("TIMER1 CMP = 11223344", TIMER1_CMP, 4'hF, 32'h1122_3344);
    w("TIMER1 CMP byte write be=0001", TIMER1_CMP, 4'b0001, 32'hAABB_CCDD);
    r("TIMER1 CMP took the whole word", TIMER1_CMP, 4'hF, 32'hAABB_CCDD);
    w("TIMER1 CMP halfword write be=1100", TIMER1_CMP, 4'b1100, 32'h5566_7788);
    r("TIMER1 CMP took the whole word", TIMER1_CMP, 4'hF, 32'h5566_7788);
    for (int k = 0; k < 6; k++) begin
      logic [3:0] be;
      be = (k == 0) ? 4'b0001 : (k == 1) ? 4'b0010 : (k == 2) ? 4'b0100 :
           (k == 3) ? 4'b1000 : (k == 4) ? 4'b0011 : 4'b1100;
      r($sformatf("TIMER1 CMP partial read be=%04b", be), TIMER1_CMP, be, 32'h5566_7788);
    end
    w("TIMER1 CMP restore", TIMER1_CMP, 4'hF, 32'h0);
  endtask

  // 3b. PLIC regmap ignores wstrb
  task plic_no_strobe();
    `uvm_info("BYTES", "--- PLIC: strobes ignored ---", UVM_LOW)
    w("PLIC priority[2] = 3", PLIC_PRIO2, 4'hF, 32'h3);
    r("PLIC priority[2] partial read be=0001", PLIC_PRIO2, 4'b0001, 32'h3);
    w("PLIC priority[2] write be=0010, lane 0 = 0", PLIC_PRIO2, 4'b0010, 32'h0000_0100);
    r("PLIC priority[2] = 0 (wdata[1:0] taken)", PLIC_PRIO2, 4'hF, 32'h0);
    w("PLIC priority[2] write be=1000, lane 0 = 2", PLIC_PRIO2, 4'b1000, 32'h0000_0002);
    r("PLIC priority[2] = 2", PLIC_PRIO2, 4'hF, 32'h2);
    w("PLIC priority[2] restore", PLIC_PRIO2, 4'hF, 32'h0);
  endtask

  // 4. CTRL0 lock needs be[0]; ISRAM must stay writable
  task ctrl_lock_be();
    `uvm_info("BYTES", "--- CTRL0: lock only through lane 0 ---", UVM_LOW)
    w("CTRL0 write 1s, be=1110", CTRL0, 4'b1110, 32'hFFFF_FFFF);
    r("CTRL0 ISRAM lock still 0", CTRL0, 4'hF, 32'h0);
    w("ISRAM clear", ISRAM_T + 32'h100, 4'hF, 32'h0);
    w("ISRAM still writable (sb)", ISRAM_T + 32'h100, 4'b0001, 32'hFFFF_FF5A);
    r("ISRAM byte stored", ISRAM_T + 32'h100, 4'hF, 32'h0000_005A);
  endtask
endclass

class sentinel_soc_vip_bytes_test extends sentinel_soc_vip_base_test;
  `uvm_component_utils(sentinel_soc_vip_bytes_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    soc_bytes_seq seq;
    real          c;
    phase.raise_objection(this);

    wait (vif_obi.rst_ni === 1'b1);
    repeat (5) @(posedge vif_obi.clk_i);

    `uvm_info("BYTES", "--- byte / halfword access test (checklist 6.6) ---", UVM_LOW)
    seq = soc_bytes_seq::type_id::create("seq");
    seq.start(cpu_agent.sequencer);

    c = seq.cg_be.get_inst_coverage();
    `uvm_info("BYTES", $sformatf("byte-enable coverage (2 RAMs x 15 patterns x rd/wr): %0.1f %%", c), UVM_NONE)
    if (c < 100.0)
      `uvm_error("BYTES", "byte-enable coverage below 100 %")

    if (seq.n_fail == 0)
      `uvm_info("BYTES", $sformatf(">>> BYTES TEST PASSED: %0d checks <<<", seq.n_checks), UVM_NONE)
    else
      `uvm_error("BYTES", $sformatf(">>> BYTES TEST FAILED: %0d of %0d checks <<<", seq.n_fail, seq.n_checks))

    repeat (20) @(posedge vif_obi.clk_i);
    phase.drop_objection(this);
  endtask
endclass
