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
    run_timeout = 3_000_000;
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

    // 2. IDCODE read (IR = 5'h01, Trst = 1)
    run_jtag_pattern(5'h01, 32'h0000_0000, 1'b1, tdo_val);
    if (!(tdo_val inside {32'h0000_0DB3, 32'h0000_036C, 32'hC000_036C}))
      `uvm_error("JTAG_FW", $sformatf("IDCODE mismatch: got 0x%08x", tdo_val))
    else
      `uvm_info("JTAG_FW", $sformatf("IDCODE OK: 0x%08x", tdo_val), UVM_LOW)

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

    // Notify firmware via UART RX token 0xA5
    `uvm_info("JTAG_FW", "JtagEnv VIP complete; sending UART RX token 0xA5", UVM_LOW)
    vif_fw.uart_send(8'hA5);
  endtask

  function void final_checks();
    if (!vif_fw.uart_has("[JTAG_FW] CONCURRENT_JTAG_OK"))
      `uvm_error("JTAG_FW", "Expected UART completion banner '[JTAG_FW] CONCURRENT_JTAG_OK' not seen")
    if (vif_fw.debug_mode !== 1'b0)
      `uvm_error("JTAG_FW", "Core unexpectedly entered debug_mode during non-halting JTAG test")
    `uvm_info("JTAG_FW", $sformatf(
        "PASS: %0d firmware checks completed concurrently with JTAG VIP",
        vif_fw.checks), UVM_LOW)
  endfunction
endclass
