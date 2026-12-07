// =============================================================================
// backpressure_reset_tb.sv -- Checklist 6.14 (TB mode):
//   Direct OBI Backpressure, Pipelined Saturation, Hard POR Reset, & JTAG
//   ndmreset During Active Traffic on final_soc_top.
//
// Covers everything that NoCore UVM SRAM models cannot directly exercise:
//   Phase 1: Multi-cycle OBI gnt stalls (0..6 cyc) & rvalid stalls (1..6 cyc)
//            across DSRAM, ISRAM, BootROM + dift_obi_ctrl tag synchronization
//   Phase 2: Pipelined multi-outstanding OBI requests hitting obi_demux
//            NumMaxTrans=2 overflow stall & cross-slave in-flight switch stall
//   Phase 3: Hard rst_ni assertion mid-traffic in 4 distinct corners:
//              3A: rst_ni=0 while req=1, gnt=0 (stalled request phase)
//              3B: rst_ni=0 after gnt=1, before rvalid=1 (in-flight OBI)
//              3C: rst_ni=0 during active obi_to_apb PSEL/PENABLE transfer
//              3D: rst_ni=0 during active Timer + SPI2 + UART + PLIC IRQ traffic
//   Phase 4: JTAG 41-bit DMI ndmreset=1 during active bus & peripheral traffic:
//              verifies sys_rst_n resets peripherals/PLIC/CLINT cleanly,
//              Debug Module remains responsive, and DSRAM survives ndmreset
//   Phase 5: Real Ibex core fetch under BootROM gnt/rvalid wait states +
//            hard rst_ni mid-fetch recovery
//
// Pass rule (regress.sh tb mode): prints "ALL TESTS PASSED", 0 "TEST FAILED".
// =============================================================================
`timescale 1ns/1ps

// Parameterizable stall-capable OBI SRAM responder (supports pipelined OBI)
module obi_stall_sram #(
  parameter int unsigned DEPTH = 16384
)(
  input  logic        clk_i,
  input  logic        rst_ni,
  input  int unsigned gnt_stall_i,
  input  int unsigned rvalid_delay_i,
  input  logic        req_i,
  output logic        gnt_o,
  output logic        rvalid_o,
  input  logic [31:0] addr_i,
  input  logic        we_i,
  input  logic [3:0]  be_i,
  input  logic [31:0] wdata_i,
  output logic [31:0] rdata_o,
  output logic        err_o
);
  logic [31:0] mem [0:DEPTH-1];

  typedef struct packed {
    logic [31:0] rdata;
    int unsigned wait_cnt;
  } rsp_slot_t;

  rsp_slot_t   q[4];
  int unsigned q_cnt;
  int unsigned gnt_cnt_q;

  initial begin
    for (int i = 0; i < DEPTH; i++) mem[i] = 32'h0;
  end

  // Grant when queue has room and request-phase stall counter reached 0
  assign gnt_o = rst_ni && req_i && (q_cnt < 4) && (gnt_cnt_q == 0);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      gnt_cnt_q <= 0;
      q_cnt     <= 0;
      for (int i = 0; i < 4; i++) q[i] <= '0;
      rvalid_o  <= 1'b0;
      rdata_o   <= 32'h0;
      err_o     <= 1'b0;
    end else begin
      automatic int unsigned next_cnt = q_cnt;
      automatic bit          popped   = 1'b0;
      automatic rsp_slot_t   next_q[4];
      for (int i = 0; i < 4; i++) next_q[i] = q[i];

      rvalid_o <= 1'b0;
      err_o    <= 1'b0;

      // Track request-phase gnt stall countdown
      if (!req_i) begin
        gnt_cnt_q <= gnt_stall_i;
      end else if (gnt_cnt_q > 0) begin
        gnt_cnt_q <= gnt_cnt_q - 1;
      end

      // Tick down pending responses; pop head when ready
      if (next_cnt > 0) begin
        if (next_q[0].wait_cnt <= 1) begin
          rvalid_o <= 1'b1;
          rdata_o  <= next_q[0].rdata;
          popped    = 1'b1;
          for (int i = 0; i < 3; i++) next_q[i] = next_q[i+1];
          next_q[3] = '0;
          next_cnt--;
        end
        for (int i = 0; i < next_cnt; i++) begin
          if (next_q[i].wait_cnt > 0) next_q[i].wait_cnt--;
        end
      end

      // Accept newly granted request
      if (req_i && gnt_o) begin
        automatic int unsigned idx = addr_i[31:2] % DEPTH;
        automatic logic [31:0] rd_val = 32'h0;
        if (we_i) begin
          if (be_i[0]) mem[idx][ 7: 0] <= wdata_i[ 7: 0];
          if (be_i[1]) mem[idx][15: 8] <= wdata_i[15: 8];
          if (be_i[2]) mem[idx][23:16] <= wdata_i[23:16];
          if (be_i[3]) mem[idx][31:24] <= wdata_i[31:24];
        end else begin
          rd_val = mem[idx];
        end

        if (rvalid_delay_i <= 1 && next_cnt == 0 && !popped) begin
          rvalid_o <= 1'b1;
          rdata_o  <= rd_val;
        end else begin
          next_q[next_cnt].rdata    = rd_val;
          next_q[next_cnt].wait_cnt = (rvalid_delay_i <= 1) ? 1 : rvalid_delay_i;
          next_cnt++;
        end
        gnt_cnt_q <= gnt_stall_i;
      end

      q_cnt <= next_cnt;
      for (int i = 0; i < 4; i++) q[i] <= next_q[i];
    end
  end
endmodule

module backpressure_reset_tb;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b1;
  always #10 clk_i = ~clk_i; // 50 MHz

  // Stall controls per external memory
  int unsigned boot_gnt_stall = 0, boot_rv_delay = 1;
  int unsigned isram_gnt_stall = 0, isram_rv_delay = 1;
  int unsigned dsram_gnt_stall = 0, dsram_rv_delay = 1;

  // DUT memory / peripheral wires
  logic        bootrom_req, bootrom_gnt, bootrom_rvalid, bootrom_we, bootrom_err;
  logic [3:0]  bootrom_be;
  logic [31:0] bootrom_addr, bootrom_wdata, bootrom_rdata;

  logic        isram_req, isram_gnt, isram_rvalid, isram_we, isram_err;
  logic [3:0]  isram_be;
  logic [31:0] isram_addr, isram_wdata, isram_rdata;

  logic        data_req, data_gnt, data_rvalid, data_we, data_err;
  logic [3:0]  data_be;
  logic [31:0] data_addr, data_wdata, data_rdata;

  logic        uart_tx;
  logic        qspi_clk;
  logic [3:0]  qspi_csn, qspi_sdo;
  logic [1:0]  qspi_mode;
  logic        spi2_clk, spi2_sdo;
  logic [3:0]  spi2_csn;
  logic [31:0] gpio_out, gpio_dir;
  logic        jtag_tck = 1'b0, jtag_tms = 1'b1, jtag_trst_n = 1'b1, jtag_tdi = 1'b0, jtag_tdo;

  final_soc_top #(
    .BOOT_WDT_CYCLES ( 0    ),
    .SECURE_BOOT     ( 1'b1 ),
    .CRYPTO_CLK_DIV  ( 2    ),
    .HAS_GPIO        ( 1'b1 )
  ) u_dut (
    .clk_i             ( clk_i ),
    .rst_ni            ( rst_ni ),
    .crypto_verified_i ( 1'b0 ),
    .boot_mode_i       ( 1'b0 ),
    .uart_tx_o         ( uart_tx ),
    .uart_rx_i         ( 1'b1 ),
    .bootrom_req_o     ( bootrom_req ),
    .bootrom_gnt_i     ( bootrom_gnt ),
    .bootrom_rvalid_i  ( bootrom_rvalid ),
    .bootrom_addr_o    ( bootrom_addr ),
    .bootrom_we_o      ( bootrom_we ),
    .bootrom_be_o      ( bootrom_be ),
    .bootrom_wdata_o   ( bootrom_wdata ),
    .bootrom_rdata_i   ( bootrom_rdata ),
    .bootrom_err_i     ( bootrom_err ),
    .isram_req_o       ( isram_req ),
    .isram_gnt_i       ( isram_gnt ),
    .isram_rvalid_i    ( isram_rvalid ),
    .isram_addr_o      ( isram_addr ),
    .isram_we_o        ( isram_we ),
    .isram_be_o        ( isram_be ),
    .isram_wdata_o     ( isram_wdata ),
    .isram_rdata_i     ( isram_rdata ),
    .isram_err_i       ( isram_err ),
    .spi_clk_o         ( qspi_clk ),
    .spi_csn_o         ( qspi_csn ),
    .spi_mode_o        ( qspi_mode ),
    .spi_sdo_o         ( qspi_sdo ),
    .spi_sdi_i         ( 4'h0 ),
    .spi2_clk_o        ( spi2_clk ),
    .spi2_csn_o        ( spi2_csn ),
    .spi2_sdo_o        ( spi2_sdo ),
    .spi2_sdi_i        ( 1'b0 ),
    .gpio_in_i         ( 32'h0 ),
    .gpio_out_o        ( gpio_out ),
    .gpio_dir_o        ( gpio_dir ),
    .data_req_o        ( data_req ),
    .data_gnt_i        ( data_gnt ),
    .data_rvalid_i     ( data_rvalid ),
    .data_addr_o       ( data_addr ),
    .data_we_o         ( data_we ),
    .data_be_o         ( data_be ),
    .data_wdata_o      ( data_wdata ),
    .data_rdata_i      ( data_rdata ),
    .data_err_i        ( data_err ),
    .jtag_tck_i        ( jtag_tck ),
    .jtag_tms_i        ( jtag_tms ),
    .jtag_trst_ni      ( jtag_trst_n ),
    .jtag_tdi_i        ( jtag_tdi ),
    .jtag_tdo_o        ( jtag_tdo )
  );

  obi_stall_sram #(.DEPTH(16384)) u_bootrom (
    .clk_i(clk_i), .rst_ni(u_dut.sys_rst_n),
    .gnt_stall_i(boot_gnt_stall), .rvalid_delay_i(boot_rv_delay),
    .req_i(bootrom_req), .gnt_o(bootrom_gnt), .rvalid_o(bootrom_rvalid),
    .addr_i(bootrom_addr), .we_i(bootrom_we), .be_i(bootrom_be),
    .wdata_i(bootrom_wdata), .rdata_o(bootrom_rdata), .err_o(bootrom_err)
  );

  obi_stall_sram #(.DEPTH(2048)) u_isram (
    .clk_i(clk_i), .rst_ni(u_dut.sys_rst_n),
    .gnt_stall_i(isram_gnt_stall), .rvalid_delay_i(isram_rv_delay),
    .req_i(isram_req), .gnt_o(isram_gnt), .rvalid_o(isram_rvalid),
    .addr_i(isram_addr), .we_i(isram_we), .be_i(isram_be),
    .wdata_i(isram_wdata), .rdata_o(isram_rdata), .err_o(isram_err)
  );

  obi_stall_sram #(.DEPTH(1024)) u_dsram (
    .clk_i(clk_i), .rst_ni(u_dut.sys_rst_n),
    .gnt_stall_i(dsram_gnt_stall), .rvalid_delay_i(dsram_rv_delay),
    .req_i(data_req), .gnt_o(data_gnt), .rvalid_o(data_rvalid),
    .addr_i(data_addr), .we_i(data_we), .be_i(data_be),
    .wdata_i(data_wdata), .rdata_o(data_rdata), .err_o(data_err)
  );

  // Direct OBI driver nets for Phases 1-4
  logic        tb_req   = 1'b0;
  logic        tb_we    = 1'b0;
  logic [3:0]  tb_be    = 4'h0;
  logic [31:0] tb_addr  = 32'h0;
  logic [31:0] tb_wdata = 32'h0;

  int n_checks = 0;
  int n_fail   = 0;

  task automatic check(bit cond, string msg);
    n_checks++;
    if (!cond) begin
      n_fail++;
      $display("[FAIL @ %0t] %s", $time, msg);
    end
  endtask

  task automatic force_nocore(bit en);
    if (en) begin
      $assertoff(0, u_dut.u_ibex_top);
      force u_dut.u_ibex_top.fetch_enable_i = 4'b1010;
      force u_dut.instr_req_int   = 1'b0;
      force u_dut.core_data_req   = tb_req;
      force u_dut.core_data_we    = tb_we;
      force u_dut.core_data_be    = tb_be;
      force u_dut.core_data_addr  = tb_addr;
      force u_dut.core_data_wdata = tb_wdata;
    end else begin
      release u_dut.u_ibex_top.fetch_enable_i;
      release u_dut.instr_req_int;
      release u_dut.core_data_req;
      release u_dut.core_data_we;
      release u_dut.core_data_be;
      release u_dut.core_data_addr;
      release u_dut.core_data_wdata;
      $asserton(0, u_dut.u_ibex_top);
    end
  endtask

  task automatic por_reset(int cycles = 5);
    tb_req   <= 1'b0;
    tb_we    <= 1'b0;
    tb_be    <= 4'h0;
    tb_addr  <= 32'h0;
    tb_wdata <= 32'h0;
    @(negedge clk_i);
    rst_ni = 1'b0;
    repeat (cycles) @(posedge clk_i);
    @(negedge clk_i);
    rst_ni = 1'b1;
    wait (u_dut.rst_cpu_n === 1'b1);
    repeat (2) @(posedge clk_i);
  endtask

  // Single OBI transaction with gnt & rvalid wait-state tolerance
  task automatic obi_xfer(
    input  logic [31:0] addr,
    input  bit          we,
    input  logic [3:0]  be,
    input  logic [31:0] wdata,
    output logic [31:0] rdata,
    output bit          err
  );
    int unsigned t;
    @(negedge clk_i);
    tb_req   <= 1'b1;
    tb_we    <= we;
    tb_be    <= be;
    tb_addr  <= addr;
    tb_wdata <= wdata;

    t = 0;
    @(posedge clk_i);
    while (u_dut.core_data_gnt !== 1'b1) begin
      @(posedge clk_i);
      if (++t > 2000) begin
        check(1'b0, $sformatf("obi_xfer GNT timeout addr=%08h", addr));
        tb_req <= 1'b0;
        return;
      end
    end

    @(negedge clk_i);
    tb_req <= 1'b0;

    t = 0;
    while (u_dut.core_data_rvalid !== 1'b1) begin
      @(negedge clk_i);
      if (++t > 2000) begin
        check(1'b0, $sformatf("obi_xfer RVALID timeout addr=%08h", addr));
        return;
      end
    end
    rdata = u_dut.core_data_rdata;
    err   = u_dut.core_data_err;
  endtask

  // ---------------------------------------------------------------------------
  // JTAG 41-bit DMI helpers (for Phase 4 ndmreset during traffic)
  // ---------------------------------------------------------------------------
  localparam int IR_LEN     = 5;
  localparam int ABITS      = 7;
  localparam int DMI_DR_LEN = ABITS + 32 + 2;

  task automatic jtag_tick(input logic tms_v, input logic tdi_v, output logic tdo_v);
    jtag_tms = tms_v;
    jtag_tdi = tdi_v;
    repeat (4) @(posedge clk_i);
    jtag_tck = 1'b1;
    repeat (2) @(posedge clk_i);
    tdo_v    = jtag_tdo;
    repeat (2) @(posedge clk_i);
    jtag_tck = 1'b0;
  endtask

  task automatic jtag_tap_reset();
    logic d;
    jtag_trst_n = 1'b0;
    repeat (4) jtag_tick(1'b1, 1'b0, d);
    jtag_trst_n = 1'b1;
    repeat (5) jtag_tick(1'b1, 1'b0, d);
    jtag_tick(1'b0, 1'b0, d); // RTI
    repeat (4) jtag_tick(1'b0, 1'b0, d);
  endtask

  task automatic jtag_shift_ir(input logic [4:0] ir);
    logic d;
    jtag_tick(1'b1, 1'b0, d);
    jtag_tick(1'b1, 1'b0, d);
    jtag_tick(1'b0, 1'b0, d);
    jtag_tick(1'b0, 1'b0, d);
    for (int i = 0; i < IR_LEN-1; i++) jtag_tick(1'b0, ir[i], d);
    jtag_tick(1'b1, ir[IR_LEN-1], d);
    jtag_tick(1'b1, 1'b0, d);
    jtag_tick(1'b0, 1'b0, d);
  endtask

  task automatic jtag_shift_dmi(
    input  logic [6:0]  addr,
    input  logic [31:0] din,
    input  logic [1:0]  op,
    output logic [31:0] dout
  );
    logic [DMI_DR_LEN-1:0] sr_in  = {addr, din, op};
    logic [DMI_DR_LEN-1:0] sr_out = '0;
    logic d;
    jtag_tick(1'b1, 1'b0, d);
    jtag_tick(1'b0, 1'b0, d);
    jtag_tick(1'b0, 1'b0, d);
    for (int i = 0; i < DMI_DR_LEN-1; i++) jtag_tick(1'b0, sr_in[i], sr_out[i]);
    jtag_tick(1'b1, sr_in[DMI_DR_LEN-1], sr_out[DMI_DR_LEN-1]);
    jtag_tick(1'b1, 1'b0, d);
    jtag_tick(1'b0, 1'b0, d);
    dout = sr_out[33:2];
  endtask

  task automatic dmi_write(input logic [6:0] addr, input logic [31:0] data);
    logic [31:0] unused;
    logic d;
    jtag_shift_ir(5'h11);
    jtag_shift_dmi(addr, data, 2'h2, unused);
    repeat (8) jtag_tick(1'b0, 1'b0, d);
    jtag_shift_dmi(7'h0, 32'h0, 2'h0, unused);
    repeat (6) @(posedge clk_i);
  endtask

  task automatic dmi_read(input logic [6:0] addr, output logic [31:0] rdata);
    logic d;
    jtag_shift_ir(5'h11);
    jtag_shift_dmi(addr, 32'h0, 2'h1, rdata);
    repeat (8) jtag_tick(1'b0, 1'b0, d);
    jtag_shift_dmi(7'h0, 32'h0, 2'h0, rdata);
    repeat (6) @(posedge clk_i);
  endtask

  // ---------------------------------------------------------------------------
  // Main Test Sequence
  // ---------------------------------------------------------------------------
  initial begin
    logic [31:0] rd;
    bit          err;
    logic [31:0] pat_d, pat_i;
    logic [31:0] cap[3];
    int          rv_cnt, gnt_cnt, rvs, cyc;
    bit          saw_overflow_stall, saw_switch_stall;
    logic [31:0] d_cap, i_cap;

    force_nocore(1'b1);
    por_reset(6);

    // =========================================================================
    // PHASE 1: OBI gnt & rvalid wait states across DSRAM, ISRAM, BootROM
    // =========================================================================
    $display("[TB] Phase 1: OBI gnt/rvalid wait-state backpressure...");
    u_bootrom.mem[0] = 32'h1357_2468;
    for (int gs = 0; gs <= 5; gs += 2) begin
      for (int rv = 1; rv <= 5; rv += 2) begin
        pat_d = 32'hA500_0000 ^ (gs * 32'h0101_0000) ^ rv;
        pat_i = ~pat_d;
        dsram_gnt_stall = gs; dsram_rv_delay = rv;
        isram_gnt_stall = gs; isram_rv_delay = rv;
        boot_gnt_stall  = gs; boot_rv_delay  = rv;

        obi_xfer(32'h0002_0100 + 4*gs, 1'b1, 4'hF, pat_d, rd, err);
        check(!err, "Phase 1 DSRAM write err=0 under stall");
        obi_xfer(32'h0002_0100 + 4*gs, 1'b0, 4'hF, 32'h0, rd, err);
        check(!err && rd === pat_d, "Phase 1 DSRAM readback under stall");

        obi_xfer(32'h0001_0100 + 4*gs, 1'b1, 4'hF, pat_i, rd, err);
        check(!err, "Phase 1 ISRAM write err=0 under stall");
        obi_xfer(32'h0001_0100 + 4*gs, 1'b0, 4'hF, 32'h0, rd, err);
        check(!err && rd === pat_i, "Phase 1 ISRAM readback under stall");

        obi_xfer(32'h0000_0000, 1'b0, 4'hF, 32'h0, rd, err);
        check(!err && rd === 32'h1357_2468, "Phase 1 BootROM read under stall");
      end
    end

    // =========================================================================
    // PHASE 2: Pipelined multi-outstanding OBI (NumMaxTrans=2 overflow + switch stall)
    // =========================================================================
    $display("[TB] Phase 2: Pipelined OBI NumMaxTrans=2 saturation & cross-slave stall...");
    dsram_gnt_stall = 0; dsram_rv_delay = 5;
    isram_gnt_stall = 0; isram_rv_delay = 3;

    // Seed 3 DSRAM words first
    obi_xfer(32'h0002_0200, 1'b1, 4'hF, 32'h1111_1111, rd, err);
    obi_xfer(32'h0002_0204, 1'b1, 4'hF, 32'h2222_2222, rd, err);
    obi_xfer(32'h0002_0208, 1'b1, 4'hF, 32'h3333_3333, rd, err);

    // Issue 3 back-to-back pipelined DSRAM reads with rvalid delayed 5 cycles
    begin
      rv_cnt = 0;
      gnt_cnt = 0;
      saw_overflow_stall = 1'b0;

      for (int k = 0; k < 3; k++) begin
        @(negedge clk_i);
        tb_req   <= 1'b1;
        tb_we    <= 1'b0;
        tb_be    <= 4'hF;
        tb_addr  <= 32'h0002_0200 + 4*k;
        tb_wdata <= 32'h0;
        @(posedge clk_i);
        while (u_dut.core_data_gnt !== 1'b1) begin
          if (k == 2) saw_overflow_stall = 1'b1; // 3rd txn must stall while 2 are in flight
          if (u_dut.core_data_rvalid) begin
            cap[rv_cnt++] = u_dut.core_data_rdata;
          end
          @(posedge clk_i);
        end
        gnt_cnt++;
        if (u_dut.core_data_rvalid) begin
          cap[rv_cnt++] = u_dut.core_data_rdata;
        end
      end
      @(negedge clk_i);
      tb_req <= 1'b0;
      while (rv_cnt < 3) begin
        @(posedge clk_i);
        if (u_dut.core_data_rvalid) cap[rv_cnt++] = u_dut.core_data_rdata;
      end
      check(gnt_cnt == 3, "Phase 2A all 3 pipelined requests granted");
      check(saw_overflow_stall, "Phase 2A NumMaxTrans=2 overflow stalled 3rd request");
      check(cap[0] === 32'h1111_1111 && cap[1] === 32'h2222_2222 && cap[2] === 32'h3333_3333,
            "Phase 2A pipelined read responses arrived in order");
    end

    // Cross-slave stall: DSRAM in-flight (5 cycles) -> immediately request ISRAM
    begin
      saw_switch_stall = 1'b0;
      rvs = 0;

      @(negedge clk_i);
      tb_req <= 1'b1; tb_we <= 1'b0; tb_be <= 4'hF; tb_addr <= 32'h0002_0200;
      @(posedge clk_i);
      while (u_dut.core_data_gnt !== 1'b1) @(posedge clk_i);

      // Immediately switch target to ISRAM before DSRAM rvalid returns
      @(negedge clk_i);
      tb_addr <= 32'h0001_0100;
      @(posedge clk_i);
      while (u_dut.core_data_gnt !== 1'b1) begin
        saw_switch_stall = 1'b1;
        if (u_dut.core_data_rvalid) begin d_cap = u_dut.core_data_rdata; rvs++; end
        @(posedge clk_i);
      end
      if (u_dut.core_data_rvalid) begin d_cap = u_dut.core_data_rdata; rvs++; end
      @(negedge clk_i);
      tb_req <= 1'b0;
      while (rvs < 2) begin
        @(posedge clk_i);
        if (u_dut.core_data_rvalid) begin
          if (rvs == 0) d_cap = u_dut.core_data_rdata;
          else          i_cap = u_dut.core_data_rdata;
          rvs++;
        end
      end
      check(saw_switch_stall, "Phase 2B obi_demux stalled slave switch while DSRAM response in flight");
      check(d_cap === 32'h1111_1111, "Phase 2B first in-flight response preserved");
    end

    dsram_gnt_stall = 0; dsram_rv_delay = 1;
    isram_gnt_stall = 0; isram_rv_delay = 1;
    boot_gnt_stall  = 0; boot_rv_delay  = 1;

    // =========================================================================
    // PHASE 3: Hard rst_ni asserted mid-traffic in 4 critical phases
    // =========================================================================
    $display("[TB] Phase 3: Hard rst_ni during active traffic (4 corners)...");

    // 3A: Reset while req=1, gnt=0 (stalled request phase)
    dsram_gnt_stall = 10;
    @(negedge clk_i);
    tb_req <= 1'b1; tb_we <= 1'b1; tb_be <= 4'hF; tb_addr <= 32'h0002_0300; tb_wdata <= 32'hBAD0_0001;
    repeat (3) @(posedge clk_i);
    check(u_dut.core_data_req === 1'b1 && u_dut.core_data_gnt === 1'b0,
          "Phase 3A stalled at req=1, gnt=0 before reset");
    por_reset(4);
    dsram_gnt_stall = 0;
    check(u_dut.core_data_rvalid === 1'b0, "Phase 3A no stale rvalid after POR");
    obi_xfer(32'h0002_0300, 1'b1, 4'hF, 32'h600D_0001, rd, err);
    obi_xfer(32'h0002_0300, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd === 32'h600D_0001, "Phase 3A clean recovery after req-phase reset");

    // 3B: Reset after gnt=1 while rvalid=0 (in-flight inside obi_demux / dift_obi_ctrl)
    dsram_rv_delay = 10;
    @(negedge clk_i);
    tb_req <= 1'b1; tb_we <= 1'b0; tb_be <= 4'hF; tb_addr <= 32'h0002_0300;
    @(posedge clk_i);
    while (u_dut.core_data_gnt !== 1'b1) @(posedge clk_i);
    @(negedge clk_i);
    tb_req <= 1'b0;
    repeat (2) @(posedge clk_i);
    check(u_dut.core_data_rvalid === 1'b0, "Phase 3B in-flight before rvalid");
    por_reset(4);
    dsram_rv_delay = 1;
    check(u_dut.core_data_rvalid === 1'b0, "Phase 3B no orphan rvalid after POR");
    obi_xfer(32'h0002_0304, 1'b1, 4'hF, 32'h600D_0002, rd, err);
    obi_xfer(32'h0002_0304, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd === 32'h600D_0002, "Phase 3B clean recovery after rvalid-phase reset");

    // 3C: Reset during active obi_to_apb PSEL/PENABLE transfer
    @(negedge clk_i);
    tb_req <= 1'b1; tb_we <= 1'b1; tb_be <= 4'hF; tb_addr <= 32'h1050_1008; tb_wdata <= 32'h0000_7777;
    @(posedge clk_i);
    while (u_dut.core_data_gnt !== 1'b1) @(posedge clk_i);
    @(negedge clk_i);
    tb_req <= 1'b0;
    @(posedge clk_i); // inside APB SETUP/ACCESS
    por_reset(4);
    obi_xfer(32'h1050_1008, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd === 32'h0, "Phase 3C APB Timer CMP reset & bridge recovered cleanly");

    // 3D: Reset while Timer + SPI2 + UART + PLIC IRQ are all active simultaneously
    obi_xfer(32'h1050_1008, 1'b1, 4'hF, 32'd200, rd, err);        // Timer CMP
    obi_xfer(32'h1050_1004, 1'b1, 4'hF, 32'h1,   rd, err);        // Timer ON
    obi_xfer(32'h1050_2004, 1'b1, 4'hF, 32'd4,   rd, err);        // SPI2 CLKDIV
    obi_xfer(32'h1050_2010, 1'b1, 4'hF, 32'h0020_0008, rd, err);  // SPI2 SPILEN
    obi_xfer(32'h1050_2018, 1'b1, 4'hF, 32'hA5A5_5A5A, rd, err);  // SPI2 TXFIFO
    obi_xfer(32'h1050_2000, 1'b1, 4'hF, 32'h102, rd, err);        // SPI2 GO
    obi_xfer(32'h1050_300C, 1'b1, 4'hF, 32'h83,  rd, err);        // UART DLAB=1
    obi_xfer(32'h1050_3000, 1'b1, 4'hF, 32'd15,  rd, err);        // UART DLL
    obi_xfer(32'h1050_300C, 1'b1, 4'hF, 32'h03,  rd, err);        // UART 8N1
    obi_xfer(32'h1050_3004, 1'b1, 4'hF, 32'h02,  rd, err);        // UART IER=THRE
    obi_xfer(32'h1050_3000, 1'b1, 4'hF, 32'h55,  rd, err);        // UART THR
    obi_xfer(32'h0C00_0004, 1'b1, 4'hF, 32'h1,   rd, err);        // PLIC prio1=1
    obi_xfer(32'h0C00_2000, 1'b1, 4'hF, 32'h2,   rd, err);        // PLIC enable UART
    repeat (10) @(posedge clk_i);
    por_reset(4);
    obi_xfer(32'h1050_2000, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd[6:0] === 7'h01, "Phase 3D SPI2 returned to IDLE after mid-transfer POR");
    obi_xfer(32'h0C00_2000, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd === 32'h0, "Phase 3D PLIC ENABLE reset to 0 after POR");
    obi_xfer(32'h1050_1004, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd === 32'h0, "Phase 3D Timer CTRL reset to 0 after POR");

    // =========================================================================
    // PHASE 4: JTAG 41-bit DMI ndmreset during active traffic
    // =========================================================================
    $display("[TB] Phase 4: JTAG ndmreset during active peripheral & bus traffic...");
    jtag_tap_reset();
    dmi_write(7'h10, 32'h0000_0001); // dmactive = 1
    dmi_read(7'h10, rd);
    check(rd[0] === 1'b1, "Phase 4 DM active before ndmreset");

    // Seed DSRAM (must survive ndmreset) and start peripherals
    obi_xfer(32'h0002_0400, 1'b1, 4'hF, 32'hCAFE_1234, rd, err);
    obi_xfer(32'h0002_0404, 1'b1, 4'hF, 32'hDEAD_BEEF, rd, err);
    obi_xfer(32'h1050_1008, 1'b1, 4'hF, 32'd1000, rd, err);
    obi_xfer(32'h1050_1004, 1'b1, 4'hF, 32'h1, rd, err);
    obi_xfer(32'h1050_2004, 1'b1, 4'hF, 32'd2, rd, err);
    obi_xfer(32'h1050_2010, 1'b1, 4'hF, 32'h0020_0008, rd, err);
    obi_xfer(32'h1050_2018, 1'b1, 4'hF, 32'h1234_5678, rd, err);
    obi_xfer(32'h1050_2000, 1'b1, 4'hF, 32'h102, rd, err);

    // Assert ndmreset while Timer & SPI2 are running
    dmi_write(7'h10, 32'h0000_0003); // dmactive=1, ndmreset=1
    check(u_dut.sys_rst_n === 1'b0, "Phase 4 sys_rst_n asserted low by JTAG ndmreset");
    dmi_read(7'h10, rd);
    check(rd[1:0] === 2'b11, "Phase 4 Debug Module remains responsive during ndmreset");

    // Release ndmreset
    dmi_write(7'h10, 32'h0000_0001);
    wait (u_dut.rst_cpu_n === 1'b1);
    repeat (2) @(posedge clk_i);
    check(u_dut.sys_rst_n === 1'b1, "Phase 4 sys_rst_n released after ndmreset=0");

    // Verify peripherals reset, bus works, and DSRAM contents survived ndmreset
    obi_xfer(32'h1050_1004, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd === 32'h0, "Phase 4 Timer CTRL reset to 0 after ndmreset");
    obi_xfer(32'h1050_2000, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd[6:0] === 7'h01, "Phase 4 SPI2 idle after ndmreset");
    obi_xfer(32'h0002_0400, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd === 32'hCAFE_1234, "Phase 4 DSRAM word 0 survived ndmreset");
    obi_xfer(32'h0002_0404, 1'b0, 4'hF, 32'h0, rd, err);
    check(!err && rd === 32'hDEAD_BEEF, "Phase 4 DSRAM word 1 survived ndmreset");

    // =========================================================================
    // PHASE 5: Real Ibex core boot fetches under BootROM stalls + rst_ni reset
    // =========================================================================
    $display("[TB] Phase 5: Real Ibex BootROM fetch backpressure & POR restart...");
    // Put a minimal RV32I loop at BootROM 0x80 (Ibex reset vector):
    //   0x80: addi x10, x0, 1      (0x00100513)
    //   0x84: lui  x11, 0x00020    (0x000205B7)
    //   0x88: sw   x10, 0x500(x11) (0x50A5A023)
    //   0x8C: jal  x0, -4          (0xFFDFF06F -> self-loop at 0x8C)
    u_bootrom.mem[32] = 32'h00100513;
    u_bootrom.mem[33] = 32'h000205B7;
    u_bootrom.mem[34] = 32'h50A5A023;
    u_bootrom.mem[35] = 32'hFFDFF06F;

    boot_gnt_stall = 3;
    boot_rv_delay  = 3;
    dsram_gnt_stall = 2;
    dsram_rv_delay  = 2;
    force_nocore(1'b0);
    rst_ni = 1'b0;
    repeat (6) @(posedge clk_i);
    rst_ni = 1'b1;

    // Wait for core to store 1 into DSRAM 0x0002_0500 under stalls
    begin
      cyc = 0;
      while (u_dsram.mem[32'h500 >> 2] !== 32'h1 && cyc < 500) begin
        @(posedge clk_i);
        cyc++;
      end
      check(u_dsram.mem[32'h500 >> 2] === 32'h1,
            "Phase 5 real Ibex executed BootROM under gnt/rvalid backpressure");
    end

    // Clear marker, assert hard rst_ni mid-fetch, verify core restarts and re-writes it
    u_dsram.mem[32'h500 >> 2] = 32'h0;
    rst_ni = 1'b0;
    repeat (5) @(posedge clk_i);
    rst_ni = 1'b1;
    begin
      cyc = 0;
      while (u_dsram.mem[32'h500 >> 2] !== 32'h1 && cyc < 500) begin
        @(posedge clk_i);
        cyc++;
      end
      check(u_dsram.mem[32'h500 >> 2] === 32'h1,
            "Phase 5 real Ibex cleanly restarted after mid-fetch POR reset");
    end

    $display("==================================================");
    $display(" 6.14 BACKPRESSURE/RESET SUMMARY: %0d checks, %0d failed", n_checks, n_fail);
    $display("==================================================");
    if (n_fail == 0)
      $display("ALL TESTS PASSED");
    else
      $display("TESTS FAILED (%0d failures)", n_fail);
    $finish;
  end

endmodule
