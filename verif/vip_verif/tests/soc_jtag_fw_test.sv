// =============================================================================
// soc_jtag_fw_test -- core-mode JTAG + Ibex verification test (6.4/6.16).
//
// Boots software/tests/g6/g6_jtag_fw.S on real Ibex and concurrently drives
// the real dmi_jtag TAP via JtagEnv VIP (requires +JTAG_TCK in tests.list):
//   1. Hardware TRST_n reset pulse (trstEnable = 0)
//   2. IDCODE (IR = 5'h01) verification
//   3. BYPASS (IR = 5'h00) toggle patterns + random test vectors
//   4. DTMCS  (IR = 5'h10) read, dmireset, dmihardreset, post-reset readback
//   5. DMI    (IR = 5'h11) safe NOP scan
// Then hands back to firmware via vif_fw.uart_send(8'hA5) so Ibex verifies
// DSRAM, APB Timer 0, and DM OBI reads remained completely intact.
// =============================================================================
class soc_jtag_fw_test extends soc_fw_base_test;
  `uvm_component_utils(soc_jtag_fw_test)

  JtagEnv env;
  JtagEnvConfig env_cfg;
  JtagControllerDeviceAgentConfig ctrl_cfg;
  JtagTargetDeviceAgentConfig tgt_cfg;
  uvm_tlm_analysis_fifo #(JtagTargetDeviceTransaction) target_fifo;

  function new(string name = "soc_jtag_fw_test", uvm_component parent = null);
    super.new(name, parent);
    image       = "g6_jtag_fw";
    run_timeout = 5_000_000;
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    env_cfg = JtagEnvConfig::type_id::create("env_cfg");
    ctrl_cfg = JtagControllerDeviceAgentConfig::type_id::create("ctrl_cfg");
    tgt_cfg = JtagTargetDeviceAgentConfig::type_id::create("tgt_cfg");

    // In JtagControllerDeviceBfm, trstEnable is active-low Trst (0 = reset, 1 = run).
    ctrl_cfg.is_active             = UVM_ACTIVE;
    ctrl_cfg.hasCoverage           = 0;
    ctrl_cfg.jtagTestVectorWidth   = testVectorWidth32Bit;
    ctrl_cfg.jtagInstructionWidth  = instructionWidth5Bit;
    ctrl_cfg.jtagInstructionOpcode = userDefinedRegister;
    ctrl_cfg.trstEnable            = 1'b1;

    tgt_cfg.is_active              = UVM_PASSIVE;
    tgt_cfg.hasCoverage            = 0;
    tgt_cfg.jtagTestVectorWidth    = testVectorWidth32Bit;
    tgt_cfg.jtagInstructionWidth   = instructionWidth5Bit;
    tgt_cfg.jtagInstructionOpcode  = userDefinedRegister;

    env_cfg.hasScoreboard          = 0;
    env_cfg.hasVirtualSequencer    = 0;
    env_cfg.jtagControllerDeviceAgentConfig = ctrl_cfg;
    env_cfg.jtagTargetDeviceAgentConfig     = tgt_cfg;

    // Must use (null, "*") for agent configs to override sentinel_soc_vip_base_test's
    // uvm_root-scoped UVM_PASSIVE default set during super.build_phase().
    uvm_config_db#(JtagEnvConfig)::set(this, "*", "jtagEnvConfig", env_cfg);
    uvm_config_db#(JtagControllerDeviceAgentConfig)::set(
        null, "*", "jtagControllerDeviceAgentConfig", ctrl_cfg);
    uvm_config_db#(JtagTargetDeviceAgentConfig)::set(
        null, "*", "jtagTargetDeviceAgentConfig", tgt_cfg);

    env = JtagEnv::type_id::create("env", this);
    target_fifo = new("target_fifo", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.jtagTargetDeviceAgent.jtagTargetDeviceAnalysisPort.connect(
        target_fifo.analysis_export);
  endfunction

  task automatic run_jtag_pattern(
      input logic [4:0]   ir_op,
      input logic [31:0]  dr_pat,
      input logic         trst_n_val,
      output logic [31:0] observed_tdo);
    JtagControllerDevicePatternBasedSequence seq;
    JtagTargetDeviceTransaction tx;

    ctrl_cfg.jtagInstructionOpcode = JtagInstructionOpcodeEnum'(ir_op);
    tgt_cfg.jtagInstructionOpcode  = JtagInstructionOpcodeEnum'(ir_op);
    ctrl_cfg.trstEnable            = trst_n_val;
    env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagConfigStruct.jtagInstructionOpcode = ir_op;
    env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagConfigStruct.trstEnable = trst_n_val;
    target_fifo.flush();

    seq = JtagControllerDevicePatternBasedSequence::type_id::create("seq");
    seq.patternNeeded = dr_pat;
    seq.tresetEnable  = trst_n_val;
    seq.start(env.jtagControllerDeviceAgent.jtagControllerDeviceSequencer);

    target_fifo.get(tx);
    observed_tdo = tx.jtagTestVector;
  endtask

  task automatic drive_jtag_raw(
      input logic [4:0]  ir_op,
      input logic [61:0] dr_vec,
      input logic [83:0] tms_vec);
    JtagPacketStruct pkt;
    JtagConfigStruct cfg;

    cfg.jtagTestVectorWidth   = testVectorWidth32Bit;
    cfg.jtagInstructionWidth  = instructionWidth5Bit;
    cfg.jtagInstructionOpcode = ir_op;
    cfg.trstEnable            = 1'b1;

    pkt.jtagRst         = 1'b1;
    pkt.jtagInstruction = ir_op;
    pkt.jtagTestVector  = dr_vec;
    pkt.jtagTms         = tms_vec;

    env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagControllerDeviceDriverBfm.DriveToBfm(pkt, cfg);
  endtask

  // Exact IR + DR scan ending in TestLogicReset (valid_cycles = 80, [83:80] = 4'bx)
  task automatic drive_ir_dr(
      input logic [4:0]  ir_op,
      input logic [61:0] dr_vec,
      input int          dr_len);
    logic [83:0] tms_vec;
    int idx;

    tms_vec = {84{1'bx}};
    // 0..4: sync to TestLogicReset; 5: RTI; 6: SelDR; 7: SelIR; 8: CapIR; 9: ShiftIR
    tms_vec[9:0] = 10'b00_110_11111;
    // 10..13: 4 more ShiftIR cycles; 14: Exit1IR; 15: UpdateIR; 16: SelDR; 17: CapDR; 18: ShiftDR
    tms_vec[13:10] = 4'b0000;
    tms_vec[18:14] = 5'b00111;
    // 19..(18+dr_len-1): ShiftDR; (18+dr_len): Exit1DR; (19+dr_len): UpdateDR
    for (int b = 0; b < dr_len - 1; b++)
      tms_vec[19 + b] = 1'b0;
    idx = 19 + (dr_len - 1);
    tms_vec[idx]     = 1'b1; // Exit1DR
    tms_vec[idx + 1] = 1'b1; // UpdateDR
    // Dwell in RunTestIdle for CDC completion, then 5x TMS=1 back to TestLogicReset
    for (int k = idx + 2; k < 75; k++)
      tms_vec[k] = 1'b0;
    tms_vec[79:75] = 5'b11111;

    drive_jtag_raw(ir_op, dr_vec, tms_vec);
  endtask

  task automatic dmi_wr(input logic [6:0] addr, input logic [31:0] data);
    drive_ir_dr(5'h11, {21'b0, addr, data, 2'd2}, 41);
  endtask

  task automatic dmi_rd(input logic [6:0] addr);
    drive_ir_dr(5'h11, {21'b0, addr, 32'h0, 2'd1}, 41);
  endtask

  // Full 16-state TAP FSM tour (PauseDr/Exit2Dr/PauseIr/Exit2Ir & all arcs)
  task automatic drive_tap_fsm_tour();
    logic [83:0] tms_vec;

    tms_vec = {84{1'bx}};
    for (int k = 0; k < 80; k++) tms_vec[k] = 1'b1;
    tms_vec[4:0]   = 5'b11111; // TLR (stays TLR)
    tms_vec[5]     = 1'b0;     // -> RTI
    tms_vec[6]     = 1'b0;     // RTI -> RTI
    tms_vec[7]     = 1'b1;     // -> SelDR
    tms_vec[8]     = 1'b0;     // -> CapDR
    tms_vec[9]     = 1'b1;     // -> Exit1DR (CapDR->Exit1DR)
    tms_vec[10]    = 1'b0;     // -> PauseDR
    tms_vec[11]    = 1'b0;     // PauseDR -> PauseDR
    tms_vec[12]    = 1'b1;     // -> Exit2DR
    tms_vec[13]    = 1'b0;     // -> ShiftDR (Exit2DR->ShiftDR)
    tms_vec[14]    = 1'b0;     // ShiftDR -> ShiftDR
    tms_vec[15]    = 1'b1;     // -> Exit1DR
    tms_vec[16]    = 1'b1;     // -> UpdateDR
    tms_vec[17]    = 1'b1;     // -> SelDR (UpdateDR->SelDR)
    tms_vec[18]    = 1'b0;     // -> CapDR
    tms_vec[19]    = 1'b0;     // -> ShiftDR
    tms_vec[20]    = 1'b1;     // -> Exit1DR
    tms_vec[21]    = 1'b0;     // -> PauseDR
    tms_vec[22]    = 1'b1;     // -> Exit2DR
    tms_vec[23]    = 1'b1;     // -> UpdateDR (Exit2DR->UpdateDR)
    tms_vec[24]    = 1'b0;     // -> RTI (UpdateDR->RTI)
    tms_vec[29:25] = 5'b11111; // -> TLR
    tms_vec[30]    = 1'b0;     // -> RTI
    tms_vec[31]    = 1'b1;     // -> SelDR
    tms_vec[32]    = 1'b1;     // -> SelIR
    tms_vec[33]    = 1'b0;     // -> CapIR
    tms_vec[34]    = 1'b1;     // -> Exit1IR (CapIR->Exit1IR)
    tms_vec[35]    = 1'b0;     // -> PauseIR
    tms_vec[36]    = 1'b0;     // PauseIR -> PauseIR
    tms_vec[37]    = 1'b1;     // -> Exit2IR
    tms_vec[38]    = 1'b0;     // -> ShiftIR (Exit2IR->ShiftIR, m=0)
    tms_vec[39]    = 1'b0;     // ShiftIR -> ShiftIR (m=1)
    tms_vec[40]    = 1'b1;     // -> Exit1IR (m=2)
    tms_vec[41]    = 1'b1;     // -> UpdateIR
    tms_vec[42]    = 1'b1;     // -> SelDR (UpdateIR->SelDR)
    tms_vec[43]    = 1'b1;     // -> SelIR
    tms_vec[44]    = 1'b0;     // -> CapIR
    tms_vec[45]    = 1'b0;     // -> ShiftIR
    tms_vec[46]    = 1'b1;     // -> Exit1IR (m=3)
    tms_vec[47]    = 1'b0;     // -> PauseIR
    tms_vec[48]    = 1'b1;     // -> Exit2IR
    tms_vec[49]    = 1'b1;     // -> UpdateIR (Exit2IR->UpdateIR)
    tms_vec[50]    = 1'b0;     // -> RTI (UpdateIR->RTI)
    // 51..79 remain 1 (SelDR -> SelIR -> TLR loop)

    drive_jtag_raw(5'h1F, 62'h0, tms_vec);
  endtask

  // Launch a 41-bit DMI Read and immediately re-enter CaptureDR + UpdateDR
  // within 2 TCK cycles so dmi_jtag hits DMIBusy and Capture-while-busy.
  task automatic drive_dmi_busy_burst();
    logic [83:0] tms_vec;

    tms_vec = {84{1'bx}};
    tms_vec[9:0]   = 10'b00_110_11111; // -> ShiftIR
    tms_vec[13:10] = 4'b0000;
    tms_vec[18:14] = 5'b00111;         // -> ShiftDR
    for (int b = 0; b < 40; b++) tms_vec[19 + b] = 1'b0;
    tms_vec[59]    = 1'b1;             // Exit1DR
    tms_vec[60]    = 1'b1;             // UpdateDR (starts 41b DMI Read)
    tms_vec[61]    = 1'b1;             // SelDR
    tms_vec[62]    = 1'b0;             // CapDR (hits capture && Read/WaitReadValid!)
    tms_vec[63]    = 1'b1;             // Exit1DR
    tms_vec[64]    = 1'b1;             // UpdateDR (hits update && state != Idle)
    tms_vec[65]    = 1'b1;             // SelDR
    tms_vec[66]    = 1'b0;             // CapDR (captures sticky DMIBusy!)
    tms_vec[67]    = 1'b1;             // Exit1DR
    tms_vec[68]    = 1'b1;             // UpdateDR (sticky error_q == DMIBusy)
    for (int k = 69; k < 75; k++) tms_vec[k] = 1'b0;
    tms_vec[79:75] = 5'b11111;         // TLR

    // addr=7'h40 (toggles addr[6]=1!), data=32'h0, op=2'd1 (READ)
    drive_jtag_raw(5'h11, {21'b0, 7'h40, 32'h0000_0000, 2'd1}, tms_vec);
  endtask

  task stimulus();
    logic [31:0] tdo_val;
    logic [31:0] bypass_pats[$] = '{
      32'hAAAA_AAAA, 32'h5555_5555, 32'hFFFF_FFFE,
      32'h0000_0001, 32'hA5A5_5A5A, 32'h5A5A_A5A5
    };
    JtagControllerDeviceTestVectorSequence rand_seq;
    JtagTargetDeviceTransaction tx;

    wait (vif_fw.progress >= 32'd10);
    `uvm_info("JTAG_FW", "Firmware ready (progress=10); syncing with JtagTargetDeviceMonitor", UVM_LOW)

    // Phase-lock with JtagTargetDeviceMonitorBfm's 84-TCK monitoring window
    // so every Shift-DR falls cleanly inside a single monitor transaction.
    target_fifo.flush();
    target_fifo.get(tx);

    // 1. TRST_n reset pulse (trst_n_val = 0 -> Trst = 0)
    run_jtag_pattern(5'h01, 32'h0000_0000, 1'b0, tdo_val);

    // 2. IDCODE read (IR = 5'h01, Trst = 1), plus 0xFFFFFFFF shift to toggle idcode[31:12]
    run_jtag_pattern(5'h01, 32'h0000_0000, 1'b1, tdo_val);
    if (!(tdo_val inside {32'h0000_0DB3, 32'h0000_036C, 32'hC000_036C}))
      `uvm_error("JTAG_FW", $sformatf("IDCODE mismatch: got 0x%08x", tdo_val))
    else
      `uvm_info("JTAG_FW", $sformatf("IDCODE OK: 0x%08x", tdo_val), UVM_LOW)
    run_jtag_pattern(5'h01, 32'hFFFF_FFFF, 1'b1, tdo_val);

    // 2b. BYPASS1 (IR = 5'h1F) to cover BYPASS1 instruction decode in TAP
    run_jtag_pattern(5'h1F, 32'hA5A5_5A5A, 1'b1, tdo_val);

    // 3. BYPASS (IR = 5'h00) deterministic bit-toggle patterns
    foreach (bypass_pats[i]) begin
      logic [31:0] exp_shift = bypass_pats[i] << 1;
      run_jtag_pattern(5'h00, bypass_pats[i], 1'b1, tdo_val);
      if (tdo_val !== bypass_pats[i] && tdo_val !== exp_shift)
        `uvm_error("JTAG_FW", $sformatf(
            "BYPASS pattern %0d mismatch: pat=0x%08x got=0x%08x",
            i, bypass_pats[i], tdo_val))
    end

    // 4. BYPASS random test vectors
    ctrl_cfg.jtagInstructionOpcode = bypassRegister;
    tgt_cfg.jtagInstructionOpcode  = bypassRegister;
    ctrl_cfg.trstEnable            = 1'b1;
    env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagConfigStruct.jtagInstructionOpcode = 5'h00;
    env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagConfigStruct.trstEnable = 1'b1;
    repeat (4) begin
      target_fifo.flush();
      rand_seq = JtagControllerDeviceTestVectorSequence::type_id::create("rand_seq");
      rand_seq.tresetEnable = 1'b1;
      rand_seq.start(env.jtagControllerDeviceAgent.jtagControllerDeviceSequencer);
      target_fifo.get(tx);
    end

    // 5. DTMCS (IR = 5'h10): read, dmireset, dmihardreset, post-reset read
    run_jtag_pattern(5'h10, 32'h0000_0000, 1'b1, tdo_val);
    if (!(tdo_val inside {32'h0000_1071, 32'h0000_041C}))
      `uvm_error("JTAG_FW", $sformatf("DTMCS initial read mismatch: got 0x%08x", tdo_val))
    else
      `uvm_info("JTAG_FW", $sformatf("DTMCS read OK: 0x%08x", tdo_val), UVM_LOW)

    // dmireset (bit 16)
    run_jtag_pattern(5'h10, 32'h0001_0000, 1'b1, tdo_val);
    // dmihardreset (bit 17)
    run_jtag_pattern(5'h10, 32'h0002_0000, 1'b1, tdo_val);

    // Post-dmihardreset DTMCS readback
    run_jtag_pattern(5'h10, 32'h0000_0000, 1'b1, tdo_val);
    if (!(tdo_val inside {32'h0000_1071, 32'h0000_041C}))
      `uvm_error("JTAG_FW", $sformatf("DTMCS post-reset read mismatch: got 0x%08x", tdo_val))

    // 6. DMI (IR = 5'h11) safe NOP scan (pattern 0 => op=0, no halt/ndmreset)
    run_jtag_pattern(5'h11, 32'h0000_0000, 1'b1, tdo_val);

    // 7. Coverage-closure bursts through JtagControllerDeviceDriverBfm.DriveToBfm:
    //    - Full 16-state TAP FSM tour (PauseDr/Exit2Dr/PauseIr/Exit2Ir & all arcs)
    //    - 41-bit DMI Read (addr[6]=1) + immediate CaptureDR -> DMIBusy + sticky error
    //    - Exact 32-bit DTMCS dmireset (clears sticky DMIBusy)
    //    - Exact 41-bit DMI dmactive=1 + DM_DATA0/DM_DATA1 write/read + dmactive=0
    //    - Exact 32-bit DTMCS dmihardreset
    `uvm_info("JTAG_FW", "Running TAP FSM + 41-bit DMI + DMIBusy coverage sequences", UVM_LOW)
    drive_tap_fsm_tour();
    drive_dmi_busy_burst();
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    dmi_wr(7'h10, 32'h0000_0001);                                      // dmactive = 1
    dmi_wr(7'h04, 32'hAAAA_AAAA);                                      // write DATA0
    dmi_wr(7'h05, 32'h5555_5555);                                      // write DATA1
    dmi_rd(7'h04);                                                     // read  DATA0
    dmi_rd(7'h05);                                                     // read  DATA1

    // 7b. Reachable non-halting dm_csrs R/W paths (RO/passive/unmapped CSRs)
    dmi_wr(7'h11, 32'hFFFF_FFFF);                                      // DMStatus R/O write ignore
    dmi_wr(7'h12, 32'hFFFF_FFFF);                                      // Hartinfo R/O write ignore
    dmi_rd(7'h13);                                                     // HaltSum1 read
    dmi_rd(7'h17);                                                     // Command read (returns 0)
    dmi_rd(7'h18);                                                     // AbstractAuto read
    dmi_rd(7'h1D);                                                     // NextDM read
    dmi_wr(7'h1D, 32'h0000_0000);                                      // NextDM R/O write ignore
    dmi_rd(7'h34);                                                     // HaltSum2 read
    dmi_rd(7'h35);                                                     // HaltSum3 read
    dmi_rd(7'h40);                                                     // HaltSum0 read
    dmi_rd(7'h30);                                                     // AuthData (default: read)
    dmi_wr(7'h30, 32'h1234_5678);                                      // AuthData (default: write)
    for (int p = 0; p < 8; p++) begin
      dmi_wr(7'h20 + p[6:0], 32'h0010_0073);                           // ProgBuf0..7 write (ebreak)
      dmi_rd(7'h20 + p[6:0]);                                          // ProgBuf0..7 read
    end
    // Trigger CmdErrHaltResume (Command while running), exercise cmderr!=0 reads/writes, clear
    dmi_wr(7'h17, 32'h0022_1008);
    #400ns;
    dmi_rd(7'h04);
    dmi_wr(7'h04, 32'h0);
    dmi_rd(7'h20);
    dmi_wr(7'h20, 32'h0010_0073);
    dmi_wr(7'h17, 32'h0022_1008);
    dmi_wr(7'h16, 32'h0000_0700);                                      // W1C clear cmderr

    // 7c. Briefly halt Ibex while idle in wait_uart_rx to hit abstract cmds,
    //     AbstractAuto, ProgBuf, ExceptionAddr, and cmdbusy (DTM_BUSY) paths
    `uvm_info("JTAG_FW", "Halting Ibex for dm_csrs/dm_mem abstract command & cmdbusy coverage", UVM_LOW)
    dmi_wr(7'h10, 32'h8000_0001);                                      // haltreq=1, dmactive=1
    wait (vif_fw.debug_mode === 1'b1);
    `uvm_info("JTAG_FW", "Ibex halted (debug_mode=1)", UVM_LOW)
    dmi_wr(7'h10, 32'h1000_0001);                                      // clear haltreq + ackhavereset

    // GPR R/W (x8/s0 read, scratch x31/t6 write) & CSR R/W (mhartid 0xF14 read, mscratch 0x340 R/W — avoid dscratch0 which dm_mem uses to save s0)
    dmi_wr(7'h17, 32'h0022_1008); #400ns;
    dmi_wr(7'h17, 32'h0023_101F); #400ns;
    dmi_wr(7'h17, 32'h0022_0F14); #400ns;
    dmi_wr(7'h17, 32'h0022_0340); #400ns;
    dmi_wr(7'h17, 32'h0023_0340); #400ns;

    // Unsupported abstract commands (aarsize=3 64-bit, reserved regno[15:14]!=0 R/W)
    dmi_wr(7'h17, 32'h0032_1008); #400ns;
    dmi_wr(7'h16, 32'h0000_0700);
    dmi_wr(7'h17, 32'h0022_4000); #400ns;
    dmi_wr(7'h16, 32'h0000_0700);
    dmi_wr(7'h17, 32'h0023_4000); #400ns;
    dmi_wr(7'h16, 32'h0000_0700);

    // ProgBuf exception path (illegal instruction -> ExceptionAddr -> CmdErrorException)
    dmi_wr(7'h20, 32'h0000_0000);
    dmi_wr(7'h21, 32'h0010_0073);
    dmi_wr(7'h17, 32'h0024_0000); #800ns;
    dmi_wr(7'h16, 32'h0000_0700);

    // AbstractAuto (autoexecdata[0]=1, autoexecprogbuf[0]=1) with harmless ebreak command
    `uvm_info("JTAG_FW", "7c: Running AbstractAuto & ProgBuf exception sequences", UVM_LOW)
    dmi_wr(7'h20, 32'h0010_0073);
    dmi_wr(7'h17, 32'h0024_0000); #400ns;
    dmi_wr(7'h18, 32'h0001_0001);
    dmi_rd(7'h04); #400ns;
    dmi_wr(7'h04, 32'h1357_2468); #400ns;
    dmi_rd(7'h20); #400ns;
    dmi_wr(7'h20, 32'h0010_0073); #400ns;
    dmi_wr(7'h18, 32'h0000_0000);                                      // disable AbstractAuto

    // Long non-destructive ProgBuf delay loop (x31=1500..0, ~55-90us with branch flush) so all 8 DMI accesses hit cmdbusy_i==1 / DTM_BUSY
    `uvm_info("JTAG_FW", "7c: Launching ProgBuf busy loop for cmdbusy/DTM_BUSY coverage", UVM_LOW)
    dmi_wr(7'h20, 32'h5DC0_0F93);                                      // addi x31, x0, 1500
    dmi_wr(7'h21, 32'hFFFF_8F93);                                      // addi x31, x31, -1
    dmi_wr(7'h22, 32'hFE0F_9EE3);                                      // bne  x31, x0, -4
    dmi_wr(7'h23, 32'h0010_0073);                                      // ebreak
    dmi_wr(7'h17, 32'h0024_0000);                                      // launch busy loop
    // Each DTM_BUSY response latches dmi_jtag.error_q=DMIBusy (blocking further DMI ops
    // until DTMCS dmireset clears it), so issue dmireset between busy accesses.
    dmi_rd(7'h04);                                                     // DATA0 read while cmdbusy=1 (WaitReadValid->DTM_BUSY)
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    dmi_wr(7'h04, 32'h0);                                              // DATA0 write while cmdbusy=1 (WaitWriteValid->DTM_BUSY)
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    dmi_rd(7'h20);                                                     // ProgBuf0 R while cmdbusy=1
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    dmi_wr(7'h20, 32'h0010_0073);                                      // ProgBuf0 W while cmdbusy=1
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    dmi_wr(7'h16, 32'h0);                                              // AbstractCS W while cmdbusy=1
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    dmi_wr(7'h17, 32'h0);                                              // Command W while cmdbusy=1
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    dmi_wr(7'h18, 32'h0);                                              // AbstractAuto W while cmdbusy=1
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    dmi_wr(7'h10, 32'h0000_0001);                                      // DMControl W while cmdbusy=1
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // clear dmi_jtag DMIBusy!
    #100000ns;                                                         // ensure ProgBuf loop (1500 iters) finishes ebreak (~51us + 100us = 151us)
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // defensive dmireset before resuming
    dmi_wr(7'h16, 32'h0000_0700);                                      // clear dm_csrs CmdErrBusy
    `uvm_info("JTAG_FW", "7c: Busy loop complete; requesting Ibex resume", UVM_LOW)

    // Resume Ibex cleanly and reset DM
    dmi_wr(7'h10, 32'h4000_0001);                                      // resumereq=1, dmactive=1
    wait (vif_fw.debug_mode === 1'b0);
    `uvm_info("JTAG_FW", "Ibex resumed (debug_mode=0)", UVM_LOW)
    dmi_wr(7'h10, 32'h0000_0000);                                      // dmactive = 0
    drive_ir_dr(5'h10, 62'h0000_0000_0001_0000, 32);                  // dmireset
    drive_ir_dr(5'h10, 62'h0000_0000_0002_0000, 32);                  // dmihardreset

    // Notify firmware via UART RX token 0xA5
    `uvm_info("JTAG_FW", "JtagEnv VIP complete; sending UART RX token 0xA5", UVM_LOW)
    vif_fw.uart_send(8'hA5);
  endtask

  function void final_checks();
    if (!vif_fw.uart_has("[JTAG_FW] CONCURRENT_JTAG_OK"))
      `uvm_error("JTAG_FW", "Expected UART completion banner '[JTAG_FW] CONCURRENT_JTAG_OK' not seen")
    if (vif_fw.debug_mode !== 1'b0)
      `uvm_error("JTAG_FW", "Core unexpectedly remained in debug_mode after resume")
    `uvm_info("JTAG_FW", $sformatf(
        "PASS: %0d firmware checks completed concurrently with JTAG VIP",
        vif_fw.checks), UVM_LOW)
  endfunction
endclass
