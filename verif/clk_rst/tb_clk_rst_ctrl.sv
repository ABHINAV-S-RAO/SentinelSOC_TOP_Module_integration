// =============================================================================
// Unit testbench: soc_clk_rst_ctrl + soc_clk_gate  (PHASE 1: clock gating)
//
// Self-checking, plain SystemVerilog (no UVM). Prints "TB_CLK_RST: PASS" /
// "FAIL" and calls $finish. Each tb_unit instance is one DUT configuration;
// the top runs a sweep over CRYPTO_CLK_DIV.
//
// Checks:
//   T1 reset values / reset-status reads            T6 test_en forces clocks on
//   T2 QSPI gate via APB (+ no edges, en_o, readback) T7 APB error responses
//   T3 crypto divide ratio + crypto_ce_o alignment   T8 clk_sys passthrough
//   T4 LOCK_CRYPTO_ON_BOOT (boot_done forces off, sw cannot re-enable,
//      reset re-enables)                             Always-on checkers:
//   T5 ndmreset path (sys reset re-enables clocks,     - high-pulse width == half period
//      sets last_rst_was_ndm)                          - crypto_ce_o <-> clk_crypto edge
//                                                      - no X on outputs
// =============================================================================
`timescale 1ns/1ps

module tb_unit #(
  parameter int unsigned DIV  = 2,
  parameter bit          LOCK = 1'b1
) (
  output logic done,
  output int   errors
);
  localparam time PERIOD = 10ns;
  localparam time HALF   = PERIOD / 2;

  // ---------------------------------------------------------------- DUT I/O
  logic clk = 0, rst_ni = 0, ndmreset = 0, boot_done = 0, test_en = 0;
  logic sys_rst_n;
  assign sys_rst_n = rst_ni & ~ndmreset;      // same as final_soc_top

  logic [11:0] paddr = '0;
  logic [31:0] pwdata = '0;
  logic        pwrite = 0, psel = 0, penable = 0;
  logic [31:0] prdata;
  logic        pready, pslverr;

  logic clk_sys, clk_qspi, clk_crypto, crypto_ce, qspi_en, crypto_en;
  logic por_rst_n, rst_ic_n, rst_mem_n, rst_cry_n, rst_per_n, rst_cpu_n;

  soc_clk_rst_ctrl #(
    .CRYPTO_CLK_DIV      ( DIV   ),
    .WAIT_OSC_CYCLES     ( 4     ),
    .RST_STAGE_DELAY     ( 4     ),
    .LOCK_CRYPTO_ON_BOOT ( LOCK  ),
    .STAGGERED_RST       ( 1'b0  )
  ) dut (
    .clk_i(clk), .rst_ni(rst_ni), .sys_rst_ni(sys_rst_n),
    .ndmreset_i(ndmreset), .boot_done_i(boot_done), .test_en_i(test_en),
    .paddr_i(paddr), .pwdata_i(pwdata), .pwrite_i(pwrite), .psel_i(psel),
    .penable_i(penable), .prdata_o(prdata), .pready_o(pready), .pslverr_o(pslverr),
    .clk_sys_o(clk_sys), .clk_qspi_o(clk_qspi), .clk_crypto_o(clk_crypto),
    .crypto_ce_o(crypto_ce), .clk_qspi_en_o(qspi_en), .clk_crypto_en_o(crypto_en),
    .por_rst_no(por_rst_n), .rst_interconnect_no(rst_ic_n), .rst_mem_dift_no(rst_mem_n),
    .rst_crypto_no(rst_cry_n), .rst_periph_no(rst_per_n), .rst_cpu_no(rst_cpu_n)
  );

  always #(HALF) clk = ~clk;

  // ------------------------------------------------------------ bookkeeping
  initial errors = 0;
  initial done   = 0;

  task automatic fail(string msg);
    errors++;
    $display("[%0t] ERROR (DIV=%0d LOCK=%0d): %s", $time, DIV, LOCK, msg);
  endtask

  task automatic check(bit cond, string msg);
    if (!cond) fail(msg);
  endtask

  // ------------------------------------------------------ functional coverage
  typedef enum int {
    SC_GATE_QSPI, SC_GATE_CRYPTO, SC_GATE_BOTH, SC_UNGATE_ALL,
    SC_BOOTDONE_RUNNING, SC_BOOTDONE_CRYPTO_GATED,
    SC_LOCKED_WR_CRYPTO_EN, SC_LOCKED_WR_CRYPTO_DIS, SC_LOCKED_WR_QSPI,
    SC_NDM_RUNNING, SC_NDM_GATED, SC_NDM_BOOTDONE,
    SC_TESTEN_GATED, SC_TESTEN_NDM, SC_POR_MIDRUN, SC_POR_GATED,
    SC_ERR_RO_WRITE, SC_ERR_UNMAPPED_RD, SC_ERR_UNMAPPED_WR,
    SC_RANDOM_TOGGLE
  } scn_e;

  // Directed scenarios, sampled explicitly from the test
  covergroup cg_scn with function sample(scn_e s);
    option.per_instance = 1;
    option.name = "scenarios";
    cp_scn: coverpoint s;
  endgroup

  // Every APB access: address class x direction, and the error response
  covergroup cg_apb with function sample(logic [11:0] a, bit w, bit e);
    option.per_instance = 1;
    option.name = "apb_access";
    cp_addr: coverpoint a {
      bins clk_en      = {12'h000};
      bins rst_status  = {12'h004};
      bins unmap_near  = {[12'h008:12'h0FF]};
      bins unmap_far   = {[12'h100:12'hFFF]};
    }
    cp_wr:   coverpoint w { bins rd = {0}; bins wr = {1}; }
    cp_err:  coverpoint e { bins ok = {0}; bins err = {1}; }
    x_addr_wr: cross cp_addr, cp_wr;
    // legal combos only: clk_en never errors; rst_status errors on write only;
    // unmapped always errors
    x_resp: cross cp_addr, cp_wr, cp_err {
      ignore_bins clken_err   = binsof(cp_addr.clk_en)     && binsof(cp_err.err);
      ignore_bins rst_rd_err  = binsof(cp_addr.rst_status) && binsof(cp_wr.rd) && binsof(cp_err.err);
      ignore_bins rst_wr_ok   = binsof(cp_addr.rst_status) && binsof(cp_wr.wr) && binsof(cp_err.ok);
      ignore_bins unmap_ok    = (binsof(cp_addr.unmap_near) || binsof(cp_addr.unmap_far)) && binsof(cp_err.ok);
    }
  endgroup

  // Every CLK_EN write: the 4 data combos x boot_done (lock state)
  covergroup cg_clken_wr with function sample(logic [1:0] d, bit bd);
    option.per_instance = 1;
    option.name = "clk_en_write";
    cp_d:  coverpoint d  { bins qspi_off_cry_off = {2'b00}; bins cry_on_only = {2'b01};
                           bins qspi_on_only = {2'b10};     bins both_on = {2'b11}; }
    cp_bd: coverpoint bd { bins pre_boot = {0}; bins post_boot = {1}; }
    x_wr: cross cp_d, cp_bd;
  endgroup

  // Steady-state view, sampled every clk edge
  covergroup cg_state @(posedge clk);
    option.per_instance = 1;
    option.name = "state";
    cp_q:  coverpoint qspi_en   { bins off = {0}; bins on = {1}; }
    cp_c:  coverpoint crypto_en { bins off = {0}; bins on = {1}; }
    cp_bd: coverpoint boot_done { bins pre = {0}; bins post = {1}; }
    cp_te: coverpoint test_en   { bins func = {0}; bins scan = {1}; }
    cp_nd: coverpoint ndmreset  { bins idle = {0}; bins active = {1}; }
    x_en: cross cp_q, cp_c, cp_bd {
      // with the lock, crypto cannot be on after boot_done
      ignore_bins locked_on = binsof(cp_c.on) && binsof(cp_bd.post);
    }
    x_te: cross cp_te, cp_q, cp_c;
    x_nd: cross cp_nd, cp_q, cp_c;
  endgroup

  cg_scn      scn_cg = new();
  cg_apb      apb_cg = new();
  cg_clken_wr wr_cg  = new();
  cg_state    st_cg  = new();

  // ------------------------------------------------------------ APB driver
  task automatic apb_xfer(input logic [11:0] a, input logic w, input logic [31:0] d,
                          output logic [31:0] rd, output logic err);
    @(negedge clk);
    paddr = a; pwrite = w; pwdata = d; psel = 1; penable = 0;
    @(negedge clk);
    penable = 1;
    @(posedge clk);                       // access phase completes at this edge
    #1;
    rd  = prdata;
    err = pslverr;
    check(pready === 1'b1, "pready must be 1");
    apb_cg.sample(a, w, err);
    if (a == 12'h000 && w) wr_cg.sample(d[1:0], boot_done);
    @(negedge clk);
    psel = 0; penable = 0; pwrite = 0;
  endtask

  task automatic apb_wr(input logic [11:0] a, input logic [31:0] d, output logic err);
    logic [31:0] dummy;
    apb_xfer(a, 1'b1, d, dummy, err);
  endtask

  task automatic apb_rd(input logic [11:0] a, output logic [31:0] rd, output logic err);
    apb_xfer(a, 1'b0, '0, rd, err);
  endtask

  // ------------------------------------------------------- always-on checks
  int cry_edges = 0, qspi_edges = 0, sys_edges = 0;
  always @(posedge clk_crypto) cry_edges++;
  always @(posedge clk_qspi)   qspi_edges++;
  always @(posedge clk_sys)    sys_edges++;

  // Clock high-pulse width must always be a full half period (glitch-free ICG)
  time t_rise_q, t_rise_c;
  always @(posedge clk_qspi)   t_rise_q = $time;
  always @(negedge clk_qspi)   if ($time - t_rise_q != HALF)
    fail($sformatf("clk_qspi glitch/short pulse: %0t", $time - t_rise_q));
  always @(posedge clk_crypto) t_rise_c = $time;
  always @(negedge clk_crypto) if ($time - t_rise_c != HALF)
    fail($sformatf("clk_crypto glitch/short pulse: %0t", $time - t_rise_c));

  // crypto_ce_o in cycle k <=> clk_crypto rises at the clk_i edge ending cycle k
  bit ce_check_en = 0;      // disabled while inputs are toggled asynchronously
  bit seen_negedge = 0;
  logic ce_n;
  int   cnt0;
  always @(negedge clk) begin ce_n = crypto_ce; cnt0 = cry_edges; seen_negedge = 1; end
  always @(posedge clk) begin
    #1;
    if (ce_check_en && seen_negedge && (cry_edges - cnt0) != int'(ce_n))
      fail($sformatf("crypto_ce_o (%0b) / clk_crypto edge mismatch", ce_n));
  end

  // No X on outputs once out of reset
  always @(posedge clk) if (rst_ni && done === 1'b0 && $time > 5*PERIOD) begin
    if ($isunknown({clk_qspi, clk_crypto, crypto_ce, qspi_en, crypto_en, prdata, pslverr}))
      fail("X/Z on an output");
  end

  // ------------------------------------------------------------------ test
  logic [31:0] rd;
  logic        err;
  int          c0, c1, s0;

  task automatic count_window(input int cycles, output int q, output int c, output int s);
    int q0, c0_, s0_;
    // Start the window on a clk_i falling edge: if the caller left us exactly
    // at a posedge, the gated clocks (one delta behind clk_i) would otherwise
    // be counted after the snapshot -> N+1 edges.
    @(negedge clk);
    q0 = qspi_edges; c0_ = cry_edges; s0_ = sys_edges;
    repeat (cycles) @(posedge clk);
    #1;
    q = qspi_edges - q0; c = cry_edges - c0_; s = sys_edges - s0_;
  endtask

  initial begin : main
    int q, c, s;
    #(3*PERIOD) rst_ni = 1;
    repeat (4) @(posedge clk);
    ce_check_en = 1;

    // ---- T1: reset values
    apb_rd(12'h000, rd, err);
    check(!err && rd === 32'h3, $sformatf("T1 CLK_EN reset value, got %h", rd));
    apb_rd(12'h004, rd, err);
    check(!err && rd === 32'h3E, $sformatf("T1 RST_STATUS after POR (phase 1: all released, ndm=0), got %h", rd));
    check(qspi_en && crypto_en, "T1 enables high after reset");

    // ---- T8 / T3 baseline: all running
    count_window(40*DIV, q, c, s);
    check(s == 40*DIV, $sformatf("T8 clk_sys edges %0d", s));
    check(q == 40*DIV, $sformatf("T2 qspi edges %0d while enabled", q));
    check(c == 40,     $sformatf("T3 crypto edges %0d, expected 40 (DIV=%0d)", c, DIV));

    // ---- T2: gate QSPI
    apb_wr(12'h000, 32'h1, err);                 // crypto on, qspi off
    check(!err, "T2 write ok");
    scn_cg.sample(SC_GATE_QSPI);
    apb_rd(12'h000, rd, err);
    check(rd === 32'h1, $sformatf("T2 readback after qspi off: %h", rd));
    check(!qspi_en && crypto_en, "T2 en outputs");
    count_window(20*DIV, q, c, s);
    check(q == 0, $sformatf("T2 clk_qspi edges %0d while gated", q));
    check(c == 20, $sformatf("T2 crypto unaffected, edges %0d", c));
    apb_wr(12'h000, 32'h3, err);
    count_window(20*DIV, q, c, s);
    check(q == 20*DIV, $sformatf("T2 clk_qspi resumes, edges %0d", q));

    // ---- T3: gate crypto (boot_done = 0)
    apb_wr(12'h000, 32'h2, err);                 // crypto off, qspi on
    apb_rd(12'h000, rd, err);
    check(rd === 32'h2, $sformatf("T3 readback after crypto off: %h", rd));
    count_window(20*DIV, q, c, s);
    check(c == 0, $sformatf("T3 clk_crypto edges %0d while gated", c));
    scn_cg.sample(SC_GATE_CRYPTO);
    check(crypto_ce === 1'b0, "T3 crypto_ce low while gated");
    apb_wr(12'h000, 32'h3, err);
    count_window(20*DIV, q, c, s);
    check(c == 20, $sformatf("T3 clk_crypto resumes, edges %0d", c));

    // ---- T4: boot_done lock
    @(posedge clk); #1; boot_done = 1;
    scn_cg.sample(SC_BOOTDONE_RUNNING);
    @(posedge clk); #1;
    if (LOCK) begin
      check(!crypto_en, "T4 crypto forced off by boot_done");
      count_window(10*DIV, q, c, s);
      check(c == 0, $sformatf("T4 clk_crypto edges %0d after boot_done", c));
      apb_rd(12'h000, rd, err);
      check(rd === 32'h2, $sformatf("T4 CLK_EN reads effective crypto=0, got %h", rd));
      scn_cg.sample(SC_LOCKED_WR_CRYPTO_EN);
      apb_wr(12'h000, 32'h3, err);               // try to re-enable crypto
      apb_wr(12'h000, 32'h0, err);               // try to disable crypto too
      scn_cg.sample(SC_LOCKED_WR_CRYPTO_DIS);
      count_window(10*DIV, q, c, s);
      check(c == 0, "T4 software must not re-enable crypto after boot_done");
      scn_cg.sample(SC_LOCKED_WR_QSPI);
      apb_wr(12'h000, 32'h1, err);               // qspi still controllable
      count_window(10*DIV, q, c, s);
      check(q == 0, "T4 qspi still gateable after boot_done");
      apb_wr(12'h000, 32'h3, err);
    end else begin
      check(crypto_en, "T4 (no lock) crypto stays on");
    end
    // clearing boot_done via system reset re-enables everything
    scn_cg.sample(SC_NDM_BOOTDONE);
    @(posedge clk); #1; ndmreset = 1;
    repeat (3) @(posedge clk);
    @(posedge clk); #1; boot_done = 0; ndmreset = 0;
    repeat (3) @(posedge clk);
    check(crypto_en && qspi_en, "T5 ndmreset re-enables clocks");
    count_window(10*DIV, q, c, s);
    check(c == 10, $sformatf("T4/T5 crypto runs again after reset, edges %0d", c));
    apb_rd(12'h004, rd, err);
    check(rd[0] === 1'b1, "T5 last_rst_was_ndm set after ndmreset");

    // ---- T5: gated state is cleared by ndmreset
    apb_wr(12'h000, 32'h0, err);                 // both off
    count_window(10*DIV, q, c, s);
    check(q == 0 && c == 0, "T5 both gated");
    scn_cg.sample(SC_GATE_BOTH);
    scn_cg.sample(SC_NDM_GATED);
    @(posedge clk); #1; ndmreset = 1;
    repeat (2) @(posedge clk);
    @(posedge clk); #1; ndmreset = 0;
    repeat (2) @(posedge clk);
    apb_rd(12'h000, rd, err);
    check(rd === 32'h3, $sformatf("T5 CLK_EN restored by ndmreset, got %h", rd));

    // ---- T7: error responses
    apb_wr(12'h004, 32'hFFFF_FFFF, err);
    check(err, "T7 write to RST_STATUS must error");
    scn_cg.sample(SC_ERR_RO_WRITE);
    apb_rd(12'h004, rd, err);
    check(rd[5:1] === 5'b11111, "T7 RST_STATUS unchanged by write");
    apb_rd(12'h008, rd, err);
    check(err, "T7 unmapped read must error");
    scn_cg.sample(SC_ERR_UNMAPPED_RD);
    apb_wr(12'h100, 32'h1, err);
    check(err, "T7 unmapped write must error");
    scn_cg.sample(SC_ERR_UNMAPPED_WR);
    apb_rd(12'h000, rd, err);
    check(rd === 32'h3, "T7 CLK_EN untouched by errors");

    // ---- T6: test_en forces clocks on even when disabled
    apb_wr(12'h000, 32'h0, err);
    ce_check_en = 0;
    @(posedge clk); #1; test_en = 1;
    count_window(10*DIV, q, c, s);
    check(q == 10*DIV, $sformatf("T6 qspi clock forced on in test mode, edges %0d", q));
    scn_cg.sample(SC_TESTEN_GATED);
    check(c >= 1, "T6 crypto clock forced on in test mode");
    test_en = 0;
    apb_wr(12'h000, 32'h3, err);

    // ---- asynchronous toggling of test_en / boot_done at random phases:
    //      the ICG must never produce a short pulse (checker is always on)
    apb_wr(12'h000, 32'h0, err);
    repeat (200) begin
      #($urandom_range(1, 17) * 1ns);
      test_en   = ~test_en;
      boot_done = $urandom_range(0, 1);
    end
    @(negedge clk);
    test_en = 0; boot_done = 0;
    apb_wr(12'h000, 32'h3, err);
    repeat (6) @(posedge clk);
    ce_check_en = 1;
    count_window(10*DIV, q, c, s);
    check(c == 10 && q == 10*DIV,
          $sformatf("recovered after random toggling: crypto edges %0d (exp 10), qspi edges %0d (exp %0d)",
                    c, q, 10*DIV));

    scn_cg.sample(SC_RANDOM_TOGGLE);

    // ---- T9: toggle every APB address bit (walking ones, all unmapped)
    for (int i = 3; i < 12; i++) begin
      apb_rd(12'(1 << i), rd, err);
      check(err, $sformatf("T9 read of unmapped offset 0x%0h must error", 12'(1 << i)));
    end
    apb_wr(12'hFFC, 32'h0, err);
    check(err, "T9 write of unmapped offset 0xFFC must error");

    // ---- T10: toggle every write-data bit; only bits [1:0] are decoded
    for (int i = 0; i < 32; i++) begin
      apb_wr(12'h000, 32'h1 << i, err);
      check(!err, "T10 CLK_EN write must not error");
      apb_rd(12'h000, rd, err);
      check(rd === {30'h0, (i == 1), (i == 0)},
            $sformatf("T10 walking-one bit %0d: CLK_EN=%h", i, rd));
    end
    apb_wr(12'h000, 32'hFFFF_FFFF, err);
    apb_rd(12'h000, rd, err);
    check(rd === 32'h3, "T10 all-ones write -> 0x3 (upper bits ignored)");
    apb_wr(12'h000, 32'hFFFF_FFFC, err);
    apb_rd(12'h000, rd, err);
    check(rd === 32'h0, "T10 0xFFFFFFFC -> both gated");
    apb_wr(12'h000, 32'h3, err);

    // ---- T11: test_en must override a debugger reset (rst outputs follow rst_ni)
    ce_check_en = 0;            // test_en forces the ICGs on regardless of crypto_ce_o
    @(posedge clk); #1; test_en = 1; ndmreset = 1;
    scn_cg.sample(SC_TESTEN_NDM);
    repeat (3) @(posedge clk);
    #1;
    check(rst_ic_n === 1'b1 && rst_mem_n === 1'b1 && rst_cry_n === 1'b1 &&
          rst_per_n === 1'b1 && rst_cpu_n === 1'b1,
          "T11 test_en bypass: resets must follow rst_ni during ndmreset");
    @(posedge clk); #1; ndmreset = 0; test_en = 0;
    repeat (4) @(posedge clk);
    ce_check_en = 1;

    // ---- T12: cold POR re-asserted mid-run (async assert, clears everything)
    apb_wr(12'h000, 32'h0, err);                 // gate both first
    scn_cg.sample(SC_POR_GATED);
    scn_cg.sample(SC_POR_MIDRUN);
    ce_check_en = 0;
    @(posedge clk); #1; rst_ni = 0;
    #1;
    check(!rst_ic_n && !rst_cpu_n && !por_rst_n, "T12 resets assert asynchronously on rst_ni");
    check(qspi_en && crypto_en, "T12 CLK_EN re-enabled asynchronously by POR");
    repeat (3) @(posedge clk);
    @(posedge clk); #1; rst_ni = 1;
    repeat (6) @(posedge clk);
    ce_check_en = 1;
    apb_rd(12'h000, rd, err);
    check(rd === 32'h3, "T12 CLK_EN reset value after POR");
    apb_rd(12'h004, rd, err);
    check(rd[0] === 1'b0, "T12 last_rst_was_ndm cleared by POR");
    count_window(10*DIV, q, c, s);
    check(c == 10 && q == 10*DIV, "T12 clocks run after POR");

    repeat (5) @(posedge clk);
    $display("[FCOV DIV=%0d LOCK=%0d] scenarios=%0.1f%% apb=%0.1f%% clk_en_wr=%0.1f%% state=%0.1f%%",
             DIV, LOCK, scn_cg.get_inst_coverage(), apb_cg.get_inst_coverage(),
             wr_cg.get_inst_coverage(), st_cg.get_inst_coverage());
    done = 1;
  end
endmodule

// -----------------------------------------------------------------------------
// Staggered reset sequencer (STAGGERED_RST = 1), exercised standalone. This is
// the controller block only; it is NOT yet wired into final_soc_top (phase 2).
// -----------------------------------------------------------------------------
module tb_stag #(
  parameter int unsigned WAIT  = 4,
  parameter int unsigned STAGE = 4
) (
  output logic done,
  output int   errors
);
  localparam time PERIOD = 10ns;
  localparam time HALF   = PERIOD / 2;

  logic clk = 0, rst_ni = 0, ndmreset = 0, boot_done = 0, test_en = 0;
  logic [11:0] paddr = '0;
  logic [31:0] pwdata = '0;
  logic        pwrite = 0, psel = 0, penable = 0;
  logic [31:0] prdata;
  logic        pready, pslverr;
  logic clk_sys, clk_qspi, clk_crypto, crypto_ce, qspi_en, crypto_en;
  logic por_rst_n, rst_ic_n, rst_mem_n, rst_cry_n, rst_per_n, rst_cpu_n;

  soc_clk_rst_ctrl #(
    .CRYPTO_CLK_DIV(2), .WAIT_OSC_CYCLES(WAIT), .RST_STAGE_DELAY(STAGE),
    .LOCK_CRYPTO_ON_BOOT(1'b1), .STAGGERED_RST(1'b1)
  ) dut (
    .clk_i(clk), .rst_ni(rst_ni), .sys_rst_ni(1'b1),   // ignored in phase 2
    .ndmreset_i(ndmreset), .boot_done_i(boot_done), .test_en_i(test_en),
    .paddr_i(paddr), .pwdata_i(pwdata), .pwrite_i(pwrite), .psel_i(psel),
    .penable_i(penable), .prdata_o(prdata), .pready_o(pready), .pslverr_o(pslverr),
    .clk_sys_o(clk_sys), .clk_qspi_o(clk_qspi), .clk_crypto_o(clk_crypto),
    .crypto_ce_o(crypto_ce), .clk_qspi_en_o(qspi_en), .clk_crypto_en_o(crypto_en),
    .por_rst_no(por_rst_n), .rst_interconnect_no(rst_ic_n), .rst_mem_dift_no(rst_mem_n),
    .rst_crypto_no(rst_cry_n), .rst_periph_no(rst_per_n), .rst_cpu_no(rst_cpu_n)
  );

  always #(HALF) clk = ~clk;

  initial begin errors = 0; done = 0; end
  task automatic fail(string msg);
    errors++;
    $display("[%0t] ERROR (STAG WAIT=%0d STAGE=%0d): %s", $time, WAIT, STAGE, msg);
  endtask
  task automatic check(bit cond, string msg);
    if (!cond) fail(msg);
  endtask

  task automatic apb_rd(input logic [11:0] a, output logic [31:0] rd);
    @(negedge clk);
    paddr = a; pwrite = 0; psel = 1; penable = 0;
    @(negedge clk);
    penable = 1;
    @(posedge clk); #1;
    rd = prdata;
    @(negedge clk);
    psel = 0; penable = 0;
  endtask
  task automatic apb_wr(input logic [11:0] a, input logic [31:0] d);
    @(negedge clk);
    paddr = a; pwrite = 1; pwdata = d; psel = 1; penable = 0;
    @(negedge clk);
    penable = 1;
    @(posedge clk); #1;
    @(negedge clk);
    psel = 0; penable = 0; pwrite = 0;
  endtask

  // release timestamps (ns)
  time t_por, t_ic, t_mem, t_cry, t_per, t_cpu;
  always @(posedge por_rst_n) t_por = $time;
  always @(posedge rst_ic_n)  t_ic  = $time;
  always @(posedge rst_mem_n) t_mem = $time;
  always @(posedge rst_cry_n) t_cry = $time;
  always @(posedge rst_per_n) t_per = $time;
  always @(posedge rst_cpu_n) t_cpu = $time;

  task automatic wait_run();
    repeat (400) begin
      @(posedge clk);
      if (rst_cpu_n === 1'b1) break;
    end
    #1;
    check(rst_cpu_n === 1'b1, "sequence never reached CPU release");
  endtask

  task automatic check_order(string tag);
    check(t_ic  <= t_mem && t_mem <= t_cry && t_cry <= t_per && t_per <= t_cpu,
          {tag, ": reset release order interconnect->mem->crypto->periph->cpu"});
    check(t_mem - t_ic  == STAGE*PERIOD, $sformatf("%s: ic->mem spacing %0t", tag, t_mem - t_ic));
    check(t_cry - t_mem == STAGE*PERIOD, $sformatf("%s: mem->crypto spacing %0t", tag, t_cry - t_mem));
    check(t_per - t_cry == STAGE*PERIOD, $sformatf("%s: crypto->periph spacing %0t", tag, t_per - t_cry));
    check(t_cpu - t_per == STAGE*PERIOD, $sformatf("%s: periph->cpu spacing %0t", tag, t_cpu - t_per));
  endtask

  logic [31:0] rd;

  initial begin : main
    // ---- during POR everything is held in reset
    #(3*PERIOD);
    check(!por_rst_n && !rst_ic_n && !rst_mem_n && !rst_cry_n && !rst_per_n && !rst_cpu_n,
          "all resets low during POR");

    // ---- cold POR release
    @(posedge clk); #1; rst_ni = 1;
    wait_run();
    check(t_por > 0, "por_rst_no released");
    check(t_ic > t_por && t_ic - t_por >= WAIT*PERIOD,
          $sformatf("oscillator wait honoured (ic-por = %0t)", t_ic - t_por));
    check_order("POR");
    apb_rd(12'h004, rd);
    check(rd === 32'h3E, $sformatf("RST_STATUS running, ndm=0: %h", rd));
    apb_rd(12'h000, rd);
    check(rd === 32'h3, $sformatf("CLK_EN reset value: %h", rd));

    // ---- ndmreset: resets assert (sync), oscillator wait skipped
    apb_wr(12'h000, 32'h0);                       // gate both; ndmreset must restore
    @(posedge clk); #1; ndmreset = 1;
    @(posedge clk); #1;
    check(!rst_ic_n && !rst_mem_n && !rst_cry_n && !rst_per_n && !rst_cpu_n,
          "ndmreset asserts all five resets within one cycle");
    check(por_rst_n === 1'b1, "ndmreset must not touch por_rst_no");
    repeat (2) @(posedge clk);
    @(posedge clk); #1; ndmreset = 0;
    begin
      time t_rel;
      t_rel = $time;     // (a declaration initialiser would only run at time 0)
      wait_run();
      check_order("NDM");
      check(t_ic - t_rel <= PERIOD, $sformatf("ndm: first release right away (%0t)", t_ic - t_rel));
    end
    apb_rd(12'h004, rd);
    check(rd === 32'h3F, $sformatf("RST_STATUS after ndm: %h (expect 0x3F)", rd));
    apb_rd(12'h000, rd);
    check(rd === 32'h3, $sformatf("CLK_EN restored by ndmreset: %h", rd));

    // ---- ndmreset in the middle of the release sequence restarts it
    @(posedge clk); #1; ndmreset = 1;
    @(posedge clk); #1; ndmreset = 0;
    repeat (STAGE + 1) @(posedge clk);
    @(posedge clk); #1; ndmreset = 1;            // interrupt part-way
    @(posedge clk); #1;
    check(!rst_mem_n && !rst_cpu_n, "mid-sequence ndmreset re-asserts released stages");
    @(posedge clk); #1; ndmreset = 0;
    wait_run();
    check_order("NDM-mid");

    // ---- boot_done lock still works in this configuration
    boot_done = 1;
    repeat (3) @(posedge clk);
    #1;
    check(!crypto_en, "boot_done forces crypto clock off");
    boot_done = 0;
    repeat (2) @(posedge clk);
    #1;
    check(crypto_en, "boot_done cleared -> crypto clock back on");

    // ---- test_en: every reset output follows rst_ni
    @(posedge clk); #1; test_en = 1; ndmreset = 1;
    repeat (2) @(posedge clk);
    #1;
    check(por_rst_n && rst_ic_n && rst_mem_n && rst_cry_n && rst_per_n && rst_cpu_n,
          "test_en bypass: resets follow rst_ni");
    rst_ni = 0;
    #1;
    check(!por_rst_n && !rst_ic_n && !rst_cpu_n, "test_en bypass: rst_ni low -> resets low");
    rst_ni = 1;
    test_en = 0; ndmreset = 0;
    wait_run();

    // ---- async POR re-assert mid-run
    @(posedge clk); #1; rst_ni = 0;
    #1;
    check(!por_rst_n && !rst_ic_n && !rst_mem_n && !rst_cry_n && !rst_per_n && !rst_cpu_n,
          "POR asserts all resets asynchronously");
    repeat (3) @(posedge clk);
    @(posedge clk); #1; rst_ni = 1;
    wait_run();
    check_order("POR2");
    apb_rd(12'h004, rd);
    check(rd === 32'h3E, $sformatf("last_rst_was_ndm cleared by POR: %h", rd));

    // ---- APB: RST_STATUS write error + unmapped
    @(negedge clk);
    paddr = 12'h004; pwrite = 1; psel = 1; penable = 0;
    @(negedge clk); penable = 1;
    @(posedge clk); #1;
    check(pslverr === 1'b1, "RST_STATUS write must error");
    @(negedge clk); psel = 0; penable = 0; pwrite = 0;

    repeat (5) @(posedge clk);
    done = 1;
  end
endmodule

// -----------------------------------------------------------------------------
module tb_clk_rst_ctrl;
  localparam int N = 8;
  logic done [N];
  int   errs [N];

  tb_unit #(.DIV(1), .LOCK(1)) u0 (.done(done[0]), .errors(errs[0]));
  tb_unit #(.DIV(2), .LOCK(1)) u1 (.done(done[1]), .errors(errs[1]));
  tb_unit #(.DIV(3), .LOCK(1)) u2 (.done(done[2]), .errors(errs[2]));
  tb_unit #(.DIV(4), .LOCK(1)) u3 (.done(done[3]), .errors(errs[3]));
  tb_unit #(.DIV(2), .LOCK(0)) u4 (.done(done[4]), .errors(errs[4]));

  // staggered reset sequencer: default, minimal (<=1 branches), odd values
  tb_stag #(.WAIT(4), .STAGE(4)) s0 (.done(done[5]), .errors(errs[5]));
  tb_stag #(.WAIT(1), .STAGE(1)) s1 (.done(done[6]), .errors(errs[6]));
  tb_stag #(.WAIT(8), .STAGE(3)) s2 (.done(done[7]), .errors(errs[7]));

  initial begin
    int total;
    wait (done[0] && done[1] && done[2] && done[3] && done[4] &&
          done[5] && done[6] && done[7]);
    total = 0;
    foreach (errs[i]) total += errs[i];
    if (total == 0) $display("TB_CLK_RST: PASS");
    else            $display("TB_CLK_RST: FAIL (%0d errors)", total);
    $finish;
  end

  initial begin
    #3ms;
    $display("TB_CLK_RST: FAIL (timeout)");
    $finish;
  end
endmodule
