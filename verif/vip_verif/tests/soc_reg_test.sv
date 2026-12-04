// =============================================================================
// soc_reg_test.sv -- register test (checklist 6.2) + register field coverage
// (checklist 6.3), no-core mode.
//
//   make test T=sentinel_soc_vip_reg_test        (from verif/vip_verif)
//
// Every register in soc_reg_map.sv is
//   1. read after reset and compared with its reset value,
//   2. exercised by access type:
//        RW  write FFFFFFFF / 00000000 / A5A5A5A5 / 5A5A5A5A, read each back,
//            restore the reset value
//        RO  write, read back: still the reset value (and the expected bus
//            response: PLIC PENDING answers a write with a bus error)
//        WO  write, read: returns its fixed read value
//   3. plus directed checks for the special ones: UART divisor latches behind
//      DLAB, THR really transmits (LSR.TEMT 0 -> 1), IIR/FCR share an address,
//      SPI TXFIFO push shows in STATUS, GPIO PADOUTSET/CLR, CLINT mtime counts,
//      timer CMP write clears VALUE, VALUE counts when enabled and wraps from
//      FFFFFFFF even when stopped (PULP IP behaviour), CTRL1 cannot
//      fake boot_done, CTRL0 ISRAM lock is sticky and blocks ISRAM writes.
//   4. mode sweeps that drive the 6.3 covergroups (soc_reg_cov.sv) to 100 %,
//      each write read back.
// PASS = 0 failed checks and every covergroup at 100 %.
// =============================================================================

