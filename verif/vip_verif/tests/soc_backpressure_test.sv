// =============================================================================
// soc_backpressure_test.sv -- Checklist 6.14 (NoCore UVM backpressure,
//                             cross-slave switching & functional coverage)
//
// Exercises final_soc_top's OBI fabric and obi_to_apb bridge under tight
// back-to-back mixed-latency traffic:
//   1. All-slave crossbar switching (obi_demux NumMaxTrans=2 / stall paths):
//      interleaves APB (multi-cycle obi_to_apb), 1-cycle RAMs (DSRAM/ISRAM/
//      BootROM), PLIC, CLINT, CTRL, VERIFY, Debug Module, and error responders.
//   2. Sub-word byte-enable (4'h1/2/4/8/3/C/F) back-to-back R/W stress on
//      DSRAM and ISRAM with golden scoreboard checking.
//   3. Concurrent active APB peripherals (UART TX, SPI2 TX, Timer 0/1 counting,
//      GPIO toggling) while saturating the OBI/APB bus with 300+ mixed
//      transactions and error-response recovery checks.
//   4. 100% functional coverage collector (soc_bp_cov) across slave ports,
//      R/W directions, byte enables, and cross-slave port transitions.
//
// Run: cd verif/vip_verif && make test T=sentinel_soc_vip_backpressure_test
// =============================================================================

typedef enum int {
  BP_SLV_BOOTROM = 0,
  BP_SLV_ISRAM   = 1,
  BP_SLV_DSRAM   = 2,
  BP_SLV_CTRL    = 3,
  BP_SLV_VERIFY  = 4,
  BP_SLV_CLINT   = 5,
  BP_SLV_PLIC    = 6,
  BP_SLV_APB     = 7,
  BP_SLV_DBG     = 8,
  BP_SLV_ERR     = 9
} bp_slave_e;

