// =============================================================================
// soc_plic_test.sv -- Dedicated PLIC (plic_top) verification test
//
// Accountable: Vibhu
// DUT:         final_soc_top.u_plic (rtl/Interrupts/plic/)
// Base addr:   0x0C00_0000 (4 MB OBI window, SEL_PLIC)
// Config:      N_SOURCE = 12, N_TARGET = 1, MAX_PRIO = 3 (PRIOW = 2), le_i = 0
// Connected:   1=UART, 2=SPI2, 3=QSPI, 4=GPIO, 5=Timer, 8=DIFT (others tied 0)
//
// Phases:
//   1. Reset defaults, PRIO0 RAZ/WI, and empty claim returns 0
//   2. Priority 0 masking (prio=0 must NEVER interrupt even when thr=0)
//   3. Full 4x4 Priority x Threshold matrix (prio 0..3 x thr 0..3), including
//      thr=3 (MAX_PRIO) which catches the rv_plic_target max_prio wrap bug
//   4. 3-source simultaneous arbitration & lowest-ID tie-breaking
//   5. Gateway active (ia) suppression while level IRQ stays high, wrong/OOB
//      complete IDs ignored, and immediate re-pend on complete while still high
//   6. Unmapped offsets (R & W) and RO PENDING write error
// =============================================================================

