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
    check(crypto_ce === 1'b0, "T3 crypto_ce low while gated");
    apb_wr(12'h000, 32'h3, err);
    count_window(20*DIV, q, c, s);
    check(c == 20, $sformatf("T3 clk_crypto resumes, edges %0d", c));

    // ---- T4: boot_done lock
    @(posedge clk); #1; boot_done = 1;
    @(posedge clk); #1;
    if (LOCK) begin
      check(!crypto_en, "T4 crypto forced off by boot_done");
      count_window(10*DIV, q, c, s);
      check(c == 0, $sformatf("T4 clk_crypto edges %0d after boot_done", c));
      apb_rd(12'h000, rd, err);
      check(rd === 32'h2, $sformatf("T4 CLK_EN reads effective crypto=0, got %h", rd));
      apb_wr(12'h000, 32'h3, err);               // try to re-enable crypto
      count_window(10*DIV, q, c, s);
      check(c == 0, "T4 software must not re-enable crypto after boot_done");
      apb_wr(12'h000, 32'h1, err);               // qspi still controllable
      count_window(10*DIV, q, c, s);
      check(q == 0, "T4 qspi still gateable after boot_done");
      apb_wr(12'h000, 32'h3, err);
    end else begin
      check(crypto_en, "T4 (no lock) crypto stays on");
    end
    // clearing boot_done via system reset re-enables everything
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
    @(posedge clk); #1; ndmreset = 1;
    repeat (2) @(posedge clk);
    @(posedge clk); #1; ndmreset = 0;
    repeat (2) @(posedge clk);
    apb_rd(12'h000, rd, err);
    check(rd === 32'h3, $sformatf("T5 CLK_EN restored by ndmreset, got %h", rd));

    // ---- T7: error responses
    apb_wr(12'h004, 32'hFFFF_FFFF, err);
    check(err, "T7 write to RST_STATUS must error");
    apb_rd(12'h004, rd, err);
    check(rd[5:1] === 5'b11111, "T7 RST_STATUS unchanged by write");
    apb_rd(12'h008, rd, err);
    check(err, "T7 unmapped read must error");
    apb_wr(12'h100, 32'h1, err);
    check(err, "T7 unmapped write must error");
    apb_rd(12'h000, rd, err);
    check(rd === 32'h3, "T7 CLK_EN untouched by errors");

    // ---- T6: test_en forces clocks on even when disabled
    apb_wr(12'h000, 32'h0, err);
    ce_check_en = 0;
    @(posedge clk); #1; test_en = 1;
    count_window(10*DIV, q, c, s);
    check(q == 10*DIV, $sformatf("T6 qspi clock forced on in test mode, edges %0d", q));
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

    repeat (5) @(posedge clk);
    done = 1;
  end
endmodule

// -----------------------------------------------------------------------------
module tb_clk_rst_ctrl;
  localparam int N = 5;
  logic done [N];
  int   errs [N];

  tb_unit #(.DIV(1), .LOCK(1)) u0 (.done(done[0]), .errors(errs[0]));
  tb_unit #(.DIV(2), .LOCK(1)) u1 (.done(done[1]), .errors(errs[1]));
  tb_unit #(.DIV(3), .LOCK(1)) u2 (.done(done[2]), .errors(errs[2]));
  tb_unit #(.DIV(4), .LOCK(1)) u3 (.done(done[3]), .errors(errs[3]));
  tb_unit #(.DIV(2), .LOCK(0)) u4 (.done(done[4]), .errors(errs[4]));

  initial begin
    int total;
    wait (done[0] && done[1] && done[2] && done[3] && done[4]);
    total = 0;
    foreach (errs[i]) total += errs[i];
    if (total == 0) $display("TB_CLK_RST: PASS");
    else            $display("TB_CLK_RST: FAIL (%0d errors)", total);
    $finish;
  end

  initial begin
    #2ms;
    $display("TB_CLK_RST: FAIL (timeout)");
    $finish;
  end
endmodule
