// =============================================================================
// soc_rand_stress_test.sv -- Checklist 6.8 (Random Bus Stress, nocore mode)
//
// Constrained-random OBI bus stress test across final_soc_top:
//   1. Two interleaved UVM worker streams competing on cpu_agent.sequencer
//      to create realistic multi-master-like address/slave/latency contention
//      while Timer0, Timer1, UART, and SPI2 run concurrently.
//   2. Randomized target selection across all 14 SoC decode targets:
//      DSRAM, ISRAM, BootROM (R=ok, W=err), CTRL, VERIFY, CLINT, PLIC,
//      APB UART, APB SPI2, APB QSPI, APB Timer, APB GPIO, Debug Module,
//      and unmapped/hole addresses (err=1).
//   3. Randomized word/half/byte enables (4'hF/3/C/1/2/4/8), randomized
//      inter-transaction gaps (0/1/2/3-5 cycles), burst runs vs cross-slave
//      hops, and forced same-word address hazards (RAW/WAW/WAR/RAR).
//   4. Byte-accurate 256-word DSRAM + 256-word ISRAM shadow scoreboard plus
//      post-stress full memory integrity scrub.
//   5. 100% functional coverage collector (soc_rand_cov).
//
// Run: cd verif/vip_verif && make test T=sentinel_soc_vip_rand_stress_test
// =============================================================================

typedef enum int {
  RND_SLV_DSRAM   = 0,
  RND_SLV_ISRAM   = 1,
  RND_SLV_BOOTROM = 2,
  RND_SLV_CTRL    = 3,
  RND_SLV_VERIFY  = 4,
  RND_SLV_CLINT   = 5,
  RND_SLV_PLIC    = 6,
  RND_SLV_UART    = 7,
  RND_SLV_SPI2    = 8,
  RND_SLV_QSPI    = 9,
  RND_SLV_TIMER   = 10,
  RND_SLV_GPIO    = 11,
  RND_SLV_DBG     = 12,
  RND_SLV_ERR     = 13
} rnd_slave_e;

typedef enum int {
  RND_HAZ_NONE = 0,
  RND_HAZ_RAW  = 1,
  RND_HAZ_WAW  = 2,
  RND_HAZ_WAR  = 3,
  RND_HAZ_RAR  = 4
} rnd_hazard_e;