class soc_plic_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_plic_seq)

  virtual irq_mon_if vif_irq;
  virtual gpio_if    vif_gpio;

  int n_checks;
  int n_fail;

  localparam logic [31:0] PLIC_PRIO = 32'h0C00_0000;  // + 4*id (0..12)
  localparam logic [31:0] PLIC_PEND = 32'h0C00_1000;
  localparam logic [31:0] PLIC_EN   = 32'h0C00_2000;
  localparam logic [31:0] PLIC_THR  = 32'h0C20_0000;
  localparam logic [31:0] PLIC_CC   = 32'h0C20_0004;

  localparam logic [31:0] UART      = 32'h1050_3000;
  localparam logic [31:0] SPI2      = 32'h1050_2000;
  localparam logic [31:0] TIMER     = 32'h1050_1000;
  localparam logic [31:0] GPIO      = 32'h1060_0000;

  localparam int ID_UART = 1, ID_SPI2 = 2, ID_GPIO = 4, ID_TIMER = 5;

  // Functional coverage: full 4x4 priority x threshold matrix
  covergroup cg_plic_prio_thr with function sample(logic [1:0] prio, logic [1:0] thr, bit eip);
    option.per_instance = 1;
    cp_prio : coverpoint prio { bins p[] = {[0:3]}; }
    cp_thr  : coverpoint thr  { bins t[] = {[0:3]}; }
    cp_eip  : coverpoint eip;
    x_pt    : cross cp_prio, cp_thr;
  endgroup

  covergroup cg_plic_cc with function sample(bit is_complete, logic [3:0] id);
    option.per_instance = 1;
    cp_op : coverpoint is_complete {
      bins claim    = {1'b0};
      bins complete = {1'b1};
    }
    // IDs returned by a claim in THIS test (QSPI=3 / DIFT=8 claims are covered in `irq`)
    cp_claim_id : coverpoint id iff (!is_complete) {
      bins none  = {4'd0};
      bins uart  = {4'd1};
      bins spi2  = {4'd2};
      bins gpio  = {4'd4};
      bins timer = {4'd5};
    }
    // Every possible complete ID: 0, connected, unconnected (6,7,9..12), out of range (13..15)
    cp_complete_id : coverpoint id iff (is_complete) {
      bins ids[] = {[0:15]};
    }
  endgroup

  function new(string name = "soc_plic_seq");
    super.new(name);
    cg_plic_prio_thr = new();
    cg_plic_cc       = new();
  endfunction

  // ------------------------------------------------------------------ helpers
  task bus(logic [31:0] a, bit we, logic [31:0] wd, output logic [31:0] rdata, output bit err);
    obi_seq_item it;
    it = obi_seq_item::type_id::create("it");
    start_item(it);
    it.addr = a;
    it.we   = we;
    it.be   = 4'hF;
    it.data = wd;
    finish_item(it);
    rdata = it.data;
    err   = it.err;
  endtask

  task wr(logic [31:0] a, logic [31:0] wd);
    logic [31:0] unused;
    bit          err;
    bus(a, 1'b1, wd, unused, err);
    check(err === 1'b0, $sformatf("W %08h wd=%08h err=0", a, wd));
  endtask

  task rd(logic [31:0] a, output logic [31:0] rdata);
    bit err;
    bus(a, 1'b0, 32'h0, rdata, err);
    check(err === 1'b0, $sformatf("R %08h err=0 (rdata=%08h)", a, rdata));
  endtask

  task cycles(int n);
    repeat (n) @(posedge vif_irq.clk_i);
  endtask

  function void check(bit ok, string what);
    n_checks++;
    if (ok) `uvm_info("PLIC", $sformatf("[PASS] %s", what), UVM_MEDIUM)
    else begin
      n_fail++;
      `uvm_error("PLIC", $sformatf("[FAIL] %s", what))
    end
  endfunction

  // Peripheral trigger / quiesce helpers (matching soc_irq_test.sv)
  task trigger(int id);
    case (id)
      ID_UART: begin
        wr(UART + 32'h0C, 32'h03);         // LCR: 8N1, DLAB = 0
        wr(UART + 32'h04, 32'h02);         // IER: THRE -> level-high irq_uart
      end
      ID_SPI2: begin
        wr(SPI2 + 32'h24, 32'h8000_0800);  // INTCFG: TX threshold 0 -> 1-cycle pulse
      end
      ID_GPIO: begin
        vif_gpio.drv_val[0] = 1'b0;
        vif_gpio.drv_en[0]  = 1'b1;
        wr(GPIO + 32'h00, 32'h0);          // PADDIR: inputs
        wr(GPIO + 32'h04, 32'h1);          // GPIOEN: pin 0
        wr(GPIO + 32'h1C, 32'hFFFF_FFFD);  // INTTYPE0: pin 0 rising edge
        wr(GPIO + 32'h20, 32'hFFFF_FFFF);
        cycles(10);
        wr(GPIO + 32'h18, 32'h1);          // INTEN: pin 0
        cycles(5);
        vif_gpio.drv_val[0] = 1'b1;        // rising edge -> 1-cycle pulse
      end
      ID_TIMER: begin
        wr(TIMER + 32'h08, 32'd20);        // CMP = 20
        wr(TIMER + 32'h04, 32'h1);         // CTRL: enable
      end
      default: ;
    endcase
    cycles(60);
  endtask

  task quiesce(int id);
    logic [31:0] d;
    case (id)
      ID_UART: begin
        wr(UART + 32'h04, 32'h00);
        rd(UART + 32'h08, d);
      end
      ID_SPI2: begin
        wr(SPI2 + 32'h24, 32'h0);
        rd(SPI2 + 32'h28, d);
      end
      ID_GPIO: begin
        wr(GPIO + 32'h18, 32'h0);
        rd(GPIO + 32'h24, d);
        vif_gpio.drv_en[0] = 1'b0;
      end
      ID_TIMER: begin
        wr(TIMER + 32'h04, 32'h0);
        wr(TIMER + 32'h08, 32'h0);
      end
      default: ;
    endcase
    cycles(10);
  endtask

  task claim_id(output logic [31:0] id);
    rd(PLIC_CC, id);
    cg_plic_cc.sample(1'b0, id[3:0]);
  endtask

  task complete_id(logic [3:0] id);
    wr(PLIC_CC, {28'h0, id});
    cg_plic_cc.sample(1'b1, id);
  endtask

  // ------------------------------------------------------------------ Phase 1
  task phase1_reset_and_empty_claim();
    logic [31:0] d;
    `uvm_info("PLIC", "=== Phase 1: Reset defaults, PRIO0 RAZ/WI, empty claim ===", UVM_LOW)
    check(vif_irq.irq_external === 1'b0, "post-reset irq_external == 0");
    rd(PLIC_PEND, d);
    check(d === 32'h0, $sformatf("PENDING reset == 0 (got %08h)", d));
    rd(PLIC_EN, d);
    check(d === 32'h0, $sformatf("ENABLE reset == 0 (got %08h)", d));
    rd(PLIC_THR, d);
    check(d === 32'h0, $sformatf("THRESHOLD reset == 0 (got %08h)", d));

    // Source 0 priority is reserved (RAZ/WI)
    wr(PLIC_PRIO, 32'h0000_0003);
    rd(PLIC_PRIO, d);
    check(d === 32'h0, $sformatf("PRIO0 RAZ/WI == 0 (got %08h)", d));

    // Claim when nothing is pending returns 0
    claim_id(d);
    check(d === 32'h0 && vif_irq.irq_external === 1'b0,
          $sformatf("empty claim returns 0 (got %0d)", d));
  endtask

  // ------------------------------------------------------------------ Phase 2
  task phase2_prio_zero_masking();
    logic [31:0] d;
    `uvm_info("PLIC", "=== Phase 2: Priority 0 masking (never interrupt) ===", UVM_LOW)
    wr(PLIC_THR, 32'h0);
    wr(PLIC_PRIO + 4*ID_TIMER, 32'h0);
    wr(PLIC_EN, 32'h1 << ID_TIMER);
    trigger(ID_TIMER);

    rd(PLIC_PEND, d);
    check(d[ID_TIMER] === 1'b1, "Timer pending bit set even when prio=0");
    check(vif_irq.irq_external === 1'b0, "prio=0 source masked (irq_external=0 when thr=0)");
    claim_id(d);
    check(d === 32'h0, $sformatf("claim returns 0 when only prio=0 source pending (got %0d)", d));

    // Raise priority to 1 -> now interrupts and can be claimed
    wr(PLIC_PRIO + 4*ID_TIMER, 32'h1);
    cycles(5);
    check(vif_irq.irq_external === 1'b1, "raising prio 0->1 asserts irq_external");
    claim_id(d);
    check(d == ID_TIMER, $sformatf("claim returns Timer ID %0d (got %0d)", ID_TIMER, d));
    quiesce(ID_TIMER);
    complete_id(ID_TIMER[3:0]);
    cycles(10);
    wr(PLIC_EN, 32'h0);
    wr(PLIC_PRIO + 4*ID_TIMER, 32'h0);
  endtask

  // ------------------------------------------------------------------ Phase 3
  task phase3_prio_threshold_matrix();
    logic [31:0] d;
    `uvm_info("PLIC", "=== Phase 3: Full 4x4 Priority x Threshold sweep (incl. thr=3 MAX_PRIO) ===", UVM_LOW)

    // Latch SPI2 pending (one-shot pulse)
    wr(PLIC_EN, 32'h0);
    wr(PLIC_THR, 32'h0);
    trigger(ID_SPI2);
    quiesce(ID_SPI2);
    rd(PLIC_PEND, d);
    check(d[ID_SPI2] === 1'b1, "SPI2 pending bit latched");

    wr(PLIC_EN, 32'h1 << ID_SPI2);
    for (int p = 0; p <= 3; p++) begin
      wr(PLIC_PRIO + 4*ID_SPI2, p);
      for (int t = 0; t <= 3; t++) begin
        bit exp_eip = (p > t);
        wr(PLIC_THR, t);
        cycles(4);
        cg_plic_prio_thr.sample(p[1:0], t[1:0], vif_irq.irq_external);
        check(vif_irq.irq_external === exp_eip,
              $sformatf("prio=%0d, thr=%0d -> irq_external=%b (expected %b)",
                        p, t, vif_irq.irq_external, exp_eip));
      end
    end

    // Cleanly claim & complete SPI2
    wr(PLIC_PRIO + 4*ID_SPI2, 32'h1);
    wr(PLIC_THR, 32'h0);
    cycles(4);
    claim_id(d);
    check(d == ID_SPI2, $sformatf("cleanup claim SPI2 (got %0d)", d));
    complete_id(ID_SPI2[3:0]);
    cycles(10);
    wr(PLIC_EN, 32'h0);
    wr(PLIC_PRIO + 4*ID_SPI2, 32'h0);
  endtask

  // ------------------------------------------------------------------ Phase 4
  task phase4_multi_source_arbitration();
    logic [31:0] c1, c2, c3, c4, d;
    `uvm_info("PLIC", "=== Phase 4: 3-source arbitration & tie-breaking ===", UVM_LOW)

    wr(PLIC_EN, 32'h0);
    wr(PLIC_THR, 32'h0);
    wr(PLIC_PRIO + 4*ID_SPI2,  32'h1);
    wr(PLIC_PRIO + 4*ID_GPIO,  32'h3);
    wr(PLIC_PRIO + 4*ID_TIMER, 32'h3);

    trigger(ID_SPI2);
    trigger(ID_GPIO);
    trigger(ID_TIMER);

    wr(PLIC_EN, (32'h1 << ID_SPI2) | (32'h1 << ID_GPIO) | (32'h1 << ID_TIMER));
    cycles(5);

    // Expected order: GPIO (ID 4, prio 3) -> Timer (ID 5, prio 3) -> SPI2 (ID 2, prio 1) -> 0
    claim_id(c1);
    quiesce(ID_GPIO);
    complete_id(c1[3:0]);
    cycles(5);

    claim_id(c2);
    quiesce(ID_TIMER);
    complete_id(c2[3:0]);
    cycles(5);

    claim_id(c3);
    quiesce(ID_SPI2);
    complete_id(c3[3:0]);
    cycles(5);

    claim_id(c4);

    check(c1 == ID_GPIO && c2 == ID_TIMER && c3 == ID_SPI2 && c4 == 0,
          $sformatf("3-source order: %0d -> %0d -> %0d -> %0d (expected %0d -> %0d -> %0d -> 0)",
                    c1, c2, c3, c4, ID_GPIO, ID_TIMER, ID_SPI2));

    rd(PLIC_PEND, d);
    check(d === 32'h0 && vif_irq.irq_external === 1'b0, "all 3 sources cleared after complete");

    wr(PLIC_EN, 32'h0);
    wr(PLIC_PRIO + 4*ID_SPI2,  32'h0);
    wr(PLIC_PRIO + 4*ID_GPIO,  32'h0);
    wr(PLIC_PRIO + 4*ID_TIMER, 32'h0);
  endtask

  // ------------------------------------------------------------------ Phase 5
  task phase5_gateway_active_and_retrigger();
    logic [31:0] d;
    `uvm_info("PLIC", "=== Phase 5: Gateway ia suppression, wrong/OOB complete, level re-pend ===", UVM_LOW)

    wr(PLIC_THR, 32'h0);
    wr(PLIC_PRIO + 4*ID_UART, 32'h2);
    wr(PLIC_EN, 32'h1 << ID_UART);
    trigger(ID_UART);   // level-high irq_uart stays asserted until quiesced

    check(vif_irq.irq_external === 1'b1, "UART level IRQ asserts irq_external");
    claim_id(d);
    check(d == ID_UART, $sformatf("first UART claim returns %0d (got %0d)", ID_UART, d));

    // Keep UART level IRQ HIGH (do NOT quiesce yet) -> ia=1 must suppress re-pending
    cycles(20);
    rd(PLIC_PEND, d);
    check(d[ID_UART] === 1'b0 && vif_irq.irq_external === 1'b0,
          "while ia=1 (uncompleted), persistent level IRQ does not re-pend");

    // Wrong complete ID (2) and out-of-range ID (15) must NOT clear UART's ia bit
    complete_id(4'd2);
    complete_id(4'd15);
    cycles(10);
    rd(PLIC_PEND, d);
    check(d[ID_UART] === 1'b0 && vif_irq.irq_external === 1'b0,
          "wrong/OOB complete IDs do not release UART gateway");

    // Sweep EVERY other complete ID (0, connected, unconnected 6/7/9..12, OOB 13..15):
    // none may release UART's gateway, and none may corrupt pending/irq state.
    for (int cid = 0; cid <= 15; cid++) begin
      if (cid == ID_UART) continue;
      complete_id(cid[3:0]);
    end
    cycles(10);
    rd(PLIC_PEND, d);
    check(d[ID_UART] === 1'b0 && vif_irq.irq_external === 1'b0,
          "completing every ID except UART (0,2..15) leaves UART gateway active");

    // Complete UART while irq_uart is STILL high -> must immediately re-pend!
    complete_id(ID_UART[3:0]);
    cycles(5);
    rd(PLIC_PEND, d);
    check(d[ID_UART] === 1'b1 && vif_irq.irq_external === 1'b1,
          "complete with level IRQ still high immediately re-pends");

    // Final claim, quiesce, complete
    claim_id(d);
    check(d == ID_UART, $sformatf("second UART claim returns %0d (got %0d)", ID_UART, d));
    quiesce(ID_UART);
    complete_id(ID_UART[3:0]);
    cycles(10);
    rd(PLIC_PEND, d);
    check(d === 32'h0 && vif_irq.irq_external === 1'b0, "UART cleanly cleared after quiesce + complete");

    wr(PLIC_EN, 32'h0);
    wr(PLIC_PRIO + 4*ID_UART, 32'h0);
  endtask

  // ------------------------------------------------------------------ Phase 6
  task phase6_errors();
    logic [31:0] rdata;
    bit          err;
    logic [31:0] bad_addrs[4] = '{32'h0C00_0034, 32'h0C00_0100, 32'h0C00_2004, 32'h0C20_0008};

    `uvm_info("PLIC", "=== Phase 6: Unmapped offsets (R & W) & RO PENDING write error ===", UVM_LOW)

    // Write to RO PENDING register must return bus error
    bus(PLIC_PEND, 1'b1, 32'hFFFF_FFFF, rdata, err);
    check(err === 1'b1, "Write to RO PLIC_PEND returns err=1");

    foreach (bad_addrs[i]) begin
      bus(bad_addrs[i], 1'b0, 32'h0, rdata, err);
      check(err === 1'b1 && rdata === 32'h0,
            $sformatf("Unmapped R %08h: err=%b rdata=%08h", bad_addrs[i], err, rdata));
      bus(bad_addrs[i], 1'b1, 32'hDEAD_BEEF, rdata, err);
      check(err === 1'b1,
            $sformatf("Unmapped W %08h: err=%b", bad_addrs[i], err));
    end
  endtask

  // ------------------------------------------------------------------ body
  task body();
    n_checks = 0;
    n_fail   = 0;

    phase1_reset_and_empty_claim();
    phase2_prio_zero_masking();
    phase3_prio_threshold_matrix();
    phase4_multi_source_arbitration();
    phase5_gateway_active_and_retrigger();
    phase6_errors();

    `uvm_info("PLIC", $sformatf("Functional coverage: cg_plic_prio_thr=%.1f%%, cg_plic_cc=%.1f%%",
                                cg_plic_prio_thr.get_coverage(), cg_plic_cc.get_coverage()), UVM_LOW)
  endtask
endclass

class sentinel_soc_vip_plic_test extends sentinel_soc_vip_base_test;
  `uvm_component_utils(sentinel_soc_vip_plic_test)

  virtual irq_mon_if vif_irq;
  virtual gpio_if    vif_gpio;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual irq_mon_if)::get(this, "", "vif_irq", vif_irq))
      `uvm_fatal("PLIC", "vif_irq not found in config_db")
    if (!uvm_config_db#(virtual gpio_if)::get(this, "", "vif_gpio", vif_gpio))
      `uvm_fatal("PLIC", "vif_gpio not found in config_db")
  endfunction

  task run_phase(uvm_phase phase);
    soc_plic_seq seq;
    phase.raise_objection(this);

    wait (vif_obi.rst_ni === 1'b1);
    repeat (10) @(posedge vif_obi.clk_i);

    `uvm_info("PLIC", "--- Starting dedicated PLIC verification test ---", UVM_LOW)
    seq = soc_plic_seq::type_id::create("seq");
    seq.vif_irq  = vif_irq;
    seq.vif_gpio = vif_gpio;
    seq.start(cpu_agent.sequencer);

    if (seq.n_fail == 0)
      `uvm_info("PLIC", $sformatf(">>> PLIC TEST PASSED: %0d checks <<<", seq.n_checks), UVM_LOW)
    else
      `uvm_error("PLIC", $sformatf(">>> PLIC TEST FAILED: %0d of %0d checks <<<", seq.n_fail, seq.n_checks))

    repeat (20) @(posedge vif_obi.clk_i);
    phase.drop_objection(this);
  endtask
endclass