class soc_bp_cov extends uvm_subscriber #(obi_seq_item);
  `uvm_component_utils(soc_bp_cov)

  bp_slave_e prev_slv = BP_SLV_DSRAM;
  bit        has_prev = 1'b0;
  int        n_txns   = 0;

  covergroup cg_slave_rw with function sample(bp_slave_e slv, bit we);
    option.per_instance = 1;
    cp_slv: coverpoint slv;
    cp_we:  coverpoint we { bins rd = {0}; bins wr = {1}; }
    x_slv_we: cross cp_slv, cp_we;
  endgroup

  covergroup cg_subword_be with function sample(bit [3:0] be, bit we);
    option.per_instance = 1;
    cp_be: coverpoint be {
      bins b0   = {4'h1};
      bins b1   = {4'h2};
      bins b2   = {4'h4};
      bins b3   = {4'h8};
      bins h0   = {4'h3};
      bins h1   = {4'hC};
      bins word = {4'hF};
    }
    cp_we: coverpoint we { bins rd = {0}; bins wr = {1}; }
    x_be_we: cross cp_be, cp_we;
  endgroup

  covergroup cg_slave_switch with function sample(bp_slave_e p, bp_slave_e c);
    option.per_instance = 1;
    cp_prev: coverpoint p {
      bins dsram = {BP_SLV_DSRAM};
      bins isram = {BP_SLV_ISRAM};
      bins apb   = {BP_SLV_APB};
      bins plic  = {BP_SLV_PLIC};
      bins clint = {BP_SLV_CLINT};
      bins dbg   = {BP_SLV_DBG};
      bins err   = {BP_SLV_ERR};
    }
    cp_cur: coverpoint c {
      bins dsram = {BP_SLV_DSRAM};
      bins isram = {BP_SLV_ISRAM};
      bins apb   = {BP_SLV_APB};
      bins plic  = {BP_SLV_PLIC};
      bins clint = {BP_SLV_CLINT};
      bins dbg   = {BP_SLV_DBG};
      bins err   = {BP_SLV_ERR};
    }
    x_switch: cross cp_prev, cp_cur;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_slave_rw     = new();
    cg_subword_be   = new();
    cg_slave_switch = new();
  endfunction

  function automatic bp_slave_e decode_slave(logic [31:0] a);
    if      ((a & 32'hFFFF_F000) == 32'h0000_0000) return BP_SLV_BOOTROM;
    else if ((a & 32'hFFFF_F000) == 32'h0001_0000) return BP_SLV_ISRAM;
    else if ((a & 32'hFFFF_F000) == 32'h0002_0000) return BP_SLV_DSRAM;
    else if ((a & 32'hFFFF_F000) == 32'h0003_0000) return BP_SLV_CTRL;
    else if ((a & 32'hFFFF_F000) == 32'h0005_0000) return BP_SLV_VERIFY;
    else if ((a & 32'hFFFF_0000) == 32'h0200_0000) return BP_SLV_CLINT;
    else if ((a & 32'hFFC0_0000) == 32'h0C00_0000) return BP_SLV_PLIC;
    else if ((a & 32'hFFFF_0000) == 32'h1A11_0000) return BP_SLV_DBG;
    else if ((a & 32'hF000_0000) == 32'h1000_0000) return BP_SLV_APB;
    else                                           return BP_SLV_ERR;
  endfunction

  function void write(obi_seq_item t);
    bp_slave_e cur;
    n_txns++;
    cur = decode_slave(t.addr);
    cg_slave_rw.sample(cur, t.we);
    if (cur == BP_SLV_DSRAM || cur == BP_SLV_ISRAM)
      cg_subword_be.sample(t.be, t.we);
    if (has_prev &&
        (prev_slv inside {BP_SLV_DSRAM, BP_SLV_ISRAM, BP_SLV_APB, BP_SLV_PLIC, BP_SLV_CLINT, BP_SLV_DBG, BP_SLV_ERR}) &&
        (cur      inside {BP_SLV_DSRAM, BP_SLV_ISRAM, BP_SLV_APB, BP_SLV_PLIC, BP_SLV_CLINT, BP_SLV_DBG, BP_SLV_ERR}))
      cg_slave_switch.sample(prev_slv, cur);
    prev_slv = cur;
    has_prev = 1'b1;
  endfunction

  function void report_phase(uvm_phase phase);
    real c1 = cg_slave_rw.get_coverage();
    real c2 = cg_subword_be.get_coverage();
    real c3 = cg_slave_switch.get_coverage();
    `uvm_info("BP_COV", "------------- 6.14 Backpressure Functional Coverage -------------", UVM_NONE)
    `uvm_info("BP_COV", $sformatf("  Total sampled OBI transactions : %0d", n_txns), UVM_NONE)
    `uvm_info("BP_COV", $sformatf("  Slave x R/W coverage           : %6.2f %%", c1), UVM_NONE)
    `uvm_info("BP_COV", $sformatf("  Sub-word BE x R/W coverage     : %6.2f %%", c2), UVM_NONE)
    `uvm_info("BP_COV", $sformatf("  Cross-slave switch coverage    : %6.2f %%", c3), UVM_NONE)
    if (c1 < 100.0 || c2 < 100.0 || c3 < 100.0)
      `uvm_error("BP_COV", "Backpressure functional coverage below 100%")
  endfunction
endclass

class soc_backpressure_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_backpressure_seq)

  virtual obi_if vif_obi;
  int n_checks;
  int n_fail;

  // Shadow arrays for DSRAM (0x2_0100..0x2_01FF) and ISRAM (0x1_0100..0x1_01FF)
  logic [31:0] dsram_ref[64];
  logic [31:0] isram_ref[64];

  localparam logic [31:0] UART_BASE  = 32'h1050_3000;
  localparam logic [31:0] TIMER_BASE = 32'h1050_1000;
  localparam logic [31:0] SPI2_BASE  = 32'h1050_2000;
  localparam logic [31:0] QSPI_BASE  = 32'h1050_0000;
  localparam logic [31:0] GPIO_BASE  = 32'h1060_0000;

  function new(string name = "soc_backpressure_seq");
    super.new(name);
  endfunction

  task xfer(logic [31:0] a, bit we, logic [3:0] be, logic [31:0] wd,
            output logic [31:0] rd, output bit err);
    obi_seq_item it = obi_seq_item::type_id::create("it");
    start_item(it);
    it.addr = a;
    it.we   = we;
    it.be   = be;
    it.data = wd;
    finish_item(it);
    rd  = it.data;
    err = it.err;
  endtask

  task check_rw(string tag, logic [31:0] a, bit we, logic [3:0] be, logic [31:0] wd,
                bit exp_err, bit chk_rd = 1'b0, logic [31:0] exp_rd = 32'h0);
    logic [31:0] rd;
    bit err;
    xfer(a, we, be, wd, rd, err);
    n_checks++;
    if (err !== exp_err) begin
      n_fail++;
      `uvm_error("BP_SEQ", $sformatf("[FAIL] %s %s %08h be=%h : err=%b exp=%b",
                                     tag, we ? "W" : "R", a, be, err, exp_err))
    end else if (!we && !exp_err && chk_rd && rd !== exp_rd) begin
      n_fail++;
      `uvm_error("BP_SEQ", $sformatf("[FAIL] %s R %08h : got=%08h exp=%08h",
                                     tag, a, rd, exp_rd))
    end
  endtask

  function automatic logic [31:0] apply_be(logic [31:0] old_v, logic [31:0] new_v, logic [3:0] be);
    logic [31:0] res = old_v;
    for (int b = 0; b < 4; b++)
      if (be[b]) res[8*b +: 8] = new_v[8*b +: 8];
    return res;
  endfunction

  task body();
    logic [31:0] rd;
    bit err;
    bp_slave_e targets[7] = '{BP_SLV_DSRAM, BP_SLV_ISRAM, BP_SLV_APB,
                              BP_SLV_PLIC,  BP_SLV_CLINT, BP_SLV_DBG, BP_SLV_ERR};
    logic [3:0] bes[7]    = '{4'hF, 4'h1, 4'h2, 4'h4, 4'h8, 4'h3, 4'hC};

    n_checks = 0;
    n_fail   = 0;

    // -------------------------------------------------------------------------
    // Phase 1: Initialize DSRAM & ISRAM shadow regions
    // -------------------------------------------------------------------------
    `uvm_info("BP_SEQ", "[Phase 1] Seeding DSRAM & ISRAM golden arrays...", UVM_LOW)
    for (int i = 0; i < 64; i++) begin
      dsram_ref[i] = 32'hD000_0000 ^ (i * 32'h0101_0101);
      isram_ref[i] = 32'hA000_0000 ^ (i * 32'h0202_0202);
      check_rw("seed DSRAM", 32'h0002_0100 + 4*i, 1, 4'hF, dsram_ref[i], 0);
      check_rw("seed ISRAM", 32'h0001_0100 + 4*i, 1, 4'hF, isram_ref[i], 0);
    end

    // -------------------------------------------------------------------------
    // Phase 2: Hit all slaves x R/W + all sub-word byte enables back-to-back
    // -------------------------------------------------------------------------
    `uvm_info("BP_SEQ", "[Phase 2] Exercising all slaves x R/W & sub-word BEs...", UVM_LOW)
    // BootROM R (ok) and W (err)
    check_rw("BootROM R", 32'h0000_0000, 0, 4'hF, 0, 0);
    check_rw("BootROM W", 32'h0000_0000, 1, 4'hF, 32'hDEAD_BEEF, 1);
    // CTRL R/W (CTRL1 ignored write, CTRL0 untouched=0)
    check_rw("CTRL0 R",   32'h0003_0000, 0, 4'hF, 0, 0, 1, 32'h0);
    check_rw("CTRL1 W",   32'h0003_000C, 1, 4'hF, 32'h0, 0);
    // VERIFY R/W (VERIFY_CTRL=0 safe write)
    check_rw("VERIFY R",  32'h0005_000C, 0, 4'hF, 0, 0, 1, 32'h0001_0044);
    check_rw("VERIFY W",  32'h0005_0000, 1, 4'hF, 32'h0, 0);
    // Unmapped error R & W
    check_rw("ERR R",     32'h2000_0000, 0, 4'hF, 0, 1);
    check_rw("ERR W",     32'h2000_0000, 1, 4'hF, 32'h1, 1);

    // Every sub-word BE read/write on DSRAM and ISRAM
    foreach (bes[k]) begin
      logic [31:0] pat = 32'h1357_9BDF ^ (k * 32'h1122_3344);
      dsram_ref[k] = apply_be(dsram_ref[k], pat, bes[k]);
      isram_ref[k] = apply_be(isram_ref[k], ~pat, bes[k]);
      check_rw("DSRAM BE W", 32'h0002_0100 + 4*k, 1, bes[k], pat, 0);
      check_rw("DSRAM BE R", 32'h0002_0100 + 4*k, 0, bes[k], 0, 0, 1, dsram_ref[k]);
      check_rw("ISRAM BE W", 32'h0001_0100 + 4*k, 1, bes[k], ~pat, 0);
      check_rw("ISRAM BE R", 32'h0001_0100 + 4*k, 0, bes[k], 0, 0, 1, isram_ref[k]);
    end

    // -------------------------------------------------------------------------
    // Phase 3: Cross-slave all-pairs matrix (back-to-back obi_demux switching)
    // -------------------------------------------------------------------------
    `uvm_info("BP_SEQ", "[Phase 3] Exhaustive 7x7 cross-slave switching matrix...", UVM_LOW)
    check_rw("SW APB SEED", TIMER_BASE + 32'h08, 1, 4'hF, 32'h0000_1234, 0);
    for (int i = 0; i < 7; i++) begin
      for (int j = 0; j < 7; j++) begin
        // Issue targets[i] followed immediately by targets[j]
        for (int s = 0; s < 2; s++) begin
          bp_slave_e slv = (s == 0) ? targets[i] : targets[j];
          int idx = (i * 7 + j + s) % 64;
          case (slv)
            BP_SLV_DSRAM: begin
              logic [31:0] wv = dsram_ref[idx] ^ 32'h0F0F_0F0F;
              if ((i + j + s) % 2 == 0) begin
                dsram_ref[idx] = wv;
                check_rw("SW DSRAM W", 32'h0002_0100 + 4*idx, 1, 4'hF, wv, 0);
              end else begin
                check_rw("SW DSRAM R", 32'h0002_0100 + 4*idx, 0, 4'hF, 0, 0, 1, dsram_ref[idx]);
              end
            end
            BP_SLV_ISRAM: begin
              logic [31:0] wv = isram_ref[idx] ^ 32'hF0F0_F0F0;
              if ((i + j + s) % 2 == 0) begin
                isram_ref[idx] = wv;
                check_rw("SW ISRAM W", 32'h0001_0100 + 4*idx, 1, 4'hF, wv, 0);
              end else begin
                check_rw("SW ISRAM R", 32'h0001_0100 + 4*idx, 0, 4'hF, 0, 0, 1, isram_ref[idx]);
              end
            end
            BP_SLV_APB: begin
              if ((i + j + s) % 2 == 0)
                check_rw("SW APB W", TIMER_BASE + 32'h08, 1, 4'hF, 32'h0000_1234, 0);
              else
                check_rw("SW APB R", TIMER_BASE + 32'h08, 0, 4'hF, 0, 0, 1, 32'h0000_1234);
            end
            BP_SLV_PLIC: begin
              if ((i + j + s) % 2 == 0)
                check_rw("SW PLIC W", 32'h0C00_0004, 1, 4'hF, 32'h2, 0);
              else
                check_rw("SW PLIC R", 32'h0C00_0004, 0, 4'hF, 0, 0);
            end
            BP_SLV_CLINT: begin
              if ((i + j + s) % 2 == 0)
                check_rw("SW CLINT W", 32'h0200_4000, 1, 4'hF, 32'hFFFF_FFFF, 0);
              else
                check_rw("SW CLINT R", 32'h0200_BFF8, 0, 4'hF, 0, 0);
            end
            BP_SLV_DBG: begin
              if ((i + j + s) % 2 == 0)
                check_rw("SW DBG W", 32'h1A11_0380, 1, 4'hF, 32'hABCD_0000 + i*16 + j, 0);
              else
                check_rw("SW DBG R", 32'h1A11_0380, 0, 4'hF, 0, 0);
            end
            BP_SLV_ERR: begin
              if ((i + j + s) % 2 == 0)
                check_rw("SW ERR W", 32'h2000_0004, 1, 4'hF, 32'h1, 1);
              else
                check_rw("SW ERR R", 32'h2000_0004, 0, 4'hF, 0, 1);
            end
            default: ;
          endcase
        end
      end
    end

    // -------------------------------------------------------------------------
    // Phase 4: Back-to-back APB bridge stress while peripherals run concurrently
    // -------------------------------------------------------------------------
    `uvm_info("BP_SEQ", "[Phase 4] Concurrent peripheral traffic + APB/OBI saturation...", UVM_LOW)
    // Start Timer 0 & Timer 1
    check_rw("T0 CMP",  TIMER_BASE + 32'h08, 1, 4'hF, 32'd5000, 0);
    check_rw("T0 CTRL", TIMER_BASE + 32'h04, 1, 4'hF, 32'h1,    0);
    check_rw("T1 CMP",  TIMER_BASE + 32'h18, 1, 4'hF, 32'd5000, 0);
    check_rw("T1 CTRL", TIMER_BASE + 32'h14, 1, 4'hF, 32'h1,    0);

    // Configure UART fast divisor and queue 6 TX bytes
    check_rw("UART DLAB1", UART_BASE + 32'h0C, 1, 4'hF, 32'h83, 0);
    check_rw("UART DLL",   UART_BASE + 32'h00, 1, 4'hF, 32'd4,  0);
    check_rw("UART DLM",   UART_BASE + 32'h04, 1, 4'hF, 32'd0,  0);
    check_rw("UART LCR",   UART_BASE + 32'h0C, 1, 4'hF, 32'h03, 0);
    for (int b = 0; b < 6; b++)
      check_rw("UART THR", UART_BASE + 32'h00, 1, 4'hF, 32'h41 + b, 0);

    // Start SPI2 transfer
    check_rw("SPI2 CLKDIV", SPI2_BASE + 32'h04, 1, 4'hF, 32'd2,         0);
    check_rw("SPI2 SPICMD", SPI2_BASE + 32'h08, 1, 4'hF, 32'h5A00_0000, 0);
    check_rw("SPI2 SPILEN", SPI2_BASE + 32'h10, 1, 4'hF, 32'h0020_0008, 0);
    check_rw("SPI2 TXFIFO", SPI2_BASE + 32'h18, 1, 4'hF, 32'hCAFE_BABE, 0);
    check_rw("SPI2 GO",     SPI2_BASE + 32'h00, 1, 4'hF, 32'h102,       0);

    // GPIO toggling + 200 tight randomized mixed-slave/BE/err accesses
    check_rw("GPIO DIR", GPIO_BASE + 32'h00, 1, 4'hF, 32'h0000_FFFF, 0);
    for (int iter = 0; iter < 200; iter++) begin
      int idx = iter % 64;
      case (iter % 8)
        0: begin
          logic [31:0] d = $urandom();
          logic [3:0]  be = bes[iter % 7];
          dsram_ref[idx] = apply_be(dsram_ref[idx], d, be);
          check_rw("RND DSRAM W", 32'h0002_0100 + 4*idx, 1, be, d, 0);
        end
        1: check_rw("RND DSRAM R", 32'h0002_0100 + 4*idx, 0, 4'hF, 0, 0, 1, dsram_ref[idx]);
        2: check_rw("RND GPIO W",  GPIO_BASE + 32'h0C, 1, 4'hF, iter[15:0], 0);
        3: check_rw("RND QSPI R",  QSPI_BASE + 32'h00, 0, 4'hF, 0, 0);
        4: check_rw("RND APB ERR", 32'h1050_5000, 1, 4'hF, 32'h1, 1);
        5: check_rw("RND UART LSR",UART_BASE + 32'h14, 0, 4'hF, 0, 0);
        6: check_rw("RND T0 VAL",  TIMER_BASE + 32'h00, 0, 4'hF, 0, 0);
        7: begin
          logic [31:0] d = $urandom();
          isram_ref[idx] = d;
          check_rw("RND ISRAM W", 32'h0001_0100 + 4*idx, 1, 4'hF, d, 0);
        end
      endcase
    end

    // Wait for SPI2 & UART to finish draining cleanly
    begin
      int poll = 0;
      do begin
        xfer(SPI2_BASE + 32'h00, 0, 4'hF, 0, rd, err);
        poll++;
      end while ((rd[0] !== 1'b1) && poll < 2000);
      n_checks++;
      if (rd[0] !== 1'b1 || err) begin
        n_fail++;
        `uvm_error("BP_SEQ", $sformatf("SPI2 failed to finish under bus stress (STATUS=%08h err=%b)", rd, err))
      end

      poll = 0;
      do begin
        xfer(UART_BASE + 32'h14, 0, 4'hF, 0, rd, err);
        poll++;
      end while ((rd[6] !== 1'b1) && poll < 5000);
      n_checks++;
      if (rd[6] !== 1'b1 || err) begin
        n_fail++;
        `uvm_error("BP_SEQ", $sformatf("UART failed to finish TX under bus stress (LSR=%08h err=%b)", rd, err))
      end
    end

    // Stop timers and verify full DSRAM/ISRAM integrity
    check_rw("T0 STOP", TIMER_BASE + 32'h04, 1, 4'hF, 32'h0, 0);
    check_rw("T1 STOP", TIMER_BASE + 32'h14, 1, 4'hF, 32'h0, 0);
    check_rw("T0 CLR",  TIMER_BASE + 32'h08, 1, 4'hF, 32'h0, 0);
    check_rw("T1 CLR",  TIMER_BASE + 32'h18, 1, 4'hF, 32'h0, 0);
    check_rw("GPIO CLR",GPIO_BASE  + 32'h00, 1, 4'hF, 32'h0, 0);

    for (int i = 0; i < 64; i++) begin
      check_rw("FINAL DSRAM", 32'h0002_0100 + 4*i, 0, 4'hF, 0, 0, 1, dsram_ref[i]);
      check_rw("FINAL ISRAM", 32'h0001_0100 + 4*i, 0, 4'hF, 0, 0, 1, isram_ref[i]);
    end
  endtask
endclass

class sentinel_soc_vip_backpressure_test extends sentinel_soc_vip_base_test;
  `uvm_component_utils(sentinel_soc_vip_backpressure_test)

  soc_bp_cov           cov;
  SpiEnvConfig         spi_cfg;
  SpiEnv               spi_env;
  virtual SpiInterface vif_spi;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    spi_fd_error_catcher fd_catcher;
    use_uart_env = 0; // test transmits UART traffic at fast sim divisor
    super.build_phase(phase);
    fd_catcher = new();
    uvm_report_cb::add(null, fd_catcher);

    if (!uvm_config_db#(virtual SpiInterface)::get(this, "", "vif_spi", vif_spi))
      `uvm_fatal("BP_TEST", "vif_spi not found in config_db")

    spi_cfg = SpiEnvConfig::type_id::create("spi_cfg");
    spi_cfg.noOfSlaves = 1;
    spi_cfg.spiSlaveAgentConfig = new[1];
    spi_cfg.spiMasterAgentConfig = SpiMasterAgentConfig::type_id::create("spiMasterAgentConfig");
    spi_cfg.spiMasterAgentConfig.isActive       = UVM_PASSIVE;
    spi_cfg.spiMasterAgentConfig.spiMode        = operationModesEnum'(CPOL0_CPHA0);
    spi_cfg.spiMasterAgentConfig.shiftDirection = shiftDirectionEnum'(MSB_FIRST);
    spi_cfg.spiSlaveAgentConfig[0] = SpiSlaveAgentConfig::type_id::create("spiSlaveAgentConfig0");
    spi_cfg.spiSlaveAgentConfig[0].isActive       = UVM_ACTIVE;
    spi_cfg.spiSlaveAgentConfig[0].hasCoverage    = 1;
    spi_cfg.spiSlaveAgentConfig[0].spiMode        = operationModesEnum'(CPOL0_CPHA0);
    spi_cfg.spiSlaveAgentConfig[0].shiftDirection = shiftDirectionEnum'(MSB_FIRST);
    uvm_config_db#(SpiEnvConfig)::set(this, "*", "SpiEnvConfig", spi_cfg);
    uvm_config_db#(SpiMasterAgentConfig)::set(this, "spi_env.spiMasterAgent", "SpiMasterAgentConfig", spi_cfg.spiMasterAgentConfig);
    uvm_config_db#(SpiSlaveAgentConfig)::set(this, "spi_env.spiSlaveAgent[0]", "SpiSlaveAgentConfig", spi_cfg.spiSlaveAgentConfig[0]);
    spi_env = SpiEnv::type_id::create("spi_env", this);
    uvm_config_db#(virtual SpiInterface)::set(this, "spi_env.*", "vif", vif_spi);

    cov = soc_bp_cov::type_id::create("bp_cov", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    cpu_agent.monitor.ap.connect(cov.analysis_export);
  endfunction

  task run_phase(uvm_phase phase);
    soc_backpressure_seq seq;
    phase.raise_objection(this);

    wait (vif_obi.rst_ni === 1'b1);
    repeat (5) @(posedge vif_obi.clk_i);

    fork
      begin : SPI2_SLAVE_RESPONDER
        forever begin
          SpiSlaveFdCpol0Cpha0Seq slave_seq;
          slave_seq = SpiSlaveFdCpol0Cpha0Seq::type_id::create("slave_seq");
          slave_seq.start(spi_env.spiSlaveAgent[0].spiSlaveSequencer);
        end
      end
    join_none

    `uvm_info("BP_TEST", "--- 6.14 Backpressure & cross-slave stress test ---", UVM_LOW)
    seq = soc_backpressure_seq::type_id::create("seq");
    seq.vif_obi = vif_obi;
    seq.start(cpu_agent.sequencer);

    if (seq.n_fail == 0)
      `uvm_info("BP_TEST", $sformatf(">>> BACKPRESSURE TEST PASSED: %0d checks <<<", seq.n_checks), UVM_LOW)
    else
      `uvm_error("BP_TEST", $sformatf(">>> BACKPRESSURE TEST FAILED: %0d of %0d checks <<<", seq.n_fail, seq.n_checks))

    repeat (20) @(posedge vif_obi.clk_i);
    disable fork;
    phase.drop_objection(this);
  endtask
endclass