// Random stimulus descriptor
class soc_rand_txn_cfg extends uvm_object;
  `uvm_object_utils(soc_rand_txn_cfg)

  rand rnd_slave_e  target;
  rand bit          we;
  rand logic [3:0]  be;
  rand logic [31:0] wdata;
  rand int unsigned word_off;
  rand int unsigned gap_cyc;
  rand bit          repeat_word;

  constraint c_target_dist {
    target dist {
      RND_SLV_DSRAM   := 22,
      RND_SLV_ISRAM   := 22,
      RND_SLV_BOOTROM := 4,
      RND_SLV_CTRL    := 4,
      RND_SLV_VERIFY  := 4,
      RND_SLV_CLINT   := 4,
      RND_SLV_PLIC    := 4,
      RND_SLV_UART    := 5,
      RND_SLV_SPI2    := 4,
      RND_SLV_QSPI    := 4,
      RND_SLV_TIMER   := 5,
      RND_SLV_GPIO    := 5,
      RND_SLV_DBG     := 5,
      RND_SLV_ERR     := 8
    };
  }

  constraint c_be_legal {
    be dist {
      4'hF := 30,
      4'h3 := 12,
      4'hC := 12,
      4'h1 := 12,
      4'h2 := 12,
      4'h4 := 11,
      4'h8 := 11
    };
  }

  constraint c_gap {
    gap_cyc dist {
      0     := 45,
      1     := 20,
      2     := 15,
      [3:5] := 20
    };
  }

  constraint c_word_off { word_off < 128; }
  constraint c_hazard   { repeat_word dist { 1 := 30, 0 := 70 }; }

  function new(string name = "soc_rand_txn_cfg");
    super.new(name);
  endfunction
endclass

// Functional coverage collector for 6.8
class soc_rand_cov extends uvm_subscriber #(obi_seq_item);
  `uvm_component_utils(soc_rand_cov)

  int n_txns = 0;

  covergroup cg_rand_slave_rw with function sample(rnd_slave_e slv, bit we);
    option.per_instance = 1;
    cp_slv: coverpoint slv;
    cp_we:  coverpoint we { bins rd = {0}; bins wr = {1}; }
    x_slv_we: cross cp_slv, cp_we;
  endgroup

  covergroup cg_rand_be with function sample(bit [3:0] be, bit we);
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

  covergroup cg_rand_hazard with function sample(rnd_hazard_e haz);
    option.per_instance = 1;
    cp_haz: coverpoint haz {
      bins raw = {RND_HAZ_RAW};
      bins waw = {RND_HAZ_WAW};
      bins war = {RND_HAZ_WAR};
      bins rar = {RND_HAZ_RAR};
    }
  endgroup

  covergroup cg_rand_gap with function sample(int unsigned gap);
    option.per_instance = 1;
    cp_gap: coverpoint gap {
      bins back2back = {0};
      bins short_gap = {[1:2]};
      bins med_gap   = {[3:5]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_rand_slave_rw = new();
    cg_rand_be       = new();
    cg_rand_hazard   = new();
    cg_rand_gap      = new();
  endfunction

  function automatic rnd_slave_e decode_slave(logic [31:0] a);
    if      ((a & 32'hFFFF_F000) == 32'h0000_0000) return RND_SLV_BOOTROM;
    else if ((a & 32'hFFFF_E000) == 32'h0001_0000) return RND_SLV_ISRAM;
    else if ((a & 32'hFFFF_F000) == 32'h0002_0000) return RND_SLV_DSRAM;
    else if ((a & 32'hFFFF_F000) == 32'h0003_0000) return RND_SLV_CTRL;
    else if ((a & 32'hFFFF_F000) == 32'h0005_0000) return RND_SLV_VERIFY;
    else if ((a & 32'hFFFF_0000) == 32'h0200_0000) begin
      if (a == 32'h0200_0008) return RND_SLV_ERR;
      return RND_SLV_CLINT;
    end
    else if ((a & 32'hFFC0_0000) == 32'h0C00_0000) begin
      if (a == 32'h0C00_0100) return RND_SLV_ERR;
      return RND_SLV_PLIC;
    end
    else if ((a & 32'hFFFF_F000) == 32'h1050_0000) return RND_SLV_QSPI;
    else if ((a & 32'hFFFF_F000) == 32'h1050_1000) return RND_SLV_TIMER;
    else if ((a & 32'hFFFF_F000) == 32'h1050_2000) return RND_SLV_SPI2;
    else if ((a & 32'hFFFF_F000) == 32'h1050_3000) return RND_SLV_UART;
    else if ((a & 32'hFFFF_F000) == 32'h1060_0000) return RND_SLV_GPIO;
    else if ((a & 32'hFFFF_F000) == 32'h1A11_0000) return RND_SLV_DBG;
    else                                           return RND_SLV_ERR;
  endfunction

  function void write(obi_seq_item t);
    rnd_slave_e cur;
    n_txns++;
    cur = decode_slave(t.addr);
    cg_rand_slave_rw.sample(cur, t.we);
    if (cur == RND_SLV_DSRAM || cur == RND_SLV_ISRAM)
      cg_rand_be.sample(t.be, t.we);
  endfunction

  function void sample_meta(rnd_hazard_e haz, int unsigned gap);
    if (haz != RND_HAZ_NONE) cg_rand_hazard.sample(haz);
    cg_rand_gap.sample(gap);
  endfunction

  function void report_phase(uvm_phase phase);
    real c1 = cg_rand_slave_rw.get_coverage();
    real c2 = cg_rand_be.get_coverage();
    real c3 = cg_rand_hazard.get_coverage();
    real c4 = cg_rand_gap.get_coverage();
    `uvm_info("RND_COV", "------------- 6.8 Random Bus Stress Functional Coverage -------------", UVM_NONE)
    `uvm_info("RND_COV", $sformatf("  Total sampled OBI transactions : %0d", n_txns), UVM_NONE)
    `uvm_info("RND_COV", $sformatf("  All-Slave x R/W coverage       : %6.2f %%", c1), UVM_NONE)
    `uvm_info("RND_COV", $sformatf("  Sub-word BE x R/W coverage     : %6.2f %%", c2), UVM_NONE)
    `uvm_info("RND_COV", $sformatf("  RAM Address Hazard coverage    : %6.2f %%", c3), UVM_NONE)
    `uvm_info("RND_COV", $sformatf("  Inter-Txn Gap coverage         : %6.2f %%", c4), UVM_NONE)
    if (c1 < 100.0 || c2 < 100.0 || c3 < 100.0 || c4 < 100.0)
      `uvm_error("RND_COV", "Random bus stress functional coverage below 100%")
  endfunction
endclass

// Worker sequence owning a disjoint 128-word RAM partition + shared safe targets
class soc_rand_worker_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_rand_worker_seq)

  virtual obi_if vif_obi;
  soc_rand_cov   cov;
  int            stream_id = 0;
  int            num_txns  = 800;
  int            run_mode  = 0; // 0 = random worker, 1 = setup_periph, 2 = teardown_periph
  int            n_checks  = 0;
  int            n_fail    = 0;

  logic [31:0]   dsram_ref[128];
  logic [31:0]   isram_ref[128];

  localparam logic [31:0] QSPI_BASE  = 32'h1050_0000;
  localparam logic [31:0] TIMER_BASE = 32'h1050_1000;
  localparam logic [31:0] SPI2_BASE  = 32'h1050_2000;
  localparam logic [31:0] UART_BASE  = 32'h1050_3000;
  localparam logic [31:0] GPIO_BASE  = 32'h1060_0000;
  localparam logic [31:0] PLIC_BASE  = 32'h0C00_0000;
  localparam logic [31:0] CLINT_BASE = 32'h0200_0000;
  localparam logic [31:0] DBG_BASE   = 32'h1A11_0000;

  function new(string name = "soc_rand_worker_seq");
    super.new(name);
  endfunction

  function automatic logic [31:0] apply_be(logic [31:0] old_v, logic [31:0] new_v, logic [3:0] be);
    logic [31:0] res = old_v;
    for (int b = 0; b < 4; b++)
      if (be[b]) res[8*b +: 8] = new_v[8*b +: 8];
    return res;
  endfunction

  function automatic logic [31:0] ram_base(bit is_isram);
    return (is_isram ? 32'h0001_0100 : 32'h0002_0100) + (stream_id * 32'h0000_0200);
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
      `uvm_error("RND_SEQ", $sformatf("[S%0d FAIL] %s %s %08h be=%h : err=%b exp=%b",
                                      stream_id, tag, we ? "W" : "R", a, be, err, exp_err))
    end else if (!we && !exp_err && chk_rd && rd !== exp_rd) begin
      n_fail++;
      `uvm_error("RND_SEQ", $sformatf("[S%0d FAIL] %s R %08h : got=%08h exp=%08h",
                                      stream_id, tag, a, rd, exp_rd))
    end
  endtask

  task body();
    soc_rand_txn_cfg cfg = soc_rand_txn_cfg::type_id::create("cfg");
    logic [31:0] err_pool[11] = '{
      32'h0000_1000, 32'h0001_2000, 32'h0002_1000, 32'h0003_1000,
      32'h0004_0000, 32'h0005_1000, 32'h0006_0000, 32'h0200_0008,
      32'h0C00_0100, 32'h1050_5000, 32'hFFFF_FFFC
    };

    int unsigned last_ram_idx = 0;
    bit          last_ram_isram = 1'b0;
    bit          last_ram_we = 1'b0;
    bit          has_last_ram = 1'b0;

    if (run_mode == 1) begin
      check_rw("CFG_T0_CMP",  32'h1050_1008, 1, 4'hF, 32'h2000, 0);
      check_rw("CFG_T0_CTRL", 32'h1050_1004, 1, 4'hF, 32'h1,    0);
      check_rw("CFG_T1_CMP",  32'h1050_1018, 1, 4'hF, 32'h2000, 0);
      check_rw("CFG_T1_CTRL", 32'h1050_1014, 1, 4'hF, 32'h1,    0);
      check_rw("CFG_U_DLAB1", 32'h1050_300C, 1, 4'hF, 32'h83,   0);
      check_rw("CFG_U_DLL",   32'h1050_3000, 1, 4'hF, 32'd4,    0);
      check_rw("CFG_U_DLM",   32'h1050_3004, 1, 4'hF, 32'd0,    0);
      check_rw("CFG_U_LCR",   32'h1050_300C, 1, 4'hF, 32'h03,   0);
      check_rw("CFG_GPIO_DIR",32'h1060_0000, 1, 4'hF, 32'hFFFF, 0);
      check_rw("CFG_SPI2_DIV",32'h1050_2004, 1, 4'hF, 32'd2,         0);
      check_rw("CFG_SPI2_CMD",32'h1050_2008, 1, 4'hF, 32'h5A00_0000, 0);
      check_rw("CFG_SPI2_LEN",32'h1050_2010, 1, 4'hF, 32'h0020_0008, 0);
      check_rw("CFG_SPI2_TX", 32'h1050_2018, 1, 4'hF, 32'hDEAD_C0DE, 0);
      check_rw("CFG_SPI2_GO", 32'h1050_2000, 1, 4'hF, 32'h102,       0);
      return;
    end else if (run_mode == 2) begin
      check_rw("STOP_T0",     32'h1050_1004, 1, 4'hF, 32'h0, 0);
      check_rw("STOP_T1",     32'h1050_1014, 1, 4'hF, 32'h0, 0);
      check_rw("CLR_GPIO",    32'h1060_000C, 1, 4'hF, 32'h0, 0);
      check_rw("CLR_CLINT_LO",32'h0200_4000, 1, 4'hF, 32'hFFFF_FFFF, 0);
      check_rw("END_DSRAM",   32'h0002_0FFC, 1, 4'hF, 32'hFEED_FACE, 0);
      check_rw("END_DSRAM_R", 32'h0002_0FFC, 0, 4'hF, 0, 0, 1, 32'hFEED_FACE);
      check_rw("END_ISRAM",   32'h0001_1FFC, 1, 4'hF, 32'hCAFE_1234, 0);
      check_rw("END_ISRAM_R", 32'h0001_1FFC, 0, 4'hF, 0, 0, 1, 32'hCAFE_1234);
      return;
    end

    // Seed disjoint DSRAM & ISRAM slices
    for (int i = 0; i < 128; i++) begin
      dsram_ref[i] = (32'hD000_0000 | (stream_id << 24)) ^ (i * 32'h0101_0101);
      isram_ref[i] = (32'hA000_0000 | (stream_id << 24)) ^ (i * 32'h0202_0202);
      check_rw("SEED_D", ram_base(0) + 4*i, 1, 4'hF, dsram_ref[i], 0);
      check_rw("SEED_I", ram_base(1) + 4*i, 1, 4'hF, isram_ref[i], 0);
    end

    // Main constrained-random loop
    for (int iter = 0; iter < num_txns; iter++) begin
      rnd_hazard_e haz = RND_HAZ_NONE;
      logic [31:0] addr;
      int unsigned idx;

      if (!cfg.randomize())
        `uvm_fatal("RND_SEQ", "soc_rand_txn_cfg randomize failed")

      repeat (cfg.gap_cyc) @(posedge vif_obi.clk_i);

      if ((cfg.target == RND_SLV_DSRAM || cfg.target == RND_SLV_ISRAM) &&
          has_last_ram && cfg.repeat_word) begin
        cfg.target = last_ram_isram ? RND_SLV_ISRAM : RND_SLV_DSRAM;
        idx        = last_ram_idx;
        if      ( last_ram_we && !cfg.we) haz = RND_HAZ_RAW;
        else if ( last_ram_we &&  cfg.we) haz = RND_HAZ_WAW;
        else if (!last_ram_we &&  cfg.we) haz = RND_HAZ_WAR;
        else                              haz = RND_HAZ_RAR;
      end else begin
        idx = cfg.word_off;
      end

      cov.sample_meta(haz, cfg.gap_cyc);

      case (cfg.target)
        RND_SLV_DSRAM: begin
          addr = ram_base(0) + 4*idx;
          if (cfg.we) begin
            dsram_ref[idx] = apply_be(dsram_ref[idx], cfg.wdata, cfg.be);
            check_rw("RND_D_W", addr, 1, cfg.be, cfg.wdata, 0);
          end else begin
            check_rw("RND_D_R", addr, 0, cfg.be, 0, 0, 1, dsram_ref[idx]);
          end
          last_ram_isram = 1'b0;
          last_ram_idx   = idx;
          last_ram_we    = cfg.we;
          has_last_ram   = 1'b1;
        end

        RND_SLV_ISRAM: begin
          addr = ram_base(1) + 4*idx;
          if (cfg.we) begin
            isram_ref[idx] = apply_be(isram_ref[idx], cfg.wdata, cfg.be);
            check_rw("RND_I_W", addr, 1, cfg.be, cfg.wdata, 0);
          end else begin
            check_rw("RND_I_R", addr, 0, cfg.be, 0, 0, 1, isram_ref[idx]);
          end
          last_ram_isram = 1'b1;
          last_ram_idx   = idx;
          last_ram_we    = cfg.we;
          has_last_ram   = 1'b1;
        end

        RND_SLV_BOOTROM: begin
          addr = 32'h0000_0000 + 4*(cfg.wdata[9:0]);
          if (cfg.we)
            check_rw("RND_ROM_W", addr, 1, 4'hF, cfg.wdata, 1);
          else
            check_rw("RND_ROM_R", addr, 0, 4'hF, 0, 0);
        end

        RND_SLV_CTRL: begin
          if (cfg.we)
            check_rw("RND_CTRL1_W", 32'h0003_000C, 1, 4'hF, 32'h0, 0);
          else
            check_rw("RND_CTRL0_R", 32'h0003_0000, 0, 4'hF, 0, 0, 1, 32'h0);
        end

        RND_SLV_VERIFY: begin
          if (cfg.we)
            check_rw("RND_VER_W", 32'h0005_0000, 1, 4'hF, 32'h0, 0);
          else
            check_rw("RND_VER_R", 32'h0005_000C, 0, 4'hF, 0, 0, 1, 32'h0001_0044);
        end

        RND_SLV_CLINT: begin
          if (cfg.we)
            check_rw("RND_CLINT_W", CLINT_BASE + 32'h4000, 1, 4'hF, {16'hFFFF, cfg.wdata[15:0]}, 0);
          else
            check_rw("RND_CLINT_R", CLINT_BASE + ((cfg.wdata[0]) ? 32'hBFF8 : 32'h0000), 0, 4'hF, 0, 0);
        end

        RND_SLV_PLIC: begin
          logic [31:0] p_addr = PLIC_BASE + 32'h04 + 4*(cfg.wdata[2:0] % 5);
          if (cfg.we)
            check_rw("RND_PLIC_W", p_addr, 1, 4'hF, {29'h0, cfg.wdata[2:0]}, 0);
          else
            check_rw("RND_PLIC_R", p_addr, 0, 4'hF, 0, 0);
        end

        RND_SLV_UART: begin
          if (cfg.we) begin
            if (cfg.wdata[2:0] == 3'h0)
              check_rw("RND_UART_TX", UART_BASE + 32'h00, 1, 4'hF, 32'h41 + cfg.wdata[7:4], 0);
            else
              check_rw("RND_UART_SCR", UART_BASE + 32'h1C, 1, 4'hF, {24'h0, cfg.wdata[7:0]}, 0);
          end else begin
            check_rw("RND_UART_LSR", UART_BASE + 32'h14, 0, 4'hF, 0, 0);
          end
        end

        RND_SLV_SPI2: begin
          if (cfg.we)
            check_rw("RND_SPI2_W", SPI2_BASE + 32'h04, 1, 4'hF, {24'h0, 6'h0, cfg.wdata[1:0]} + 32'd2, 0);
          else
            check_rw("RND_SPI2_R", SPI2_BASE + 32'h04, 0, 4'hF, 0, 0);
        end

        RND_SLV_QSPI: begin
          if (cfg.we)
            check_rw("RND_QSPI_W", QSPI_BASE + 32'h04, 1, 4'hF, {24'h0, 6'h0, cfg.wdata[1:0]} + 32'd2, 0);
          else
            check_rw("RND_QSPI_R", QSPI_BASE + 32'h04, 0, 4'hF, 0, 0);
        end

        RND_SLV_TIMER: begin
          logic [31:0] t_off = (stream_id == 0) ? 32'h08 : 32'h18;
          if (cfg.we)
            check_rw("RND_TMR_W", TIMER_BASE + t_off, 1, 4'hF, {16'h0, cfg.wdata[15:0]} | 32'h100, 0);
          else
            check_rw("RND_TMR_R", TIMER_BASE + t_off - 32'h08, 0, 4'hF, 0, 0);
        end

        RND_SLV_GPIO: begin
          if (cfg.we)
            check_rw("RND_GPIO_W", GPIO_BASE + 32'h0C, 1, 4'hF, {16'h0, cfg.wdata[15:0]}, 0);
          else
            check_rw("RND_GPIO_R", GPIO_BASE + 32'h0C, 0, 4'hF, 0, 0);
        end

        RND_SLV_DBG: begin
          logic [31:0] dbg_addr = DBG_BASE + ((stream_id == 0) ? 32'h380 : 32'h384);
          if (cfg.we)
            check_rw("RND_DBG_W", dbg_addr, 1, 4'hF, cfg.wdata, 0);
          else
            check_rw("RND_DBG_R", dbg_addr, 0, 4'hF, 0, 0);
        end

        RND_SLV_ERR: begin
          addr = err_pool[cfg.wdata[15:0] % 11];
          check_rw("RND_ERR", addr, cfg.we, 4'hF, cfg.wdata, 1);
        end

        default: ;
      endcase
    end

    // Final full memory integrity scrub on this worker's DSRAM & ISRAM slices
    for (int i = 0; i < 128; i++) begin
      check_rw("SCRUB_D", ram_base(0) + 4*i, 0, 4'hF, 0, 0, 1, dsram_ref[i]);
      check_rw("SCRUB_I", ram_base(1) + 4*i, 0, 4'hF, 0, 0, 1, isram_ref[i]);
    end
  endtask
endclass

class sentinel_soc_vip_rand_stress_test extends sentinel_soc_vip_base_test;
  `uvm_component_utils(sentinel_soc_vip_rand_stress_test)

  soc_rand_cov         cov;
  SpiEnvConfig         spi_cfg;
  SpiEnv               spi_env;
  virtual SpiInterface vif_spi;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    spi_fd_error_catcher fd_catcher;
    use_uart_env = 0;
    super.build_phase(phase);
    fd_catcher = new();
    uvm_report_cb::add(null, fd_catcher);

    if (!uvm_config_db#(virtual SpiInterface)::get(this, "", "vif_spi", vif_spi))
      `uvm_fatal("RND_TEST", "vif_spi not found in config_db")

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

    cov = soc_rand_cov::type_id::create("rand_cov", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    cpu_agent.monitor.ap.connect(cov.analysis_export);
  endfunction

  task run_phase(uvm_phase phase);
    soc_rand_worker_seq s0, s1;
    int total_checks, total_fails;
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

    s0 = soc_rand_worker_seq::type_id::create("s0");
    s0.vif_obi   = vif_obi;
    s0.cov       = cov;
    s0.stream_id = 0;
    s0.num_txns  = 900;

    s1 = soc_rand_worker_seq::type_id::create("s1");
    s1.vif_obi   = vif_obi;
    s1.cov       = cov;
    s1.stream_id = 1;
    s1.num_txns  = 900;

    // One-time setup & teardown via proper UVM sequence start
    begin : RUN_SEQ
      soc_rand_worker_seq cfg_seq = soc_rand_worker_seq::type_id::create("cfg_seq");
      soc_rand_worker_seq end_seq = soc_rand_worker_seq::type_id::create("end_seq");
      cfg_seq.vif_obi  = vif_obi;
      cfg_seq.cov      = cov;
      cfg_seq.run_mode = 1;
      cfg_seq.start(cpu_agent.sequencer);

      `uvm_info("RND_TEST", "--- 6.8 Starting dual interleaved constrained-random OBI streams (1800+ txns) ---", UVM_LOW)
      fork
        s0.start(cpu_agent.sequencer);
        s1.start(cpu_agent.sequencer);
      join

      end_seq.vif_obi  = vif_obi;
      end_seq.cov      = cov;
      end_seq.run_mode = 2;
      end_seq.start(cpu_agent.sequencer);
      total_checks = cfg_seq.n_checks + s0.n_checks + s1.n_checks + end_seq.n_checks;
      total_fails  = cfg_seq.n_fail   + s0.n_fail   + s1.n_fail   + end_seq.n_fail;
    end

    if (total_fails == 0)
      `uvm_info("RND_TEST", $sformatf(">>> RANDOM BUS STRESS PASSED: %0d checks across dual streams <<<", total_checks), UVM_LOW)
    else
      `uvm_error("RND_TEST", $sformatf(">>> RANDOM BUS STRESS FAILED: %0d of %0d checks <<<", total_fails, total_checks))

    repeat (20) @(posedge vif_obi.clk_i);
    disable fork;
    phase.drop_objection(this);
  endtask
endclass