class soc_regs_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_regs_seq)

  soc_reg_map map;
  int         n_checks;
  int         n_fail;
  int         reg_fails[int];     // register id -> failed checks

  localparam logic [31:0] UART  = 32'h1050_3000;
  localparam logic [31:0] ISRAM = 32'h0001_0000;

  function new(string name = "soc_regs_seq");
    super.new(name);
  endfunction

  // ----------------------------------------------------------------- bus access
  task xfer(logic [31:0] a, bit we, logic [31:0] wd, output logic [31:0] rd, output bit err);
    obi_seq_item it;
    it = obi_seq_item::type_id::create("it");
    start_item(it);
    it.addr = a;
    it.we   = we;
    it.be   = 4'hF;
    it.data = wd;
    finish_item(it);
    rd  = it.data;
    err = it.err;
  endtask

  function void result(int id, string what, bit ok, string detail);
    n_checks++;
    if (ok) begin
      `uvm_info("REG", $sformatf("[PASS] %-40s %s", what, detail), UVM_HIGH)
    end else begin
      n_fail++;
      if (id >= 0) reg_fails[id] = reg_fails.exists(id) ? reg_fails[id] + 1 : 1;
      `uvm_error("REG", $sformatf("[FAIL] %-40s %s", what, detail))
    end
  endfunction

  // write, check the bus response
  task w(int id, string what, logic [31:0] a, logic [31:0] d, bit exp_err = 1'b0);
    logic [31:0] rd;
    bit          err;
    xfer(a, 1'b1, d, rd, err);
    result(id, what, err === exp_err, $sformatf("W %08h <= %08h : err=%b (expected %b)", a, d, err, exp_err));
  endtask

  // read, compare under mask (mask 0 = only the bus response is checked)
  task r(int id, string what, logic [31:0] a, logic [31:0] exp, logic [31:0] mask = 32'hFFFF_FFFF);
    logic [31:0] rd;
    bit          err;
    xfer(a, 1'b0, 32'h0, rd, err);
    result(id, what, err === 1'b0 && (rd & mask) === (exp & mask),
           $sformatf("R %08h => %08h : expected %08h (mask %08h), err=%b", a, rd, exp, mask, err));
  endtask

  task rd_raw(logic [31:0] a, output logic [31:0] v);
    bit err;
    xfer(a, 1'b0, 32'h0, v, err);
  endtask

  // write + read back
  task wr(soc_reg_def g, logic [31:0] d, logic [31:0] exp, logic [31:0] mask);
    w(g.id, {g.full_name(), " write"}, g.addr, d);
    r(g.id, {g.full_name(), " read-back"}, g.addr, exp, mask);
  endtask

  function soc_reg_def R_(string block, string rname);
    return map.get(block, rname);
  endfunction

  // ----------------------------------------------------------------- main
  task body();
    n_checks = 0;
    n_fail   = 0;
    reset_values();
    access_types();
    directed();
    mode_sweeps();
    isram_lock_last();
  endtask

  // 1. Reset values (before anything is written)
  task reset_values();
    soc_reg_def g;
    `uvm_info("REG", "--- 1. reset values ---", UVM_LOW)
    foreach (map.regs[i]) begin
      g = map.regs[i];
      if (g.banked) continue;                       // DLL / DLM: in directed()
      r(g.id, {g.full_name(), " reset"}, g.addr, g.reset, g.chk_mask);
    end
  endtask

  // 2. Generic checks by access type
  task access_types();
    soc_reg_def  g;
    logic [31:0] pats[4];
    logic [31:0] rd;
    pats = '{32'hFFFF_FFFF, 32'h0000_0000, 32'hA5A5_A5A5, 32'h5A5A_5A5A};
    `uvm_info("REG", "--- 2. access types (RW / RO / WO) ---", UVM_LOW)
    foreach (map.regs[i]) begin
      g = map.regs[i];
      case (g.kind)
        REG_RW: begin
          pats[0] = g.ones;                         // FFFFFFFF unless the map says otherwise
          foreach (pats[p])
            wr(g, pats[p], (pats[p] & g.rw_mask) | (g.reset & ~g.rw_mask), g.chk_mask);
          w(g.id, {g.full_name(), " restore"}, g.addr, g.reset);
        end
        REG_RO: begin
          w(g.id, {g.full_name(), " write (RO)"}, g.addr, g.wval, g.werr);
          r(g.id, {g.full_name(), " unchanged"}, g.addr, g.reset, g.chk_mask);
        end
        REG_WO: begin
          w(g.id, {g.full_name(), " write (WO)"}, g.addr, g.wval);
          r(g.id, {g.full_name(), " read value"}, g.addr, g.reset, g.chk_mask);
        end
        REG_VOL: begin
          rd_raw(g.addr, rd);
          w(g.id, {g.full_name(), " write"}, g.addr, g.wval);
        end
        default: ;
      endcase
    end
  endtask

  // 3. Directed checks for the special registers
  task directed();
    soc_reg_def  g, dll, dlm, lcr, lsr, iir, st, cmp, val, ctl;
    logic [31:0] v, t0;
    int          n;
    logic [7:0]  dp[4];
    string       blks[2];
    `uvm_info("REG", "--- 3. directed checks ---", UVM_LOW)

    // UART divisor latches behind LCR.DLAB, and the IER / DLM sharing of +0x04
    dll = R_("UART", "DLL");
    dlm = R_("UART", "DLM");
    lcr = R_("UART", "LCR");
    lsr = R_("UART", "LSR");
    iir = R_("UART", "IIR_FCR");
    w(lcr.id, "UART LCR DLAB=1", lcr.addr, 32'h80);
    r(dll.id, "UART.DLL reset", dll.addr, 32'h0, 32'hFF);
    r(dlm.id, "UART.DLM reset", dlm.addr, 32'h0, 32'hFF);
    dp = '{8'hFF, 8'h00, 8'hA5, 8'h5A};
    foreach (dp[k]) begin
      wr(dll, {24'h0, dp[k]},  {24'h0, dp[k]},  32'hFF);
      wr(dlm, {24'h0, ~dp[k]}, {24'h0, ~dp[k]}, 32'hFF);
    end
    w(dlm.id, "UART.DLM = 0x5A", dlm.addr, 32'h5A);
    w(lcr.id, "UART LCR DLAB=0", lcr.addr, 32'h00);
    r(R_("UART", "IER").id, "UART +0x04 with DLAB=0 is IER, not DLM", UART + 32'h4, 32'h0, 32'hFF);

    // THR transmits: divisor 0x10, write a byte, LSR.TEMT drops, then returns
    w(lcr.id, "UART LCR DLAB=1", lcr.addr, 32'h80);
    w(dll.id, "UART.DLL = 0x10", dll.addr, 32'h10);
    w(dlm.id, "UART.DLM = 0", dlm.addr, 32'h00);
    w(lcr.id, "UART LCR 8N1", lcr.addr, 32'h03);
    g = R_("UART", "RBR_THR");
    w(g.id, "UART.THR write 0x55", g.addr, 32'h55);
    r(lsr.id, "UART.LSR TEMT=0 while sending", lsr.addr, 32'h00, 32'h40);
    n = 0;
    do begin
      rd_raw(lsr.addr, v);
      n++;
    end while (v[6] !== 1'b1 && n < 5000);
    result(lsr.id, "UART.LSR TEMT=1 after the byte left", v[6] === 1'b1,
           $sformatf("LSR=%02h after %0d polls", v[7:0], n));

    // RBR read with an empty receiver: bus OK (value not defined)
    r(g.id, "UART.RBR read (empty)", g.addr, 32'h0, 32'h0);

    // IIR (read) and FCR (write) share +0x08: IIR keeps its FIFO marker 0xC_
    r(iir.id, "UART.IIR read", iir.addr, 32'hC0, 32'hF0);
    w(iir.id, "UART.FCR write (clear FIFOs)", iir.addr, 32'h06);
    r(iir.id, "UART.IIR after FCR write", iir.addr, 32'hC0, 32'hF0);
    w(lcr.id, "UART LCR = 0", lcr.addr, 32'h00);

    // SPI TXFIFO push is counted in STATUS[28:24]
    blks = '{"QSPI", "SPI2"};
    foreach (blks[k]) begin
      g  = R_(blks[k], "TXFIFO");
      st = R_(blks[k], "STATUS");
      r(g.id,  {blks[k], ".TXFIFO read = 0"}, g.addr, 32'h0);
      w(g.id,  {blks[k], ".TXFIFO push"}, g.addr, 32'hA5);
      r(st.id, {blks[k], ".STATUS: 1 word in TX FIFO, idle"}, st.addr, 32'h0100_0001);
    end

    // GPIO PADOUTSET / PADOUTCLR
    g = R_("GPIO", "PADOUT");
    w(g.id, "GPIO.PADOUT = 0", g.addr, 32'h0);
    w(R_("GPIO", "PADOUTSET").id, "GPIO.PADOUTSET F00F", R_("GPIO", "PADOUTSET").addr, 32'h0000_F00F);
    r(g.id, "GPIO.PADOUT after SET", g.addr, 32'h0000_F00F);
    w(R_("GPIO", "PADOUTCLR").id, "GPIO.PADOUTCLR 000F", R_("GPIO", "PADOUTCLR").addr, 32'h0000_000F);
    r(g.id, "GPIO.PADOUT after CLR", g.addr, 32'h0000_F000);
    r(R_("GPIO", "PADOUTSET").id, "GPIO.PADOUTSET reads 0", R_("GPIO", "PADOUTSET").addr, 32'h0);
    r(R_("GPIO", "PADOUTCLR").id, "GPIO.PADOUTCLR reads 0", R_("GPIO", "PADOUTCLR").addr, 32'h0);
    w(g.id, "GPIO.PADOUT restore", g.addr, 32'h0);

    // CLINT mtime: writable, and counts
    g = R_("CLINT", "MTIME_HI");
    w(g.id, "CLINT.MTIME_HI = 0", g.addr, 32'h0);
    g = R_("CLINT", "MTIME_LO");
    w(g.id, "CLINT.MTIME_LO = 1000_0000", g.addr, 32'h1000_0000);
    rd_raw(g.addr, v);
    result(g.id, "CLINT.MTIME_LO counts from the written value",
           v >= 32'h1000_0000 && v < 32'h1000_0000 + 500, $sformatf("read %08h", v));
    rd_raw(g.addr, t0);
    result(g.id, "CLINT.MTIME_LO keeps counting", t0 > v, $sformatf("%08h then %08h", v, t0));
    g = R_("CLINT", "MTIME_HI");
    w(g.id, "CLINT.MTIME_HI = 1234", g.addr, 32'h0000_1234);
    r(g.id, "CLINT.MTIME_HI read-back", g.addr, 32'h0000_1234);

    // Timer: writing CMP clears VALUE; VALUE counts when enabled
    val = R_("TIMER", "T0_VALUE");
    cmp = R_("TIMER", "T0_CMP");
    ctl = R_("TIMER", "T0_CTRL");
    w(val.id, "TIMER.T0_VALUE = 100", val.addr, 32'h100);
    r(val.id, "TIMER.T0_VALUE read-back", val.addr, 32'h100);
    w(cmp.id, "TIMER.T0_CMP = 5000", cmp.addr, 32'h5000);
    r(val.id, "TIMER.T0_VALUE cleared by the CMP write", val.addr, 32'h0);
    w(ctl.id, "TIMER.T0_CTRL enable", ctl.addr, 32'h1);
    repeat (5) rd_raw(val.addr, v);
    result(val.id, "TIMER.T0_VALUE counts when enabled", v != 0 && v < 32'h5000, $sformatf("VALUE=%08h", v));
    w(ctl.id, "TIMER.T0_CTRL disable", ctl.addr, 32'h0);
    w(cmp.id, "TIMER.T0_CMP restore", cmp.addr, 32'h0);
    // PULP apb_timer: VALUE == FFFFFFFF overflows and clears even when stopped
    w(val.id, "TIMER.T0_VALUE = FFFFFFFF (stopped)", val.addr, 32'hFFFF_FFFF);
    r(val.id, "TIMER.T0_VALUE wrapped to 0 (overflow)", val.addr, 32'h0);

    // CTRL1 (boot_done_set) was written with 1 in step 2: boot_done must
    // still be 0 -- software cannot fake the hardware boot hand-over
    g = R_("CTRL", "CTRL1");
    w(g.id, "CTRL.CTRL1 write 1 again", g.addr, 32'h1);
    r(R_("CTRL", "BOOT_STATUS").id, "CTRL.BOOT_STATUS still 0 (HW boot_done)", R_("CTRL", "BOOT_STATUS").addr, 32'h0);
    w(g.id, "CTRL.CTRL1 write 0", g.addr, 32'h0);
    r(-1, "CTRL block unmapped offset 0x10 reads DEADBEEF", 32'h0003_0010, 32'hDEAD_BEEF);
  endtask

  // 4. Mode sweeps for the 6.3 covergroups (every write read back)
  task mode_sweeps();
    soc_reg_def  g, lcr, ier, iir, dll, dlm;
    string       blks[2];
    logic [31:0] v;
    logic [7:0]  dv[3];
    `uvm_info("REG", "--- 4. mode sweeps (6.3 field coverage) ---", UVM_LOW)

    // UART LCR: all 256 values (frame formats, stick parity, break, DLAB)
    lcr = R_("UART", "LCR");
    for (int i = 0; i < 256; i++) wr(lcr, i, i, 32'hFF);
    w(lcr.id, "UART.LCR restore", lcr.addr, 32'h0);
    // IER: all 16 enable combinations
    ier = R_("UART", "IER");
    for (int i = 0; i < 16; i++) wr(ier, i, i, 32'hFF);
    w(ier.id, "UART.IER restore", ier.addr, 32'h0);
    // FCR: RX clear x TX clear x trigger level (write-only)
    iir = R_("UART", "IIR_FCR");
    for (int t = 0; t < 4; t++)
      for (int c = 0; c < 4; c++)
        w(iir.id, "UART.FCR mode", iir.addr, (t << 6) | (c << 1));
    w(iir.id, "UART.FCR restore", iir.addr, 32'h0);
    rd_raw(iir.addr, v);   // clear a pending THRE indication
    // Divisor: zero / low / high on both latches
    dll = R_("UART", "DLL");
    dlm = R_("UART", "DLM");
    w(lcr.id, "UART LCR DLAB=1", lcr.addr, 32'h80);
    dv = '{8'h00, 8'h05, 8'h40};
    foreach (dv[k]) begin
      wr(dll, dv[k], dv[k], 32'hFF);
      wr(dlm, dv[k], dv[k], 32'hFF);
    end
    w(dll.id, "UART.DLL restore", dll.addr, 32'h0);
    w(dlm.id, "UART.DLM restore", dlm.addr, 32'h0);
    w(lcr.id, "UART LCR DLAB=0", lcr.addr, 32'h00);

    // SPI (both instances): INTCFG modes, lengths, clock divider
    blks = '{"QSPI", "SPI2"};
    foreach (blks[b]) begin
      g = R_(blks[b], "INTCFG");
      for (int en = 0; en < 2; en++)
        for (int cn = 0; cn < 2; cn++)
          for (int th = 0; th < 4; th++) begin
            v = (en << 31) | (cn << 30) | ((th & 1) ? 32'h3 : 32'h0) | ((th & 2) ? 32'h300 : 32'h0);
            wr(g, v, v, g.rw_mask);
          end
      w(g.id, {blks[b], ".INTCFG restore"}, g.addr, 32'h0);
      g = R_(blks[b], "SPILEN");
      for (int m = 0; m < 8; m++) begin
        v = ((m & 1) ? 32'h0000_0008 : 32'h0) | ((m & 2) ? 32'h0000_1800 : 32'h0) | ((m & 4) ? 32'h0020_0000 : 32'h0);
        wr(g, v, v, g.rw_mask);
      end
      w(g.id, {blks[b], ".SPILEN restore"}, g.addr, 32'h0);
      g = R_(blks[b], "CLKDIV");
      wr(g, 32'h00, 32'h00, 32'hFF);
      wr(g, 32'h05, 32'h05, 32'hFF);
      wr(g, 32'h40, 32'h40, 32'hFF);
      w(g.id, {blks[b], ".CLKDIV restore"}, g.addr, 32'h0);
    end

    // Timers: enable x prescaler, both timers
    for (int t = 0; t < 2; t++) begin
      g = R_("TIMER", $sformatf("T%0d_CTRL", t));
      for (int en = 0; en < 2; en++)
        for (int pre = 0; pre < 8; pre++) begin
          v = (pre << 3) | en;
          wr(g, v, v, 32'hFFFF_FFFF);
        end
      w(g.id, {g.full_name(), " restore"}, g.addr, 32'h0);
    end
    // GPIO, PLIC and CLINT fields are fully covered by the step-2 patterns
  endtask

  // 5. CTRL0 ISRAM lock: write-1-to-set, sticky until reset, blocks ISRAM writes.
  //    Last, because it cannot be undone without a reset.
  task isram_lock_last();
    soc_reg_def g;
    g = R_("CTRL", "CTRL0");
    `uvm_info("REG", "--- 5. CTRL0 ISRAM lock (sticky) ---", UVM_LOW)
    w(g.id, "CTRL.CTRL0 write 0", g.addr, 32'h0);
    r(g.id, "CTRL.CTRL0 still unlocked", g.addr, 32'h0);
    w(-1, "ISRAM write before lock", ISRAM, 32'h1234_ABCD);
    r(-1, "ISRAM read-back before lock", ISRAM, 32'h1234_ABCD);
    w(g.id, "CTRL.CTRL0 lock = 1", g.addr, 32'h1);
    r(g.id, "CTRL.CTRL0 reads 1", g.addr, 32'h1);
    r(R_("CTRL", "STATUS0").id, "CTRL.STATUS0.isram_locked = 1", R_("CTRL", "STATUS0").addr, 32'h2, 32'h2);
    w(g.id, "CTRL.CTRL0 write 0 (no effect)", g.addr, 32'h0);
    r(g.id, "CTRL.CTRL0 still 1 (sticky)", g.addr, 32'h1);
    w(-1, "ISRAM write while locked -> bus error", ISRAM, 32'h0BAD_0BAD, 1'b1);
    r(-1, "ISRAM unchanged while locked", ISRAM, 32'h1234_ABCD);
  endtask
endclass

class sentinel_soc_vip_reg_test extends sentinel_soc_vip_base_test;
  `uvm_component_utils(sentinel_soc_vip_reg_test)

  soc_reg_cov cov;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    use_uart_env = 0;      // the test transmits one UART byte at its own baud rate
    super.build_phase(phase);
    cov = soc_reg_cov::type_id::create("reg_cov", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    cpu_agent.monitor.ap.connect(cov.analysis_export);
  endfunction

  task run_phase(uvm_phase phase);
    soc_regs_seq seq;
    soc_reg_def  g;
    phase.raise_objection(this);

    wait (vif_obi.rst_ni === 1'b1);
    repeat (5) @(posedge vif_obi.clk_i);

    `uvm_info("REG", "--- register test (checklist 6.2) + field coverage (6.3) ---", UVM_LOW)
    seq = soc_regs_seq::type_id::create("seq");
    seq.map = cov.map;
    seq.start(cpu_agent.sequencer);

    // Per-register summary (the evidence table for 6.2)
    `uvm_info("REG", $sformatf("%-6s %-22s %-10s %-30s %s", "block", "register", "address", "access", "result"), UVM_NONE)
    foreach (cov.map.regs[i]) begin
      g = cov.map.regs[i];
      `uvm_info("REG", $sformatf("%-6s %-22s %08h   %-30s %s", g.block, g.rname, g.addr, g.access,
                                 seq.reg_fails.exists(i) ? $sformatf("FAIL (%0d)", seq.reg_fails[i]) : "PASS"), UVM_NONE)
    end

    if (seq.n_fail == 0)
      `uvm_info("REG", $sformatf(">>> REGISTER TEST PASSED: %0d registers, %0d checks <<<",
                                 cov.map.size(), seq.n_checks), UVM_NONE)
    else
      `uvm_error("REG", $sformatf(">>> REGISTER TEST FAILED: %0d of %0d checks, %0d registers <<<",
                                  seq.n_fail, seq.n_checks, seq.reg_fails.num()))

    repeat (20) @(posedge vif_obi.clk_i);
    phase.drop_objection(this);
  endtask
endclass
