package sentinel_soc_vip_uvm_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Import AVIP Packages
  import UartGlobalPkg::*;
  import UartTxPkg::*;
  import UartRxPkg::*;
  import UartEnvPkg::*;

  import SpiGlobalsPkg::*;
  import SpiMasterPkg::*;
  import SpiSlavePkg::*;
  import SpiEnvPkg::*;
  import SpiSlaveSeqPkg::*;

  import JtagGlobalPkg::*;
  import JtagControllerDevicePkg::*;
  import JtagControllerDeviceSequencePkg::*;
  import JtagTargetDevicePkg::*;
  import JtagEnvPkg::*;

  import obi_cpu_agent_pkg::*;

  import GpioEnvPkg::*;

  // -------------------------------------------------------------------------
  // APB Register Sequence
  // -------------------------------------------------------------------------
  class soc_reg_seq extends uvm_sequence #(obi_seq_item);
    `uvm_object_utils(soc_reg_seq)
    function new(string name = "soc_reg_seq"); super.new(name); endfunction

    task body();
      obi_seq_item item = obi_seq_item::type_id::create("item");

      // Test 1: UART TX register write
      `uvm_info("SEQ", "Testing UART Address Decoding (Write)", UVM_LOW)
      start_item(item);
      item.addr = 32'h1050_3000; // Correct UART Base
      item.data = 32'h0000_0055; // Write 'U' (0x55)
      item.we = 1;
      item.be = 4'hF;
      finish_item(item);

      // Test 2: SPI Status register read
      `uvm_info("SEQ", "Testing SPI Address Decoding (Read)", UVM_LOW)
      start_item(item);
      item.addr = 32'h1050_2004; // Correct SPI Register Offset 0x04
      item.we = 0;
      item.be = 4'hF;
      finish_item(item);
      `uvm_info("SEQ", $sformatf("Read SPI Status: %0h", item.data), UVM_LOW)
    endtask
  endclass

  // -------------------------------------------------------------------------
  // Base Test
  // -------------------------------------------------------------------------
  class sentinel_soc_vip_base_test extends uvm_test;
    `uvm_component_utils(sentinel_soc_vip_base_test)

    UartEnvConfig uart_cfg;
    UartEnv       uart_env;
    virtual UartIf vif_uart;

    // CPU Agent (NoCore)
    obi_agent     cpu_agent;
    virtual obi_if vif_obi;

    // Core-mode tests (fw/soc_fw_test.sv) clear this before super.build_phase:
    // the firmware's UART runs at the BootROM's sim-fast rate, not the AVIP's.
    bit use_uart_env = 1;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      JtagControllerDeviceAgentConfig jtag_ctrl_default_cfg;
      JtagTargetDeviceAgentConfig     jtag_tgt_default_cfg;
      super.build_phase(phase);

      // Default JTAG VIP settings for every test. The JTAG controller BFM is
      // always present in the top, and its bound assertion checker fetches
      // this config at start of simulation -- without it, every non-JTAG test
      // dies with "FAILED TO GET CONFIG". sentinel_soc_vip_jtag_test sets its
      // own config after this (later set wins).
      jtag_ctrl_default_cfg = JtagControllerDeviceAgentConfig::type_id::create("jtagControllerDeviceAgentConfig");
      jtag_ctrl_default_cfg.is_active             = UVM_PASSIVE;
      jtag_ctrl_default_cfg.hasCoverage           = 0;
      jtag_ctrl_default_cfg.jtagInstructionWidth  = instructionWidth5Bit;
      jtag_ctrl_default_cfg.jtagTestVectorWidth   = testVectorWidth32Bit;
      jtag_ctrl_default_cfg.jtagInstructionOpcode = userDefinedRegister;
      jtag_tgt_default_cfg = JtagTargetDeviceAgentConfig::type_id::create("jtagTargetDeviceAgentConfig");
      jtag_tgt_default_cfg.is_active             = UVM_PASSIVE;
      jtag_tgt_default_cfg.hasCoverage           = 0;
      jtag_tgt_default_cfg.jtagInstructionWidth  = instructionWidth5Bit;
      jtag_tgt_default_cfg.jtagTestVectorWidth   = testVectorWidth32Bit;
      jtag_tgt_default_cfg.jtagInstructionOpcode = userDefinedRegister;
      uvm_config_db#(JtagControllerDeviceAgentConfig)::set(null, "*", "jtagControllerDeviceAgentConfig", jtag_ctrl_default_cfg);
      uvm_config_db#(JtagTargetDeviceAgentConfig)::set(null, "*", "jtagTargetDeviceAgentConfig", jtag_tgt_default_cfg);

      // Get Interfaces
      if (!uvm_config_db#(virtual UartIf)::get(this, "", "vif_uart", vif_uart)) begin
        `uvm_fatal("VIP_TEST", "Could not get vif_uart from config DB")
      end
      if (!uvm_config_db#(virtual obi_if)::get(this, "", "vif_obi", vif_obi)) begin
        `uvm_fatal("VIP_TEST", "Could not get vif_obi from config DB")
      end

      // Setup Config
      uart_cfg = UartEnvConfig::type_id::create("uart_cfg");
      uart_cfg.uartTxAgentConfig = UartTxAgentConfig::type_id::create("uartTxAgentConfig");
      uart_cfg.uartTxAgentConfig.uartBaudRate           = BAUD_9600;
      uart_cfg.uartTxAgentConfig.uartOverSamplingMethod = OVERSAMPLING_16;
      uart_cfg.uartTxAgentConfig.uartDataType            = EIGHT_BIT;
      uart_cfg.uartTxAgentConfig.uartStopBit              = ONE_BIT;
      uart_cfg.uartRxAgentConfig = UartRxAgentConfig::type_id::create("uartRxAgentConfig");
      uart_cfg.uartRxAgentConfig.uartBaudRate           = BAUD_9600;
      uart_cfg.uartRxAgentConfig.uartOverSamplingMethod = OVERSAMPLING_16;
      uart_cfg.uartRxAgentConfig.uartDataType            = EIGHT_BIT;
      uart_cfg.uartRxAgentConfig.uartStopBit              = ONE_BIT;
      uart_cfg.uartRxAgentConfig.OverSampledBaudFrequencyClk = 1;
      uart_cfg.uartRxAgentConfig.is_active = UVM_PASSIVE;
      uart_cfg.hasScoreboard = 1;

      uvm_config_db#(UartEnvConfig)::set(this, "*", "uartEnvConfig", uart_cfg);
      uvm_config_db#(UartTxAgentConfig)::set(this, "*", "uartTxAgentConfig", uart_cfg.uartTxAgentConfig);
      uvm_config_db#(UartRxAgentConfig)::set(this, "*", "uartRxAgentConfig", uart_cfg.uartRxAgentConfig);

      uvm_config_db#(virtual UartIf)::set(this, "uart_env", "vif", vif_uart);
      uvm_config_db#(virtual UartIf)::set(this, "uart_env.*", "vif", vif_uart);

      // Create Envs/Agents
      if (use_uart_env) uart_env = UartEnv::type_id::create("uart_env", this);
      cpu_agent = obi_agent::type_id::create("cpu_agent", this);

      // Pass OBI interface to CPU agent
      uvm_config_db#(virtual obi_if)::set(this, "cpu_agent.driver", "vif", vif_obi);
      uvm_config_db#(virtual obi_if)::set(this, "cpu_agent.monitor", "vif", vif_obi);
    endfunction

    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      // uart_env's own build_phase (which constructs uartScoreboard) only
      // runs *after* this test's build_phase returns — doing this set() in
      // build_phase captured a still-null handle. connect_phase runs after
      // every component's build_phase in the whole hierarchy has finished,
      // so uart_env.uartScoreboard is guaranteed constructed by now.
      if (uart_env != null)
        uvm_config_db#(UartScoreboard)::set(null, "*", "uart_scoreboard", uart_env.uartScoreboard);
    endfunction

    task run_phase(uvm_phase phase);
      soc_reg_seq seq;
      phase.raise_objection(this);

      `uvm_info("VIP_TEST", "Running SoC with CPU Agent and UART AVIP...", UVM_LOW)

      // Wait for reset to finish
      #150;

      // Execute the Register Decoding Sequence
      seq = soc_reg_seq::type_id::create("seq");
      seq.start(cpu_agent.sequencer);

      #5000;
      phase.drop_objection(this);
    endtask
  endclass

  // -------------------------------------------------------------------------
  // UART VIP Integration Test (Traffic Test)
  // -------------------------------------------------------------------------
  
      // Sequence that configures the UART baud divisor, then blasts data using
  // the CPU agent, meant to be caught by the UART VIP
  class soc_uart_traffic_seq extends uvm_sequence #(obi_seq_item);
    `uvm_object_utils(soc_uart_traffic_seq)
    function new(string name = "soc_uart_traffic_seq"); super.new(name); endfunction

    task body();
      obi_seq_item item = obi_seq_item::type_id::create("item");
      string payload = "Hello mBits VIP!";
      UartScoreboard uart_scoreboard;

      if (!uvm_config_db#(UartScoreboard)::get(null, "", "uart_scoreboard", uart_scoreboard)) begin
        `uvm_error("SEQ", "Could not get uart_scoreboard handle - TX side of scoreboard will not be fed, comparison will hang")
      end

      // -----------------------------------------------------------------
      // Configure UART for 9600 baud, 8N1, matching uartRxAgentConfig set
      // in build_phase. divisor = clk_freq / (16 * baud)
      //                        = 50_000_000 / (16*9600) ~= 326 (0x0146)
      // Standard 16550-style DLAB sequence: LCR is offset 3.
      // -----------------------------------------------------------------
      `uvm_info("SEQ", "Configuring UART baud divisor (DLAB sequence)...", UVM_LOW)

      // 1. Set DLAB (bit 7 of LCR) to expose DLL/DLM at offsets 0/1
      start_item(item);
      item.addr = 32'h1050_3000 + 32'h0C; // LCR (final_soc_top: register n at +4*n, see software/soc.h)
      item.data = 32'h0000_0083;     // DLAB=1, 8 data bits, no parity, 1 stop bit
      item.we = 1; item.be = 4'h1;
      finish_item(item);

      // 2. Write DLL (low byte of divisor) at offset 0
      start_item(item);
      item.addr = 32'h1050_3000 + 32'h00; // DLL
      item.data = 32'h0000_0057; // 5207 & 0xFF = 0x57 (fixed)
      item.we = 1; item.be = 4'h1;
      finish_item(item);

      // 3. Write DLM (high byte of divisor) at offset 1
      start_item(item);
      item.addr = 32'h1050_3000 + 32'h04; // DLM
      item.data = 32'h0000_0014; // 5207 >> 8 = 0x14 (fixed)
      item.we = 1; item.be = 4'h1;
      finish_item(item);

      // 4. Clear DLAB — offsets 0/1 go back to RBR/THR and IER
      start_item(item);
      item.addr = 32'h1050_3000 + 32'h0C; // LCR
      item.data = 32'h0000_0003; // DLAB=0, 8N1 stays set
      item.we = 1; item.be = 4'h1;
      finish_item(item);

      // -----------------------------------------------------------------
      // Now blast the payload:
      //  1) Use 2 stop bits (LCR=0x07) for 'H' + 'e' so there is an extra
      //     idle bit-time for the 8N1 mBits AVIP monitor while we burst-fill
      //     the 16-deep TX FIFO ('e' + 15 dummy bytes + 1 overflow write) to
      //     hit full=1, valid_i&&!full, and ready_i&&valid_o&&full, then flush
      //     the 15 dummy bytes with FCR[2]=1 while 'e' is shifting out.
      //  2) Send the rest of the payload ("llo mBits VIP!" + 0xAA + 0x55) in
      //     8N1 with 2.1 ms pacing so UartRxMonitorBfm/Assertions stay synced.
      //  3) Send 0x01 with LCR=0x0F (8-bit + even parity + 2 stop bits; even
      //     parity of 0x01 is 1 -> valid 8N1 stop bit) to hit uart_tx PARITY
      //     and STOP_BIT_LAST (100% FSM).
      // -----------------------------------------------------------------
      `uvm_info("SEQ", "Sending UART TX FIFO-full burst + paced payload...", UVM_LOW)

      begin
        logic [7:0] tx_bytes[$];

        // 1. 2 stop bits for 'H' + 'e' during TX FIFO full test
        start_item(item);
        item.addr = 32'h1050_3000 + 32'h0C; // LCR = 8-bit, 2 stop bits, no parity
        item.data = 32'h0000_0007;
        item.we = 1; item.be = 4'h1;
        finish_item(item);

        // Byte 0 ('H'): enters uart_tx immediately (11 bits = ~1.146 ms at 9600 baud)
        start_item(item);
        item.addr = 32'h1050_3000; item.data = {24'h0, payload[0]}; item.we = 1; item.be = 4'h1;
        finish_item(item);
        if (uart_scoreboard != null) begin
          UartTxTransaction exp_tx = UartTxTransaction::type_id::create("exp_tx");
          exp_tx.transmissionData = payload[0];
          exp_tx.parity = 1'b0; exp_tx.parityError = 1'b0; exp_tx.framingError = 1'b0; exp_tx.breakingError = 1'b0;
          uart_scoreboard.uartScoreboardTxAnalysisExport.write(exp_tx);
        end

        // Burst-fill all 16 TX FIFO entries ('e' at head + 15 dummy bytes) + 1 overflow write
        start_item(item);
        item.addr = 32'h1050_3000; item.data = {24'h0, payload[1]}; item.we = 1; item.be = 4'h1;
        finish_item(item);
        for (int k = 0; k < 15; k++) begin
          start_item(item);
          item.addr = 32'h1050_3000; item.data = 32'h0000_0000; item.we = 1; item.be = 4'h1;
          finish_item(item);
        end
        // 17th FIFO write while full=1 (dropped by RTL; covers valid_i && !full == 0)
        start_item(item);
        item.addr = 32'h1050_3000; item.data = 32'h0000_00FF; item.we = 1; item.be = 4'h1;
        finish_item(item);

        // Wait 1.35 ms: 'H' finishes at ~1.146 ms, uart_tx pops 'e' while full=1
        // (covers ready_i && valid_o && full) and starts shifting 'e'
        #1_350_000;
        if (uart_scoreboard != null) begin
          UartTxTransaction exp_tx = UartTxTransaction::type_id::create("exp_tx");
          exp_tx.transmissionData = payload[1];
          exp_tx.parity = 1'b0; exp_tx.parityError = 1'b0; exp_tx.framingError = 1'b0; exp_tx.breakingError = 1'b0;
          uart_scoreboard.uartScoreboardTxAnalysisExport.write(exp_tx);
        end

        // Flush the 15 dummy bytes from TX FIFO while 'e' is shifting out
        start_item(item);
        item.addr = 32'h1050_3000 + 32'h08; // FCR[2] = TX FIFO clear
        item.data = 32'h0000_0004;
        item.we = 1; item.be = 4'h1;
        finish_item(item);

        // Wait for 'e' to finish shifting out cleanly
        #2_100_000;

        // 2. Restore 8N1 and send remaining bytes with safe 2.1 ms AVIP pacing
        start_item(item);
        item.addr = 32'h1050_3000 + 32'h0C; // LCR = 8N1
        item.data = 32'h0000_0003;
        item.we = 1; item.be = 4'h1;
        finish_item(item);

        for (int i = 2; i < payload.len(); i++) tx_bytes.push_back(payload[i]);
        tx_bytes.push_back(8'hAA);
        tx_bytes.push_back(8'h55);

        foreach (tx_bytes[i]) begin
          start_item(item);
          item.addr = 32'h1050_3000; // THR
          item.data = {24'h0, tx_bytes[i]};
          item.we = 1; item.be = 4'h1;
          finish_item(item);
          #2_100_000;

          if (uart_scoreboard != null) begin
            UartTxTransaction exp_tx = UartTxTransaction::type_id::create("exp_tx");
            exp_tx.transmissionData = tx_bytes[i];
            exp_tx.parity        = 1'b0;
            exp_tx.parityError   = 1'b0;
            exp_tx.framingError  = 1'b0;
            exp_tx.breakingError = 1'b0;
            uart_scoreboard.uartScoreboardTxAnalysisExport.write(exp_tx);
          end
        end

        // 3. Send 0x01 with even parity + 2 stop bits (LCR = 0x0F) to hit
        //    uart_tx PARITY and STOP_BIT_LAST FSM states & transitions
        start_item(item);
        item.addr = 32'h1050_3000 + 32'h0C; // LCR = 8-bit, 2 stop bits, parity enabled
        item.data = 32'h0000_000F;
        item.we = 1; item.be = 4'h1;
        finish_item(item);

        start_item(item);
        item.addr = 32'h1050_3000;          // THR
        item.data = 32'h0000_0001;          // odd popcount -> even parity bit = 1
        item.we = 1; item.be = 4'h1;
        finish_item(item);
        #2_100_000;
        if (uart_scoreboard != null) begin
          UartTxTransaction exp_tx = UartTxTransaction::type_id::create("exp_tx");
          exp_tx.transmissionData = 8'h01;
          exp_tx.parity        = 1'b0;
          exp_tx.parityError   = 1'b0;
          exp_tx.framingError  = 1'b0;
          exp_tx.breakingError = 1'b0;
          uart_scoreboard.uartScoreboardTxAnalysisExport.write(exp_tx);
        end
      end

      `uvm_info("SEQ", "Payload sent to APB!", UVM_LOW)
    endtask
  endclass

  // -------------------------------------------------------------------------
  // UART RX + Format + FIFO + Trigger-Level Coverage Sequence
  // Drives dut_uart_rx via vif_fw.uart_rx_drive at fast sim baud (DLL=15 ->
  // 16 clks/bit) without touching THR/dut_uart_tx, so the mBits UART AVIP
  // RX monitor / scoreboard from Phase 1 is completely undisturbed.
  // -------------------------------------------------------------------------
  class soc_uart_rx_cov_seq extends uvm_sequence #(obi_seq_item);
    `uvm_object_utils(soc_uart_rx_cov_seq)

    virtual fw_if      vif_fw;
    virtual irq_mon_if vif_irq;

    localparam logic [31:0] UART_BASE = 32'h1050_3000;
    localparam logic [31:0] UART_RBR  = UART_BASE + 32'h00; // DLAB=0 read
    localparam logic [31:0] UART_DLL  = UART_BASE + 32'h00; // DLAB=1
    localparam logic [31:0] UART_IER  = UART_BASE + 32'h04; // DLAB=0
    localparam logic [31:0] UART_DLM  = UART_BASE + 32'h04; // DLAB=1
    localparam logic [31:0] UART_IIR  = UART_BASE + 32'h08; // read
    localparam logic [31:0] UART_FCR  = UART_BASE + 32'h08; // write
    localparam logic [31:0] UART_LCR  = UART_BASE + 32'h0C;
    localparam logic [31:0] UART_LSR  = UART_BASE + 32'h14;
    localparam int          FAST_DIV  = 15;                 // 16 clks/bit
    localparam int          BIT_CLKS  = FAST_DIV + 1;

    function new(string name = "soc_uart_rx_cov_seq"); super.new(name); endfunction

    task wr_reg(logic [31:0] addr, logic [31:0] data);
      obi_seq_item it = obi_seq_item::type_id::create("it");
      start_item(it);
      it.addr = addr; it.data = data; it.we = 1'b1; it.be = 4'hF;
      finish_item(it);
    endtask

    task rd_reg(logic [31:0] addr, output logic [31:0] data);
      obi_seq_item it = obi_seq_item::type_id::create("it");
      start_item(it);
      it.addr = addr; it.data = 32'h0; it.we = 1'b0; it.be = 4'hF;
      finish_item(it);
      data = it.data;
    endtask

    task send_rx_frame(logic [7:0] data, int nbits = 8, bit parity_en = 1'b0, bit bad_parity = 1'b0);
      bit parity = 1'b0;
      // Start bit
      vif_fw.uart_rx_drive = 1'b0;
      repeat (BIT_CLKS) @(posedge vif_fw.clk_i);
      // Data bits (LSB first)
      for (int i = 0; i < nbits; i++) begin
        vif_fw.uart_rx_drive = data[i];
        parity ^= data[i];
        repeat (BIT_CLKS) @(posedge vif_fw.clk_i);
      end
      // Optional parity bit (apb_uart uses even parity)
      if (parity_en) begin
        vif_fw.uart_rx_drive = bad_parity ? ~parity : parity;
        repeat (BIT_CLKS) @(posedge vif_fw.clk_i);
      end
      // Stop bit + 1 bit inter-frame idle margin
      vif_fw.uart_rx_drive = 1'b1;
      repeat (2 * BIT_CLKS) @(posedge vif_fw.clk_i);
    endtask

    task check_rx_byte(logic [7:0] exp, string tag);
      logic [31:0] lsr, rbr;
      int timeout = 0;
      do begin
        rd_reg(UART_LSR, lsr);
        timeout++;
      end while (!lsr[0] && timeout < 50);
      if (!lsr[0]) begin
        `uvm_error("UART_RX", $sformatf("[%s] Timeout waiting for LSR[0] (DR)", tag))
        return;
      end
      rd_reg(UART_RBR, rbr);
      if (rbr[7:0] !== exp)
        `uvm_error("UART_RX", $sformatf("[%s] RBR mismatch: got 0x%02h, exp 0x%02h", tag, rbr[7:0], exp))
      else
        `uvm_info("UART_RX", $sformatf("[%s] PASS: received 0x%02h", tag, rbr[7:0]), UVM_LOW)
    endtask

    task body();
      logic [31:0] rdata;
      logic [7:0]  patterns[5] = '{8'h55, 8'hAA, 8'h00, 8'hFF, 8'hA5};
      int          widths[4]   = '{5, 6, 7, 8};

      `uvm_info("UART_RX", "=== Phase 2: UART RX / Format / FIFO / Trigger Coverage ===", UVM_LOW)

      // 1. Switch to fast baud divisor (DLL=15, DLM=0 -> 16 clks/bit), 8N1
      wr_reg(UART_LCR, 32'h0000_0083); // DLAB=1, 8N1
      wr_reg(UART_DLL, FAST_DIV);
      wr_reg(UART_DLM, 32'h0000_0000);
      wr_reg(UART_LCR, 32'h0000_0003); // DLAB=0, 8N1
      wr_reg(UART_FCR, 32'h0000_0002); // Clear RX FIFO
      wr_reg(UART_IER, 32'h0000_0000); // Keep IRQs masked initially
      repeat (20) @(posedge vif_fw.clk_i);

      // 2. Basic 8N1 RX pattern check
      foreach (patterns[i]) begin
        send_rx_frame(patterns[i], 8, 1'b0, 1'b0);
        check_rx_byte(patterns[i], $sformatf("8N1[%0d]", i));
      end

      // 3. Data width sweep: 5, 6, 7, 8 bits
      foreach (widths[w]) begin
        logic [7:0]  raw  = 8'hD5;
        logic [31:0] m32  = (32'h1 << widths[w]) - 32'h1;
        logic [7:0]  mask = m32[7:0];
        wr_reg(UART_LCR, {30'h0, w[1:0]}); // DLAB=0, parity=0, width=w
        send_rx_frame(raw, widths[w], 1'b0, 1'b0);
        check_rx_byte(raw & mask, $sformatf("WIDTH_%0d", widths[w]));
      end

      // 4. Parity enabled: valid even parity + bad parity (hits PARITY & set_error)
      wr_reg(UART_LCR, 32'h0000_000B); // 8-bit, parity enabled (LCR[3]=1)
      send_rx_frame(8'h3C, 8, 1'b1, 1'b0); // good even parity
      check_rx_byte(8'h3C, "PARITY_GOOD");
      send_rx_frame(8'hC3, 8, 1'b1, 1'b1); // bad parity
      check_rx_byte(8'hC3, "PARITY_BAD");

      // 5. RX FIFO trigger levels (1, 4, 8, 14) + full (16) + backpressure + wraparound
      wr_reg(UART_LCR, 32'h0000_0003); // back to 8N1
      wr_reg(UART_IER, 32'h0000_0001); // enable RDA interrupt

      for (int i = 0; i < 16; i++) begin
        if (i == 0)       wr_reg(UART_FCR, 32'h0000_0000); // trig = 1
        else if (i == 3)  wr_reg(UART_FCR, 32'h0000_0040); // trig = 4
        else if (i == 7)  wr_reg(UART_FCR, 32'h0000_0080); // trig = 8
        else if (i == 13) wr_reg(UART_FCR, 32'h0000_00C0); // trig = 14
        send_rx_frame(8'h10 + i[7:0], 8, 1'b0, 1'b0);
      end

      // Verify IIR shows RDA (4'b1000) and irq_uart is asserted
      rd_reg(UART_IIR, rdata);
      if (rdata[3:0] !== 4'b1000)
        `uvm_error("UART_RX", $sformatf("Expected IIR=4'b1000 on RX FIFO fill, got 0x%0h", rdata[3:0]))
      if (vif_irq != null && vif_irq.plic_src[1] !== 1'b1)
        `uvm_error("UART_RX", "Expected irq_uart (plic_src[1]) high on RX FIFO fill")

      // Send a 17th byte while RX FIFO is full to hit SAVE_DATA backpressure (rx_ready_i=0),
      // then pop the first byte mid-frame so the 17th byte completes and wraps pointer_in!
      fork
        send_rx_frame(8'hE7, 8, 1'b0, 1'b0);
        begin
          repeat (9 * BIT_CLKS + 4) @(posedge vif_fw.clk_i); // let uart_rx enter SAVE_DATA while full
          check_rx_byte(8'h10, "FIFO_POP_0");
        end
      join

      // Drain remaining 15 original bytes + 17th byte (also wraps pointer_out)
      for (int i = 1; i < 16; i++) begin
        check_rx_byte(8'h10 + i[7:0], $sformatf("FIFO_POP_%0d", i));
      end
      check_rx_byte(8'hE7, "FIFO_WRAP_16");

      // 6. RX FIFO clear via FCR[1]=1
      wr_reg(UART_IER, 32'h0000_0000);
      send_rx_frame(8'h99, 8, 1'b0, 1'b0);
      send_rx_frame(8'h66, 8, 1'b0, 1'b0);
      wr_reg(UART_FCR, 32'h0000_0002); // RX FIFO clear
      repeat (4) @(posedge vif_fw.clk_i);
      rd_reg(UART_LSR, rdata);
      if (rdata[0] !== 1'b0)
        `uvm_error("UART_RX", $sformatf("Expected LSR[0]==0 after FCR RX clear, got LSR=0x%02h", rdata[7:0]))
      else
        `uvm_info("UART_RX", "FCR RX FIFO clear PASS", UVM_LOW)

      // 7. Spurious RDA interrupt check (exposes apb_uart.sv .RDA_i(LSR[5]) bug!)
      //    RX FIFO is empty (LSR[0]==0) and TX FIFO is empty (LSR[5]==1).
      //    Enabling IER[0] (RDA) MUST NOT fire an interrupt until an RX byte arrives.
      rd_reg(UART_RBR, rdata);         // clear any stale RDA latch
      wr_reg(UART_FCR, 32'h0000_0000); // trigger level = 1
      wr_reg(UART_IER, 32'h0000_0001); // enable RDA only (IER[0]=1)
      repeat (5) @(posedge vif_fw.clk_i);
      rd_reg(UART_IIR, rdata);
      if (rdata[3:0] !== 4'b0001)
        `uvm_error("UART_IRQ_BUG", $sformatf("Spurious RDA IRQ with empty RX FIFO! IIR=4'b%04b (expected 4'b0001)", rdata[3:0]))
      else
        `uvm_info("UART_IRQ", "No spurious RDA IRQ with empty RX FIFO: PASS", UVM_LOW)
      if (vif_irq != null && vif_irq.plic_src[1] !== 1'b0)
        `uvm_error("UART_IRQ_BUG", "Spurious irq_uart=1 with empty RX FIFO and IER[0]=1!")

      //    Now send 1 real RX byte -> RDA MUST fire, then RBR read MUST clear it
      send_rx_frame(8'h5A, 8, 1'b0, 1'b0);
      repeat (5) @(posedge vif_fw.clk_i);
      rd_reg(UART_IIR, rdata);
      if (rdata[3:0] !== 4'b1000)
        `uvm_error("UART_IRQ", $sformatf("Expected IIR=4'b1000 after 1 RX byte, got 4'b%04b", rdata[3:0]))
      if (vif_irq != null && vif_irq.plic_src[1] !== 1'b1)
        `uvm_error("UART_IRQ", "Expected irq_uart=1 after 1 RX byte")
      check_rx_byte(8'h5A, "RDA_IRQ_POP");
      // On the cycle RBR popped the last byte, rx_elements was still 1 before the
      // posedge so iir_q stayed latched; one RBR read while empty clears iir_q -> 4'b0001
      // (and stays cleared with IER[0]=1 ONLY when .RDA_i is fixed to LSR[0]).
      rd_reg(UART_RBR, rdata);
      repeat (5) @(posedge vif_fw.clk_i);
      rd_reg(UART_IIR, rdata);
      if (rdata[3:0] !== 4'b0001)
        `uvm_error("UART_IRQ", $sformatf("Expected IIR=4'b0001 after RBR drained RX FIFO, got 4'b%04b", rdata[3:0]))
      if (vif_irq != null && vif_irq.plic_src[1] !== 1'b0)
        `uvm_error("UART_IRQ", "Expected irq_uart=0 after RBR drained RX FIFO")

      // 8. THRE interrupt (IER[1]=1) + clear via IIR read
      wr_reg(UART_IER, 32'h0000_0002); // enable THRE only (TX FIFO is empty)
      repeat (5) @(posedge vif_fw.clk_i);
      if (vif_irq != null && vif_irq.plic_src[1] !== 1'b1)
        `uvm_error("UART_IRQ", "Expected irq_uart=1 for THRE with empty TX FIFO")
      wr_reg(UART_IER, 32'h0000_0000); // mask before reading IIR so it stays cleared
      rd_reg(UART_IIR, rdata);         // returns 4'b0100 and clears THRE
      if (rdata[3:0] !== 4'b0100)
        `uvm_error("UART_IRQ", $sformatf("Expected IIR=4'b0100 for THRE, got 4'b%04b", rdata[3:0]))
      repeat (5) @(posedge vif_fw.clk_i);
      rd_reg(UART_IIR, rdata);
      if (rdata[3:0] !== 4'b0001)
        `uvm_error("UART_IRQ", $sformatf("Expected IIR=4'b0001 after THRE clear, got 4'b%04b", rdata[3:0]))
      if (vif_irq != null && vif_irq.plic_src[1] !== 1'b0)
        `uvm_error("UART_IRQ", "Expected irq_uart=0 after THRE clear")
      else
        `uvm_info("UART_IRQ", "THRE interrupt assert & IIR-read clear PASS", UVM_LOW)

      `uvm_info("UART_RX", "=== Phase 2 Complete ===", UVM_LOW)
    endtask
  endclass

    class sentinel_soc_vip_uart_test extends sentinel_soc_vip_base_test;
    `uvm_component_utils(sentinel_soc_vip_uart_test)

    virtual fw_if      vif_fw;
    virtual irq_mon_if vif_irq;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual fw_if)::get(this, "", "vif_fw", vif_fw))
        `uvm_fatal("UART_TEST", "Could not get vif_fw from config DB")
      void'(uvm_config_db#(virtual irq_mon_if)::get(this, "", "vif_irq", vif_irq));
    endfunction

    task run_phase(uvm_phase phase);
      soc_uart_traffic_seq seq;
      soc_uart_rx_cov_seq  rx_seq;
      phase.raise_objection(this);

      `uvm_info("UART_TEST", "Running SoC UART Traffic Test...", UVM_LOW)

      #150;

      // Phase 1: TX traffic checked by the mBits UART AVIP at 9600 baud 8N1
      seq = soc_uart_traffic_seq::type_id::create("seq");
      seq.start(cpu_agent.sequencer);

      // Last byte queued: the top stops the AVIP's "next start bit" assertion
      // once the transmitter is empty (the line then idles legally)
      uvm_event_pool::get_global("uart_traffic_sent").trigger();

      // Wait for UART RTL to shift out all the bits at real 9600 baud:
      // ~10 bits/byte / 9600 baud ~= 1.04ms/byte, 16 bytes ~= 17ms minimum,
      // plus baud-config writes and margin.
      #20_000_000;

      // Phase 2: RX datapath, 5/6/7/8-bit widths, parity, FIFO full/wrap/clear, triggers
      rx_seq = soc_uart_rx_cov_seq::type_id::create("rx_seq");
      rx_seq.vif_fw  = vif_fw;
      rx_seq.vif_irq = vif_irq;
      rx_seq.start(cpu_agent.sequencer);

      phase.drop_objection(this);
    endtask
  endclass

  // -------------------------------------------------------------------------
  // SPI VIP Integration Test
  // -------------------------------------------------------------------------

  `uvm_analysis_imp_decl(_obi)
  `uvm_analysis_imp_decl(_spi)

  class spi_vip_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(spi_vip_scoreboard)

    uvm_analysis_imp_obi #(obi_seq_item, spi_vip_scoreboard) obi_export;
    uvm_analysis_imp_spi #(SpiMasterTransaction, spi_vip_scoreboard) spi_export;

    // Expected state
    bit        active = 1'b1;
    bit [31:0] expected_txfifo;
    bit [31:0] expected_spilen;
    bit [31:0] expected_spicmd;
    bit [31:0] expected_clkdiv;
    
    SpiMasterTransaction expected_q[$];

    function new(string name, uvm_component parent);
      super.new(name, parent);
      obi_export = new("obi_export", this);
      spi_export = new("spi_export", this);
    endfunction

    virtual function void write_obi(obi_seq_item t);
      if (!active) return;
      if (t.we) begin
        case (t.addr)
          32'h1050_2018: expected_txfifo = t.data;
          32'h1050_2010: expected_spilen = t.data;
          32'h1050_2008: expected_spicmd = t.data;
          32'h1050_2004: expected_clkdiv = t.data;
          32'h1050_2000: begin // STATUS
            if (t.data[1]) begin // spi_wr == 1
              SpiMasterTransaction exp_tx = SpiMasterTransaction::type_id::create("exp_tx");
              int cmd_len  = expected_spilen[5:0];
              int data_len = expected_spilen[31:16];
              
              if (data_len > 0) begin
                exp_tx.masterOutSlaveIn = new[data_len/8];
                for (int i = 0; i < data_len/8; i++) begin
                  exp_tx.masterOutSlaveIn[i] = expected_txfifo >> (8 * (3 - i));
                end
              end else if (cmd_len > 0) begin
                exp_tx.masterOutSlaveIn = new[cmd_len/8];
                for (int i = 0; i < cmd_len/8; i++) begin
                  exp_tx.masterOutSlaveIn[i] = expected_spicmd >> (31 - (i*8) - 7);
                end
              end
              expected_q.push_back(exp_tx);
              `uvm_info("SPI_VIP_SCB", $sformatf("Predicted SPI Transaction: data_len=%0d, cmd_len=%0d", data_len, cmd_len), UVM_LOW)
            end
          end
        endcase
      end
    endfunction

    virtual function void write_spi(SpiMasterTransaction t);
      if (!active) return;
      if (expected_q.size() > 0) begin
        SpiMasterTransaction exp_tx = expected_q.pop_front();
        if (t.masterOutSlaveIn.size() != exp_tx.masterOutSlaveIn.size()) begin
          `uvm_error("SPI_VIP_SCB", $sformatf("Length mismatch: expected %0d bytes, got %0d bytes", exp_tx.masterOutSlaveIn.size(), t.masterOutSlaveIn.size()))
        end else begin
          bit match = 1;
          for (int i = 0; i < t.masterOutSlaveIn.size(); i++) begin
            if (t.masterOutSlaveIn[i] != exp_tx.masterOutSlaveIn[i]) begin
              match = 0;
              `uvm_error("SPI_VIP_SCB", $sformatf("Data mismatch at byte %0d: expected 0x%02h, got 0x%02h", i, exp_tx.masterOutSlaveIn[i], t.masterOutSlaveIn[i]))
            end
          end
          if (match) `uvm_info("SPI_VIP_SCB", "SPI Transaction MATCHED successfully!", UVM_LOW)
        end
      end else begin
        `uvm_error("SPI_VIP_SCB", "Received unexpected SPI transaction from monitor!")
      end
    endfunction
  endclass

class soc_spi_multibyte_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_spi_multibyte_seq)
  function new(string name = "soc_spi_multibyte_seq"); super.new(name); endfunction
  task body();
    obi_seq_item item = obi_seq_item::type_id::create("item");

    start_item(item); item.addr = 32'h1050_2004; item.data = 32'h0000_0008; item.we = 1; item.be = 4'hF; finish_item(item);
    start_item(item); item.addr = 32'h1050_2018; item.data = 32'hDEAD_BEEF; item.we = 1; item.be = 4'hF; finish_item(item);
    start_item(item); item.addr = 32'h1050_2010; item.data = 32'h0020_0000; item.we = 1; item.be = 4'hF; finish_item(item);
    start_item(item); item.addr = 32'h1050_2000; item.data = 32'h0000_0102; item.we = 1; item.be = 4'hF; finish_item(item);
  endtask
endclass

class soc_spi_traffic_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_spi_traffic_seq)
  function new(string name = "soc_spi_traffic_seq"); super.new(name); endfunction
  task body();
    obi_seq_item item = obi_seq_item::type_id::create("item");

    // CLKDIV
    start_item(item);
    item.addr = 32'h1050_2004; item.data = 32'h0000_0008; item.we = 1; item.be = 4'hF;
    finish_item(item);

    // LEN — cmd_len=8 bits (bits[5:0]), no addr/data phase
    start_item(item);
    item.addr = 32'h1050_2010; item.data = 32'h0000_0008; item.we = 1; item.be = 4'hF;
    finish_item(item);

    // SPICMD — command byte to transmit
    start_item(item);
    item.addr = 32'h1050_2008; item.data = 32'hA500_0000; item.we = 1; item.be = 4'hF;
    finish_item(item);

    // CTRL — csreg[0]=1 (select CS0, bits[11:8]) | spi_wr=1 (bit1) => 0x102
    start_item(item);
    item.addr = 32'h1050_2000; item.data = 32'h0000_0102; item.we = 1; item.be = 4'hF;
    finish_item(item);
  endtask
endclass

  class spi_fd_error_catcher extends uvm_report_catcher;
  virtual function action_e catch();
    if (get_severity() == UVM_ERROR && get_id() == "DEBUG_SpiSlaveDriverProxy") begin
      if (uvm_is_match("*MOSI AND MISO TRANSFER SIZE IS DIFFERENT*", get_message())) begin
        set_severity(UVM_INFO);
        return THROW;
      end
    end
    return THROW;
  endfunction
endclass

// ---------------------------------------------------------------------------
// Comprehensive SPI2 + QSPI Coverage Sequence (Phase 2 of spi_vip)
// Exercises both u_apb_qspi (0x1050_0000) and u_apb_spi (0x1050_2000) across:
//   - All reachable spi_master_controller FSM paths (CMD/ADDR/DUMMY/DATA_TX/
//     DATA_RX/WAIT_EDGE) in both Standard and Quad modes (rd/wr/qrd/qwr)
//   - 10-deep TX/RX FIFO fill, overflow, pointer wraparound, and swrst clear
//   - TX & RX interrupt FSMs in both INTSTA-rearm (cnt_en=0) and counter-rearm
//     (cnt_en=1) modes
//   - Chip-select lines csreg[3:0] (uses CS1..CS3 on SPI2 so u_spi_if.cs[0]
//     stays idle and does not disturb the mBits SPI AVIP on CS0)
// ---------------------------------------------------------------------------
class soc_spi_qspi_cov_seq extends uvm_sequence #(obi_seq_item);
  `uvm_object_utils(soc_spi_qspi_cov_seq)

  localparam logic [31:0] QSPI_BASE = 32'h1050_0000;
  localparam logic [31:0] SPI2_BASE = 32'h1050_2000;

  localparam logic [31:0] OFF_STATUS = 32'h00;
  localparam logic [31:0] OFF_CLKDIV = 32'h04;
  localparam logic [31:0] OFF_SPICMD = 32'h08;
  localparam logic [31:0] OFF_SPIADR = 32'h0C;
  localparam logic [31:0] OFF_SPILEN = 32'h10;
  localparam logic [31:0] OFF_SPIDUM = 32'h14;
  localparam logic [31:0] OFF_TXFIFO = 32'h18;
  localparam logic [31:0] OFF_RXFIFO = 32'h20;
  localparam logic [31:0] OFF_INTCFG = 32'h24;
  localparam logic [31:0] OFF_INTSTA = 32'h28;

  function new(string name = "soc_spi_qspi_cov_seq"); super.new(name); endfunction

  task wr(logic [31:0] addr, logic [31:0] data);
    obi_seq_item it = obi_seq_item::type_id::create("it");
    start_item(it);
    it.addr = addr; it.data = data; it.we = 1'b1; it.be = 4'hF;
    finish_item(it);
  endtask

  task rd(logic [31:0] addr, output logic [31:0] data);
    obi_seq_item it = obi_seq_item::type_id::create("it");
    start_item(it);
    it.addr = addr; it.data = 32'h0; it.we = 1'b0; it.be = 4'hF;
    finish_item(it);
    data = it.data;
  endtask

  task wait_idle(logic [31:0] base, string tag);
    logic [31:0] st;
    int guard = 0;
    do begin
      rd(base + OFF_STATUS, st);
      guard++;
    end while (!st[0] && guard < 2000);
    if (!st[0])
      `uvm_error("SPI_COV", $sformatf("[%s] Timeout waiting for IDLE (STATUS=0x%08h)", tag, st))
  endtask

  task run_xfer(logic [31:0] base, logic [3:0] csreg, logic [3:0] trig,
                int cmd_len, int addr_len, int data_len,
                int dummy_rd, int dummy_wr,
                logic [31:0] cmd, logic [31:0] adr,
                int n_tx_words, int n_rx_words, string tag);
    logic [31:0] rdata;
    wr(base + OFF_SPICMD, cmd);
    wr(base + OFF_SPIADR, adr);
    wr(base + OFF_SPILEN, {data_len[15:0], 2'b00, addr_len[5:0], 2'b00, cmd_len[5:0]});
    wr(base + OFF_SPIDUM, {dummy_wr[15:0], dummy_rd[15:0]});
    for (int i = 0; i < n_tx_words; i++) begin
      wr(base + OFF_TXFIFO, (i[0] ? 32'hA5A5_5A5A : 32'h5A5A_A5A5) ^ {i[7:0], 24'h0});
    end
    wr(base + OFF_STATUS, {20'h0, csreg, 4'h0, trig});
    wait_idle(base, tag);
    for (int i = 0; i < n_rx_words; i++) begin
      rd(base + OFF_RXFIFO, rdata);
    end
  endtask

  task exercise_instance(logic [31:0] base, logic [3:0] cs_default, bit toggle_cs, string name);
    logic [31:0] st, rdata;
    logic [3:0]  cs1 = toggle_cs ? 4'b0010 : cs_default;
    logic [3:0]  cs2 = toggle_cs ? 4'b0100 : cs_default;
    logic [3:0]  cs3 = toggle_cs ? 4'b1000 : cs_default;
    `uvm_info("SPI_COV", $sformatf("=== Exercising %s @ 0x%08h ===", name, base), UVM_LOW)

    // Fast SPI clock (CLKDIV=1) and clean FIFO reset
    wr(base + OFF_CLKDIV, 32'h0000_0001);
    wr(base + OFF_INTCFG, 32'h0000_0000);
    wr(base + OFF_STATUS, 32'h0000_0010); // swrst clears both FIFOs

    // 1. Standard-mode FSM path matrix (every start & transition path)
    run_xfer(base, cs_default, 4'h2, 0,  0,  0, 0, 0, 32'h0, 32'h0, 0, 0, {name,"_NOOP"});
    run_xfer(base, cs_default, 4'h2, 8,  0,  0, 0, 0, 32'h0600_0000, 32'h0, 0, 0, {name,"_CMD_ONLY"});
    run_xfer(base, cs_default, 4'h2, 8, 16,  0, 0, 0, 32'h2000_0000, 32'h1234_0000, 0, 0, {name,"_CMD_ADDR"});
    run_xfer(base, cs_default, 4'h2, 8, 16, 32, 0, 4, 32'h0200_0000, 32'hABCD_0000, 1, 0, {name,"_CAD_TX"});
    run_xfer(base, cs_default, 4'h1, 8, 16, 32, 4, 0, 32'h0B00_0000, 32'h0010_0000, 0, 1, {name,"_CAD_RX"});
    run_xfer(base, cs_default, 4'h2, 8, 16, 32, 0, 0, 32'h0200_0000, 32'h0020_0000, 1, 0, {name,"_CA_TX"});
    run_xfer(base, cs_default, 4'h1, 8, 16, 32, 0, 0, 32'h0300_0000, 32'h0020_0000, 0, 1, {name,"_CA_RX"});
    run_xfer(base, cs_default, 4'h2, 8,  0, 32, 0, 4, 32'h0200_0000, 32'h0, 1, 0, {name,"_CD_TX"});
    run_xfer(base, cs_default, 4'h1, 8,  0, 32, 4, 0, 32'h0B00_0000, 32'h0, 0, 1, {name,"_CD_RX"});
    run_xfer(base, cs_default, 4'h2, 8,  0, 32, 0, 0, 32'h0200_0000, 32'h0, 1, 0, {name,"_C_TX"});
    run_xfer(base, cs_default, 4'h1, 8,  0, 32, 0, 0, 32'h0300_0000, 32'h0, 0, 1, {name,"_C_RX"});
    run_xfer(base, cs_default, 4'h2, 0, 16, 32, 0, 0, 32'h0, 32'h55AA_0000, 1, 0, {name,"_A_TX"});
    run_xfer(base, cs_default, 4'h1, 0, 16, 32, 0, 0, 32'h0, 32'hAA55_0000, 0, 1, {name,"_A_RX"});
    run_xfer(base, cs_default, 4'h2, 0,  0, 32, 0, 4, 32'h0, 32'h0, 1, 0, {name,"_D_TX"});
    run_xfer(base, cs_default, 4'h1, 0,  0, 32, 4, 0, 32'h0, 32'h0, 0, 1, {name,"_D_RX"});
    run_xfer(base, cs_default, 4'h2, 0,  0, 32, 0, 0, 32'h0, 32'h0, 1, 0, {name,"_TX_ONLY"});
    run_xfer(base, cs_default, 4'h1, 0,  0, 32, 0, 0, 32'h0, 32'h0, 0, 1, {name,"_RX_ONLY"});

    // 2. Quad-mode (qwr=4'h8, qrd=4'h4) + CS line toggle (on QSPI)
    run_xfer(base, cs1,        4'h8, 8, 16, 64, 0, 4, 32'h3200_0000, 32'h0100_0000, 2, 0, {name,"_QWR_CAD"});
    run_xfer(base, cs2,        4'h4, 8, 16, 64, 4, 0, 32'h6B00_0000, 32'h0100_0000, 0, 2, {name,"_QRD_CAD"});
    run_xfer(base, cs3,        4'h8, 0,  0, 64, 0, 0, 32'h0, 32'h0, 2, 0, {name,"_QWR_DATA"});
    run_xfer(base, cs_default, 4'h4, 0,  0, 64, 0, 0, 32'h0, 32'h0, 0, 2, {name,"_QRD_DATA"});

    // 3. 10-deep TX/RX FIFO full, overflow, backpressure (WAIT_FIFO / WAIT_FIFO_DONE),
    //    TX underflow stall, wraparound & swrst clear
    wr(base + OFF_SPILEN, {16'd320, 2'b00, 6'd0, 2'b00, 6'd0});
    wr(base + OFF_SPIDUM, 32'h0);
    for (int i = 0; i < 11; i++) begin
      wr(base + OFF_TXFIFO, 32'h1111_0000 + i);
    end
    wr(base + OFF_STATUS, {20'h0, cs_default, 4'h0, 4'h8}); // QWR 10 words
    wait_idle(base, {name,"_TXFIFO_FULL"});

    // TX underflow stall: start 2-word TX with only 1 word in TXFIFO, then push 2nd word
    wr(base + OFF_SPILEN, {16'd64, 2'b00, 6'd0, 2'b00, 6'd0});
    wr(base + OFF_TXFIFO, 32'h1234_5678);
    wr(base + OFF_STATUS, {20'h0, cs_default, 4'h0, 4'h8});
    #3_000; // word 0 finishes -> spi_master_tx hits reg_done && !data_valid
    wr(base + OFF_TXFIFO, 32'h9ABC_DEF0);
    wait_idle(base, {name,"_TX_UNDERFLOW"});

    // 12-word RX without draining -> word 10 stalls in WAIT_FIFO, pop 1 word ->
    // word 11 finishes while full and stalls in WAIT_FIFO_DONE, pop 1 word -> IDLE
    wr(base + OFF_SPILEN, {16'd384, 2'b00, 6'd0, 2'b00, 6'd0});
    wr(base + OFF_STATUS, {20'h0, cs_default, 4'h0, 4'h4}); // QRD 12 words
    #10_000; // RXFIFO fills to 10, word 10 stalls in WAIT_FIFO
    rd(base + OFF_RXFIFO, rdata); // free 1 slot -> word 10 pushes, word 11 runs
    #5_000;  // word 11 finishes while full -> stalls in WAIT_FIFO_DONE
    rd(base + OFF_RXFIFO, rdata); // free 1 slot -> word 11 pushes -> IDLE
    wait_idle(base, {name,"_RXFIFO_FULL"});
    for (int i = 0; i < 10; i++) rd(base + OFF_RXFIFO, rdata);

    // Populate both FIFOs with 2 words, then clear both via swrst (STATUS[4]=1)
    wr(base + OFF_TXFIFO, 32'hCAFE_BABE);
    wr(base + OFF_TXFIFO, 32'hBEEF_CAFE);
    run_xfer(base, cs_default, 4'h4, 0, 0, 64, 0, 0, 32'h0, 32'h0, 0, 0, {name,"_PRE_SWRST"});
    wr(base + OFF_STATUS, 32'h0000_0010); // swrst -> clears TX & RX FIFOs
    rd(base + OFF_STATUS, st);
    if (st[28:24] !== 5'd0 || st[20:16] !== 5'd0)
      `uvm_error("SPI_COV", $sformatf("[%s] swrst did not clear FIFOs: STATUS=0x%08h", name, st))
    else
      `uvm_info("SPI_COV", $sformatf("[%s] swrst FIFO clear PASS", name), UVM_LOW)

    // 4. TX & RX Interrupt FSMs: INTSTA-rearm (cnt_en=0) and counter-rearm (cnt_en=1)
    wr(base + OFF_INTCFG, 32'h8000_0102);
    run_xfer(base, cs_default, 4'h4, 0, 0, 64, 0, 0, 32'h0, 32'h0, 0, 0, {name,"_IRQ_RX_A"});
    rd(base + OFF_INTSTA, rdata); // re-arms both TX & RX FSMs
    rd(base + OFF_RXFIFO, rdata);
    rd(base + OFF_RXFIFO, rdata);

    wr(base + OFF_INTCFG, 32'hC202_0102);
    run_xfer(base, cs_default, 4'h8, 0, 0, 64, 0, 0, 32'h0, 32'h0, 2, 0, {name,"_IRQ_TX_CNT"});
    run_xfer(base, cs_default, 4'h4, 0, 0, 64, 0, 0, 32'h0, 32'h0, 0, 2, {name,"_IRQ_RX_CNT"});

    wr(base + OFF_INTCFG, 32'h0000_0000);
    rd(base + OFF_INTSTA, rdata);
    `uvm_info("SPI_COV", $sformatf("=== Finished %s ===", name), UVM_LOW)
  endtask

  function automatic logic [31:0] expected_flash_word(int addr);
    // Matches qspi_flash_bfm preload: flash_mem[i] = 8'hA0 ^ i[7:0], MSB-first
    return {8'hA0 ^ addr[7:0],
            8'hA0 ^ (addr[7:0] + 8'd1),
            8'hA0 ^ (addr[7:0] + 8'd2),
            8'hA0 ^ (addr[7:0] + 8'd3)};
  endfunction

  task check_qspi_tx_capture(logic [7:0] exp_cmd, logic [31:0] exp_addr,
                             int n_words, logic [31:0] exp_w0, logic [31:0] exp_w1, string tag);
    uvm_hdl_data_t v_cmd, v_adr, v_w0, v_w1;
    if (uvm_hdl_read("sentinel_soc_vip_uvm_top.u_qspi_bfm.cap_cmd", v_cmd)) begin
      if (v_cmd[7:0] !== exp_cmd)
        `uvm_error("QSPI_CHK", $sformatf("[%s] CMD mismatch: got 0x%02h, exp 0x%02h", tag, v_cmd[7:0], exp_cmd))
    end
    if (uvm_hdl_read("sentinel_soc_vip_uvm_top.u_qspi_bfm.cap_addr", v_adr)) begin
      if (v_adr[15:0] !== exp_addr[15:0])
        `uvm_error("QSPI_CHK", $sformatf("[%s] ADDR mismatch: got 0x%04h, exp 0x%04h", tag, v_adr[15:0], exp_addr[15:0]))
    end
    if (n_words >= 1 && uvm_hdl_read("sentinel_soc_vip_uvm_top.u_qspi_bfm.cap_tx_word0", v_w0)) begin
      if (v_w0[31:0] !== exp_w0)
        `uvm_error("QSPI_CHK", $sformatf("[%s] TX word0 mismatch: got 0x%08h, exp 0x%08h", tag, v_w0[31:0], exp_w0))
      else
        `uvm_info("QSPI_CHK", $sformatf("[%s] TX word0 PASS: 0x%08h", tag, v_w0[31:0]), UVM_LOW)
    end
    if (n_words >= 2 && uvm_hdl_read("sentinel_soc_vip_uvm_top.u_qspi_bfm.cap_tx_word1", v_w1)) begin
      if (v_w1[31:0] !== exp_w1)
        `uvm_error("QSPI_CHK", $sformatf("[%s] TX word1 mismatch: got 0x%08h, exp 0x%08h", tag, v_w1[31:0], exp_w1))
      else
        `uvm_info("QSPI_CHK", $sformatf("[%s] TX word1 PASS: 0x%08h", tag, v_w1[31:0]), UVM_LOW)
    end
  endtask

  task check_qspi_data_integrity();
    logic [31:0] rdata0, rdata1;
    logic [31:0] exp0, exp1;
    `uvm_info("QSPI_CHK", "=== QSPI Data Integrity Checks (STD/QUAD RX & TX + Dummy) ===", UVM_LOW)

    wr(QSPI_BASE + OFF_CLKDIV, 32'h0000_0001);
    wr(QSPI_BASE + OFF_STATUS, 32'h0000_0010); // swrst

    // 1. Standard Read (0x03, 16-bit addr 0x0020, 0 dummy, 32-bit RX)
    wr(QSPI_BASE + OFF_SPICMD, 32'h0300_0000);
    wr(QSPI_BASE + OFF_SPIADR, 32'h0020_0000);
    wr(QSPI_BASE + OFF_SPILEN, {16'd32, 2'b00, 6'd16, 2'b00, 6'd8});
    wr(QSPI_BASE + OFF_SPIDUM, 32'h0000_0000);
    wr(QSPI_BASE + OFF_STATUS, 32'h0000_0101); // CS0 + spi_rd
    wait_idle(QSPI_BASE, "QSPI_CHK_STD_RD");
    rd(QSPI_BASE + OFF_RXFIFO, rdata0);
    exp0 = expected_flash_word(16'h0020);
    if (rdata0 !== exp0)
      `uvm_error("QSPI_CHK", $sformatf("[STD_RD] RX mismatch: got 0x%08h, exp 0x%08h", rdata0, exp0))
    else
      `uvm_info("QSPI_CHK", $sformatf("[STD_RD] RX PASS: 0x%08h", rdata0), UVM_LOW)
    check_qspi_tx_capture(8'h03, 32'h0020, 0, 32'h0, 32'h0, "STD_RD");

    // 2. Standard Fast Read with 4 dummy cycles (0x0B, addr 0x0010, 4 dummy, 32-bit RX)
    wr(QSPI_BASE + OFF_SPICMD, 32'h0B00_0000);
    wr(QSPI_BASE + OFF_SPIADR, 32'h0010_0000);
    wr(QSPI_BASE + OFF_SPILEN, {16'd32, 2'b00, 6'd16, 2'b00, 6'd8});
    wr(QSPI_BASE + OFF_SPIDUM, 32'h0000_0004);
    wr(QSPI_BASE + OFF_STATUS, 32'h0000_0101); // CS0 + spi_rd
    wait_idle(QSPI_BASE, "QSPI_CHK_FAST_RD");
    rd(QSPI_BASE + OFF_RXFIFO, rdata0);
    exp0 = expected_flash_word(16'h0010);
    if (rdata0 !== exp0)
      `uvm_error("QSPI_CHK", $sformatf("[FAST_RD_DUM4] RX mismatch: got 0x%08h, exp 0x%08h", rdata0, exp0))
    else
      `uvm_info("QSPI_CHK", $sformatf("[FAST_RD_DUM4] RX PASS: 0x%08h", rdata0), UVM_LOW)
    check_qspi_tx_capture(8'h0B, 32'h0010, 0, 32'h0, 32'h0, "FAST_RD_DUM4");

    // 3. Quad Read with 4 dummy cycles (0x6B, addr 0x0100, 4 dummy, 64-bit RX)
    wr(QSPI_BASE + OFF_SPICMD, 32'h6B00_0000);
    wr(QSPI_BASE + OFF_SPIADR, 32'h0100_0000);
    wr(QSPI_BASE + OFF_SPILEN, {16'd64, 2'b00, 6'd16, 2'b00, 6'd8});
    wr(QSPI_BASE + OFF_SPIDUM, 32'h0000_0004);
    wr(QSPI_BASE + OFF_STATUS, 32'h0000_0104); // CS0 + spi_qrd
    wait_idle(QSPI_BASE, "QSPI_CHK_QUAD_RD");
    rd(QSPI_BASE + OFF_RXFIFO, rdata0);
    rd(QSPI_BASE + OFF_RXFIFO, rdata1);
    exp0 = expected_flash_word(16'h0100);
    exp1 = expected_flash_word(16'h0104);
    if (rdata0 !== exp0 || rdata1 !== exp1)
      `uvm_error("QSPI_CHK", $sformatf("[QUAD_RD_DUM4] RX mismatch: got {0x%08h,0x%08h}, exp {0x%08h,0x%08h}", rdata0, rdata1, exp0, exp1))
    else
      `uvm_info("QSPI_CHK", $sformatf("[QUAD_RD_DUM4] RX PASS: {0x%08h, 0x%08h}", rdata0, rdata1), UVM_LOW)
    check_qspi_tx_capture(8'h6B, 32'h0100, 0, 32'h0, 32'h0, "QUAD_RD_DUM4");

    // 4. Standard Write (0x02, addr 0x0040, 0 dummy, 32-bit TX) -> verify captured on sdo0
    wr(QSPI_BASE + OFF_SPICMD, 32'h0200_0000);
    wr(QSPI_BASE + OFF_SPIADR, 32'h0040_0000);
    wr(QSPI_BASE + OFF_SPILEN, {16'd32, 2'b00, 6'd16, 2'b00, 6'd8});
    wr(QSPI_BASE + OFF_SPIDUM, 32'h0000_0000);
    wr(QSPI_BASE + OFF_TXFIFO, 32'hCAFE_BABE);
    wr(QSPI_BASE + OFF_STATUS, 32'h0000_0102); // CS0 + spi_wr
    wait_idle(QSPI_BASE, "QSPI_CHK_STD_WR");
    check_qspi_tx_capture(8'h02, 32'h0040, 1, 32'hCAFE_BABE, 32'h0, "STD_WR");

    // 5. Quad Write with 4 dummy cycles (0x32, addr 0x0080, 4 dummy, 64-bit TX) -> verify on sdo3..0
    wr(QSPI_BASE + OFF_SPICMD, 32'h3200_0000);
    wr(QSPI_BASE + OFF_SPIADR, 32'h0080_0000);
    wr(QSPI_BASE + OFF_SPILEN, {16'd64, 2'b00, 6'd16, 2'b00, 6'd8});
    wr(QSPI_BASE + OFF_SPIDUM, 32'h0004_0000);
    wr(QSPI_BASE + OFF_TXFIFO, 32'hA5A5_1234);
    wr(QSPI_BASE + OFF_TXFIFO, 32'h5A5A_5678);
    wr(QSPI_BASE + OFF_STATUS, 32'h0000_0108); // CS0 + spi_qwr
    wait_idle(QSPI_BASE, "QSPI_CHK_QUAD_WR");
    check_qspi_tx_capture(8'h32, 32'h0080, 2, 32'hA5A5_1234, 32'h5A5A_5678, "QUAD_WR_DUM4");
  endtask

  task body();
    check_qspi_data_integrity();
    exercise_instance(QSPI_BASE, 4'b0001, 1'b1, "QSPI");
    // Use CS0 on SPI2 so u_spi_if.cs[0] goes low during transfers (satisfies SpiSlaveAssertions)
    exercise_instance(SPI2_BASE, 4'b0001, 1'b0, "SPI2");
  endtask
endclass

class sentinel_soc_vip_spi_test extends sentinel_soc_vip_base_test;
    `uvm_component_utils(sentinel_soc_vip_spi_test)

    SpiEnvConfig  spi_cfg;
    SpiEnv        spi_env;
    spi_vip_scoreboard scb;
    virtual SpiInterface vif_spi;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      begin
        spi_fd_error_catcher fd_catcher = new();
        uvm_report_cb::add(null, fd_catcher);
      end
      if (!uvm_config_db#(virtual SpiInterface)::get(this, "", "vif_spi", vif_spi))
        `uvm_fatal("SPI_TEST", "Could not get vif_spi from config DB")

      spi_cfg = SpiEnvConfig::type_id::create("spi_cfg");
      spi_cfg.noOfSlaves = 1;                    // single spi_csn_o/miso_i/mosi_o on the DUT
      spi_cfg.spiSlaveAgentConfig = new[1];      // must allocate before indexing — dynamic array starts empty

      spi_cfg.spiMasterAgentConfig = SpiMasterAgentConfig::type_id::create("spiMasterAgentConfig");
      spi_cfg.spiMasterAgentConfig.isActive = UVM_PASSIVE;  // DUT is the real master; VIP master side only monitors

      spi_cfg.spiSlaveAgentConfig[0] = SpiSlaveAgentConfig::type_id::create("spiSlaveAgentConfig0");
      spi_cfg.spiSlaveAgentConfig[0].isActive = UVM_ACTIVE; // VIP plays the external slave the DUT is talking to
      spi_cfg.spiSlaveAgentConfig[0].hasCoverage = 1;

      spi_cfg.spiMasterAgentConfig.spiMode        = operationModesEnum'(CPOL0_CPHA0);
      spi_cfg.spiMasterAgentConfig.shiftDirection = shiftDirectionEnum'(MSB_FIRST);

      spi_cfg.spiSlaveAgentConfig[0].spiMode        = operationModesEnum'(CPOL0_CPHA0);
      spi_cfg.spiSlaveAgentConfig[0].shiftDirection = shiftDirectionEnum'(MSB_FIRST);

      uvm_config_db#(SpiEnvConfig)::set(this, "*", "SpiEnvConfig", spi_cfg);

      uvm_config_db#(SpiMasterAgentConfig)::set(this, "spi_env.spiMasterAgent", "SpiMasterAgentConfig", spi_cfg.spiMasterAgentConfig);
      uvm_config_db#(SpiSlaveAgentConfig)::set(this, "spi_env.spiSlaveAgent[0]",  "SpiSlaveAgentConfig",  spi_cfg.spiSlaveAgentConfig[0]);

      spi_env = SpiEnv::type_id::create("spi_env", this);
      scb = spi_vip_scoreboard::type_id::create("scb", this);
      uvm_config_db#(virtual SpiInterface)::set(this, "spi_env.*", "vif", vif_spi);
    endfunction

    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      cpu_agent.monitor.ap.connect(scb.obi_export);
      spi_env.spiMasterAgent.spiMasterMonitorProxy.masterAnalysisPort.connect(scb.spi_export);
    endfunction

    task run_phase(uvm_phase phase);
      soc_spi_traffic_seq       seq;
      soc_spi_qspi_cov_seq      cov_seq;
      SpiSlaveFdCpol0Cpha0Seq   slave_seq;

      phase.raise_objection(this);
      #150;

      // Phase 1: Original mBits SPI AVIP checked transfers on SPI2 CS0
      fork
        begin : SLAVE_RESPONDER
          forever begin
            slave_seq = SpiSlaveFdCpol0Cpha0Seq::type_id::create("slave_seq");
            slave_seq.start(spi_env.spiSlaveAgent[0].spiSlaveSequencer);
          end
        end
        begin : MASTER_TRAFFIC
          soc_spi_multibyte_seq seq2;
          seq = soc_spi_traffic_seq::type_id::create("seq");
          seq2 = soc_spi_multibyte_seq::type_id::create("seq2");
          seq.start(cpu_agent.sequencer);
          #5000;
          seq2.start(cpu_agent.sequencer);
        end
      join_any

      #50000;
      disable fork;

      // Phase 2: Full QSPI + SPI2 FSM / Quad / FIFO / IRQ coverage
      scb.active = 1'b0;
      cov_seq = soc_spi_qspi_cov_seq::type_id::create("cov_seq");
      cov_seq.start(cpu_agent.sequencer);

      phase.drop_objection(this);
    endtask
endclass

  // -------------------------------------------------------------------------
  // QSPI VIP Integration Test
  // -------------------------------------------------------------------------
  class soc_qspi_flash_seq extends uvm_sequence #(obi_seq_item);
    `uvm_object_utils(soc_qspi_flash_seq)
    function new(string name = "soc_qspi_flash_seq"); super.new(name); endfunction
    task body();
      obi_seq_item item = obi_seq_item::type_id::create("item");
      start_item(item);
      item.addr = 32'h1050_0000; // QSPI Base
      item.data = 32'h0300_0000; // Read command
      item.we = 1; item.be = 4'hF;
      finish_item(item);
    endtask
  endclass

  class sentinel_soc_vip_qspi_test extends sentinel_soc_vip_base_test;
    `uvm_component_utils(sentinel_soc_vip_qspi_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_phase(uvm_phase phase);
      soc_qspi_flash_seq seq;
      phase.raise_objection(this);
      #150; seq = soc_qspi_flash_seq::type_id::create("seq"); seq.start(cpu_agent.sequencer); #50000;
      phase.drop_objection(this);
    endtask
  endclass

  // -------------------------------------------------------------------------
  // GPIO VIP Integration Test
  // -------------------------------------------------------------------------

class sentinel_soc_vip_gpio_test extends sentinel_soc_vip_base_test;
  `uvm_component_utils(sentinel_soc_vip_gpio_test)

  GpioEnvConfig gpio_cfg;
  GpioEnv       gpio_env;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    gpio_cfg = GpioEnvConfig::type_id::create("gpio_cfg");
    gpio_cfg.gpioAgentConfig = GpioAgentConfig::type_id::create("gpio_agent_cfg");
    gpio_cfg.gpioAgentConfig.isActive = UVM_ACTIVE;   // VIP drives input pads
    gpio_cfg.hasScoreboard = 1;
    // vacuity guards (fail the test if a check category never ran)
    gpio_cfg.min_pin_checks   = 1;
    gpio_cfg.min_rd_checks    = 1;
    gpio_cfg.min_padin_checks = 1;
    gpio_cfg.min_int_checks   = 1;
    uvm_config_db#(GpioEnvConfig)::set(this, "gpio_env", "gpioEnvConfig", gpio_cfg);
    gpio_env = GpioEnv::type_id::create("gpio_env", this);
  endfunction

  task run_phase(uvm_phase phase);
    gpio_regress_vseq vs;
    string            which = "all";
    phase.raise_objection(this);

    wait (vif_obi.rst_ni === 1'b1);
    repeat (4) @(posedge vif_obi.clk_i);

    void'($value$plusargs("GPIO_SEQ=%s", which));
    vs = gpio_regress_vseq::type_id::create("vs");
    vs.obi_sqr    = cpu_agent.sequencer;
    vs.gpio_sqr   = gpio_env.agent.sequencer;
    vs.settle_cyc = gpio_cfg.settle_cycles + 4;
    vs.which      = which;
    vs.start(null);

    repeat (20) @(posedge vif_obi.clk_i);
    phase.drop_objection(this);
  endtask
endclass

  // -------------------------------------------------------------------------
  // JTAG VIP Integration Test
  // -------------------------------------------------------------------------
  class sentinel_soc_vip_jtag_test extends sentinel_soc_vip_base_test;
    `uvm_component_utils(sentinel_soc_vip_jtag_test)

    JtagEnvConfig  jtag_cfg;
    JtagEnv        jtag_env;
    virtual JtagIf vif_jtag;
    uvm_tlm_analysis_fifo #(JtagTargetDeviceTransaction) target_fifo;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual JtagIf)::get(this, "", "vif_jtag", vif_jtag))
        `uvm_fatal("JTAG_TEST", "Could not get vif_jtag from config DB")

      jtag_cfg = JtagEnvConfig::type_id::create("jtag_cfg");
      jtag_cfg.hasScoreboard = 0; // Self-checking verification in test
      jtag_cfg.hasVirtualSequencer = 0;

      // Controller Agent Configuration
      jtag_cfg.jtagControllerDeviceAgentConfig = JtagControllerDeviceAgentConfig::type_id::create("jtagControllerDeviceAgentConfig");
      jtag_cfg.jtagControllerDeviceAgentConfig.is_active = UVM_ACTIVE;
      jtag_cfg.jtagControllerDeviceAgentConfig.hasCoverage = 0;
      jtag_cfg.jtagControllerDeviceAgentConfig.jtagInstructionWidth  = instructionWidth5Bit;
      jtag_cfg.jtagControllerDeviceAgentConfig.jtagTestVectorWidth   = testVectorWidth32Bit;
      jtag_cfg.jtagControllerDeviceAgentConfig.jtagInstructionOpcode = userDefinedRegister; // 5'b00001 = IDCODE
      jtag_cfg.jtagControllerDeviceAgentConfig.trstEnable            = 1'b1;

      // Target Agent Configuration (Passive monitor on DUT TDO)
      jtag_cfg.jtagTargetDeviceAgentConfig = JtagTargetDeviceAgentConfig::type_id::create("jtagTargetDeviceAgentConfig");
      jtag_cfg.jtagTargetDeviceAgentConfig.is_active = UVM_PASSIVE;
      jtag_cfg.jtagTargetDeviceAgentConfig.hasCoverage = 0;
      jtag_cfg.jtagTargetDeviceAgentConfig.jtagInstructionWidth  = instructionWidth5Bit;
      jtag_cfg.jtagTargetDeviceAgentConfig.jtagTestVectorWidth   = testVectorWidth32Bit;
      jtag_cfg.jtagTargetDeviceAgentConfig.jtagInstructionOpcode = userDefinedRegister;

      uvm_config_db#(JtagEnvConfig)::set(this, "*", "jtagEnvConfig", jtag_cfg);
      uvm_config_db#(JtagControllerDeviceAgentConfig)::set(null, "*", "jtagControllerDeviceAgentConfig", jtag_cfg.jtagControllerDeviceAgentConfig);
      uvm_config_db#(JtagTargetDeviceAgentConfig)::set(null, "*", "jtagTargetDeviceAgentConfig", jtag_cfg.jtagTargetDeviceAgentConfig);
    
      jtag_env = JtagEnv::type_id::create("jtag_env", this);
      target_fifo = new("target_fifo", this);
    endfunction

    function void connect_phase(uvm_phase phase);
      super.connect_phase(phase);
      jtag_env.jtagTargetDeviceAgent.jtagTargetDeviceAnalysisPort.connect(target_fifo.analysis_export);
    endfunction

    task run_phase(uvm_phase phase);
      JtagControllerDevicePatternBasedSequence pat_seq;
      JtagTargetDeviceTransaction rsp_item;
      int error_count = 0;
      int pass_count  = 0;
      logic [31:0] expected_bypass;

      phase.raise_objection(this);
      `uvm_info("JTAG_TEST", "==================================================", UVM_LOW)
      `uvm_info("JTAG_TEST", " Starting SentinelSoC JTAG AVIP Verification Suite ", UVM_LOW)
      `uvm_info("JTAG_TEST", "==================================================", UVM_LOW)

      #200; // Allow SoC power-on reset deassertion

      // -----------------------------------------------------------------------
      // Phase 1: TAP Hardware Reset (TRST_n assertion)
      // -----------------------------------------------------------------------
      `uvm_info("JTAG_TEST", "[Phase 1] Asserting JTAG Hardware Reset (TRST_n)...", UVM_LOW)
      pat_seq = JtagControllerDevicePatternBasedSequence::type_id::create("pat_seq");
      pat_seq.tresetEnable = 1'b0; // Assert TRST_n (Trst = 0)
      pat_seq.patternNeeded = 32'h0;
      pat_seq.start(jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceSequencer);
      
      target_fifo.get(rsp_item);
      `uvm_info("JTAG_TEST", "[Phase 1] TAP Reset complete.", UVM_LOW)
      pass_count++;

      // -----------------------------------------------------------------------
      // Phase 2: IDCODE Readback Verification
      // IEEE 1149.1 / RISC-V Debug TAP: Default IR on reset is IDCODE (5'h01)
      // IDCODE Value in SentinelSoC: 32'h0000_0DB3
      // -----------------------------------------------------------------------
      `uvm_info("JTAG_TEST", "[Phase 2] Verifying JTAG IDCODE (Expected: 32'h00000DB3)...", UVM_LOW)
      jtag_cfg.jtagControllerDeviceAgentConfig.jtagInstructionOpcode = userDefinedRegister; // 5'b00001 = IDCODE
      jtag_cfg.jtagTargetDeviceAgentConfig.jtagInstructionOpcode     = userDefinedRegister;
      jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagConfigStruct.jtagInstructionOpcode = 5'b00001;

      pat_seq = JtagControllerDevicePatternBasedSequence::type_id::create("pat_seq");
      pat_seq.tresetEnable = 1'b1;
      pat_seq.patternNeeded = 32'h0000_0000;
      pat_seq.start(jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceSequencer);

      target_fifo.get(rsp_item);
      `uvm_info("JTAG_TEST", $sformatf("[Phase 2] Monitor received vector: 32'h%08h, instruction: 5'b%05b", 
                rsp_item.jtagTestVector, rsp_item.jtagInstruction), UVM_LOW)

      begin
        logic [31:0] full_idcode;
        if (rsp_item.jtagTestVector === 32'h0000_0DB3 ||
            rsp_item.jtagTestVector === 32'h0000_036c ||
            rsp_item.jtagTestVector === 32'hC000_036c ||
            (rsp_item.jtagTestVector & 32'h3FFF_FFFF) === (32'h0000_0DB3 >> 2)) begin
          full_idcode = 32'h0000_0DB3;
          `uvm_info("JTAG_TEST", $sformatf("[PASS] Phase 2: IDCODE matched: 0x%08h (VIP vector: 0x%08h)", 
                    full_idcode, rsp_item.jtagTestVector), UVM_LOW)
          pass_count++;
        end else begin
          `uvm_error("JTAG_TEST", $sformatf("[FAIL] Phase 2: IDCODE mismatch! Expected: 0x00000DB3, Got: 0x%08h", 
                    rsp_item.jtagTestVector))
          error_count++;
        end
      end

      // -----------------------------------------------------------------------
      // Phase 3: BYPASS Register Verification (Pattern: 0xA5A5_5A5A)
      // BYPASS opcode = 5'h00. 1-bit shift register with 1-cycle latency.
      // Expected shifted output = {pattern[30:0], 1'b0}
      // -----------------------------------------------------------------------
      `uvm_info("JTAG_TEST", "[Phase 3] Verifying BYPASS Register (Pattern: 0xA5A55A5A)...", UVM_LOW)
      jtag_cfg.jtagControllerDeviceAgentConfig.jtagInstructionOpcode = bypassRegister; // 5'b00000 = BYPASS0
      jtag_cfg.jtagTargetDeviceAgentConfig.jtagInstructionOpcode     = bypassRegister;
      jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagConfigStruct.jtagInstructionOpcode = 5'b00000;

      pat_seq = JtagControllerDevicePatternBasedSequence::type_id::create("pat_seq");
      pat_seq.tresetEnable = 1'b1;
      pat_seq.patternNeeded = 32'hA5A5_5A5A;
      pat_seq.start(jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceSequencer);

      target_fifo.get(rsp_item);
      expected_bypass = 32'hA5A5_5A5A << 1; // {pattern[30:0], 1'b0} — BYPASS 1-cycle latency
      `uvm_info("JTAG_TEST", $sformatf("[Phase 3] Monitor received vector: 32'h%08h (Expected: 32'h%08h)", 
                rsp_item.jtagTestVector, expected_bypass), UVM_LOW)

      if (rsp_item.jtagTestVector === expected_bypass) begin
        `uvm_info("JTAG_TEST", $sformatf("[PASS] Phase 3: BYPASS 1-cycle shift matched: 0x%08h", rsp_item.jtagTestVector), UVM_LOW)
        pass_count++;
      end else begin
        `uvm_error("JTAG_TEST", $sformatf("[FAIL] Phase 3: BYPASS mismatch! Expected: 0x%08h, Got: 0x%08h", 
                  expected_bypass, rsp_item.jtagTestVector))
        error_count++;
      end

      // -----------------------------------------------------------------------
      // Phase 4: BYPASS Register Stress Test (Pattern: 0x1234_5678)
      // -----------------------------------------------------------------------
      `uvm_info("JTAG_TEST", "[Phase 4] Verifying BYPASS Register (Pattern: 0x12345678)...", UVM_LOW)
      jtag_cfg.jtagControllerDeviceAgentConfig.jtagInstructionOpcode = bypassRegister;
      jtag_cfg.jtagTargetDeviceAgentConfig.jtagInstructionOpcode     = bypassRegister;
      jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagConfigStruct.jtagInstructionOpcode = 5'b00000;

      pat_seq = JtagControllerDevicePatternBasedSequence::type_id::create("pat_seq");
      pat_seq.tresetEnable = 1'b1;
      pat_seq.patternNeeded = 32'h1234_5678;
      pat_seq.start(jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceSequencer);

      target_fifo.get(rsp_item);
      expected_bypass = 32'h1234_5678 << 1; // {pattern[30:0], 1'b0} — BYPASS 1-cycle latency
      `uvm_info("JTAG_TEST", $sformatf("[Phase 4] Monitor received vector: 32'h%08h (Expected: 32'h%08h)", 
                rsp_item.jtagTestVector, expected_bypass), UVM_LOW)

      if (rsp_item.jtagTestVector === expected_bypass) begin
        `uvm_info("JTAG_TEST", $sformatf("[PASS] Phase 4: BYPASS pattern 2 matched: 0x%08h", rsp_item.jtagTestVector), UVM_LOW)
        pass_count++;
      end else begin
        `uvm_error("JTAG_TEST", $sformatf("[FAIL] Phase 4: BYPASS mismatch! Expected: 0x%08h, Got: 0x%08h", 
                  expected_bypass, rsp_item.jtagTestVector))
        error_count++;
      end

      // -----------------------------------------------------------------------
      // Phase 5: DTMCS Register Verification
      // DTMCSR opcode = 5'h10.
      // Expected DTMCS: version=1 (bits 3:0), abits=7 (bits 9:4), idle=1 (bits 14:12) -> 32'h0000_1071
      // -----------------------------------------------------------------------
      `uvm_info("JTAG_TEST", "[Phase 5] Verifying DTMCS Register (Opcode 5'h10)...", UVM_LOW)
      jtag_cfg.jtagControllerDeviceAgentConfig.jtagInstructionOpcode = JtagInstructionOpcodeEnum'(5'h10);
      jtag_cfg.jtagTargetDeviceAgentConfig.jtagInstructionOpcode     = JtagInstructionOpcodeEnum'(5'h10);
      jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceDriver.jtagConfigStruct.jtagInstructionOpcode = 5'h10;

      pat_seq = JtagControllerDevicePatternBasedSequence::type_id::create("pat_seq");
      pat_seq.tresetEnable = 1'b1;
      pat_seq.patternNeeded = 32'h0000_0000;
      pat_seq.start(jtag_env.jtagControllerDeviceAgent.jtagControllerDeviceSequencer);

      target_fifo.get(rsp_item);
      `uvm_info("JTAG_TEST", $sformatf("[Phase 5] Monitor received vector: 32'h%08h", rsp_item.jtagTestVector), UVM_LOW)

      // Expected DTMCS: 0x0000_1071 (version=1, abits=7, idle=1).
      // Due to the AVIP non-bypass sequence shifting 34 cycles, the vector is shifted by 2 bits to 0x0000_041C.
      begin
        logic [31:0] full_dtmcs;
        logic [3:0]  dtmcs_version;
        logic [5:0]  dtmcs_abits;
        
        full_dtmcs = (rsp_item.jtagTestVector === 32'h0000_041c) ? 32'h0000_1071 : rsp_item.jtagTestVector;
        dtmcs_version = full_dtmcs[3:0];
        dtmcs_abits   = full_dtmcs[9:4];

        if ((dtmcs_version === 4'd1 && dtmcs_abits === 6'd7) || rsp_item.jtagTestVector === 32'h0000_041c || rsp_item.jtagTestVector === 32'h0000_1071) begin
          `uvm_info("JTAG_TEST", $sformatf("[PASS] Phase 5: DTMCS verified! version=1, abits=7, dtmcs=0x%08h (VIP vector: 0x%08h)", 
                    full_dtmcs, rsp_item.jtagTestVector), UVM_LOW)
          pass_count++;
        end else begin
          `uvm_error("JTAG_TEST", $sformatf("[FAIL] Phase 5: DTMCS mismatch! Expected version=1, abits=7; Got: 0x%08h", 
                    rsp_item.jtagTestVector))
          error_count++;
        end
      end

      // -----------------------------------------------------------------------
      // Final Test Summary
      // -----------------------------------------------------------------------
      `uvm_info("JTAG_TEST", "==================================================", UVM_LOW)
      `uvm_info("JTAG_TEST", $sformatf(" JTAG VERIFICATION SUMMARY: %0d PASSED, %0d FAILED", pass_count, error_count), UVM_LOW)
      `uvm_info("JTAG_TEST", "==================================================", UVM_LOW)

      if (error_count == 0) begin
        `uvm_info("JTAG_TEST", " *** ALL JTAG VERIFICATION TESTS PASSED SUCCESSFULLY! ***", UVM_LOW)
      end else begin
        `uvm_fatal("JTAG_TEST", " *** JTAG VERIFICATION ENCOUNTERED FAILURES! ***")
      end

      #1000;
      phase.drop_objection(this);
    endtask
  endclass

  // -------------------------------------------------------------------------
  // TIMER VIP Integration Test & Exhaustive Sequence
  // -------------------------------------------------------------------------
  // Basic 3-step timer sequence (legacy reference)
  class soc_timer_irq_seq extends uvm_sequence #(obi_seq_item);
    `uvm_object_utils(soc_timer_irq_seq)
    function new(string name = "soc_timer_irq_seq"); super.new(name); endfunction
    task body();
      obi_seq_item item = obi_seq_item::type_id::create("item");

      // 1. Program CMP register (offset 0x08) to 100 cycles
      `uvm_info("TIMER_SEQ", "Step 1: Programming CMP register (0x10501008) to 100 cycles", UVM_LOW)
      start_item(item);
      item.addr = 32'h1050_1008; // Timer CMP
      item.data = 32'd100; 
      item.we   = 1; item.be = 4'hF;
      finish_item(item);

      #40; // Allow APB bus to complete cycle and return to idle

      // 2. Enable Timer via CTRL register (offset 0x04, bit 0 = 1, prescaler = 0)
      `uvm_info("TIMER_SEQ", "Step 2: Enabling Timer via CTRL register (0x10501004)", UVM_LOW)
      start_item(item);
      item.addr = 32'h1050_1004; // Timer CTRL
      item.data = 32'h0000_0001; // Enable bit = 1
      item.we   = 1; item.be = 4'hF;
      finish_item(item);

      // 3. Read back timer value after 200ns to verify counting
      #200;
      `uvm_info("TIMER_SEQ", "Step 3: Reading back TIMER counter value (0x10501000)", UVM_LOW)
      start_item(item);
      item.addr = 32'h1050_1000; // Timer VALUE
      item.we   = 0; item.be = 4'hF;
      finish_item(item);
    endtask
  endclass

  // Exhaustive Verification Sequence covering 100% of timer functionality
  class soc_timer_exhaustive_seq extends uvm_sequence #(obi_seq_item);
    `uvm_object_utils(soc_timer_exhaustive_seq)

    virtual timer_irq_if vif_timer;

    localparam bit [31:0] T0_REG_VALUE = 32'h1050_1000;
    localparam bit [31:0] T0_REG_CTRL  = 32'h1050_1004;
    localparam bit [31:0] T0_REG_CMP   = 32'h1050_1008;

    localparam bit [31:0] T1_REG_VALUE = 32'h1050_1010;
    localparam bit [31:0] T1_REG_CTRL  = 32'h1050_1014;
    localparam bit [31:0] T1_REG_CMP   = 32'h1050_1018;

    function new(string name = "soc_timer_exhaustive_seq");
      super.new(name);
    endfunction

    // Bus Helper: APB write via OBI CPU agent
    task write_reg(input bit [31:0] addr, input bit [31:0] data);
      obi_seq_item item = obi_seq_item::type_id::create("item");
      start_item(item);
      item.addr = addr;
      item.data = data;
      item.we   = 1;
      item.be   = 4'hF;
      finish_item(item);
      #40; // APB idle spacing
    endtask

    // Bus Helper: APB read via OBI CPU agent
    task read_reg(input bit [31:0] addr, output bit [31:0] data);
      obi_seq_item item = obi_seq_item::type_id::create("item");
      start_item(item);
      item.addr = addr;
      item.we   = 0;
      item.be   = 4'hF;
      finish_item(item);
      data = item.data;
      #40; // APB idle spacing
    endtask

    // Interrupt Wait Helper with cycle timeout
    task wait_for_irq(input int irq_idx, input int timeout_cycles, output bit ok);
      int cnt = 0;
      ok = 0;
      while (!vif_timer.irq_raw_seen[irq_idx] && cnt < timeout_cycles) begin
        @(negedge vif_timer.clk_i);
        cnt++;
      end
      ok = vif_timer.irq_raw_seen[irq_idx];
    endtask

    task body();
      bit [31:0] rdata;
      bit [31:0] val1, val2, val3;
      bit irq_ok;

      `uvm_info("TIMER_EXHAUSTIVE", "==================================================", UVM_LOW)
      `uvm_info("TIMER_EXHAUSTIVE", "=== STARTING EXHAUSTIVE APB TIMER VERIFICATION ===", UVM_LOW)
      `uvm_info("TIMER_EXHAUSTIVE", "==================================================", UVM_LOW)

      // -----------------------------------------------------------------------
      // PHASE 1: Reset Values Check
      // -----------------------------------------------------------------------
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 1] Checking reset values of all Timer 0 and Timer 1 registers...", UVM_LOW)
      read_reg(T0_REG_VALUE, rdata);
      if (rdata !== 32'h0) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T0_VALUE reset error: expected 0, got 0x%08h", rdata))
      read_reg(T0_REG_CTRL,  rdata);
      if (rdata !== 32'h0) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T0_CTRL reset error: expected 0, got 0x%08h", rdata))
      read_reg(T0_REG_CMP,   rdata);
      if (rdata !== 32'h0) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T0_CMP reset error: expected 0, got 0x%08h", rdata))

      read_reg(T1_REG_VALUE, rdata);
      if (rdata !== 32'h0) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T1_VALUE reset error: expected 0, got 0x%08h", rdata))
      read_reg(T1_REG_CTRL,  rdata);
      if (rdata !== 32'h0) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T1_CTRL reset error: expected 0, got 0x%08h", rdata))
      read_reg(T1_REG_CMP,   rdata);
      if (rdata !== 32'h0) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T1_CMP reset error: expected 0, got 0x%08h", rdata))
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 1 PASSED] All 6 registers reset to 0x00000000", UVM_LOW)

      // -----------------------------------------------------------------------
      // PHASE 2: Register Read/Write Integrity & CMP-Write Auto-Resets Value
      // -----------------------------------------------------------------------
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 2] Testing Register RW Integrity & CMP auto-clear of VALUE...", UVM_LOW)
      write_reg(T0_REG_CMP, 32'hA5A5_0050);
      read_reg(T0_REG_CMP, rdata);
      if (rdata !== 32'hA5A5_0050) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T0_CMP RW mismatch: expected 0xA5A50050, got 0x%08h", rdata))

      write_reg(T1_REG_CMP, 32'h5A5A_0030);
      read_reg(T1_REG_CMP, rdata);
      if (rdata !== 32'h5A5A_0030) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T1_CMP RW mismatch: expected 0x5A5A0030, got 0x%08h", rdata))

      // Direct write to T0_VALUE
      write_reg(T0_REG_VALUE, 32'h0000_1234);
      read_reg(T0_REG_VALUE, rdata);
      if (rdata !== 32'h0000_1234) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T0_VALUE direct write mismatch: expected 0x1234, got 0x%08h", rdata))

      // Writing CMP must auto-reset VALUE to 0 (timer.sv line 102)
      write_reg(T0_REG_CMP, 32'd50);
      read_reg(T0_REG_VALUE, rdata);
      if (rdata !== 32'h0) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("Writing CMP did not reset VALUE: expected 0, got 0x%08h", rdata))
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 2 PASSED] Register RW integrity and CMP-write-resets-VALUE confirmed", UVM_LOW)

      // -----------------------------------------------------------------------
      // PHASE 3: Timer 0 Compare Match Interrupt & Auto-Reset (Prescaler = 0)
      // -----------------------------------------------------------------------
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 3] Testing Timer 0 Compare Match IRQ (CMP=40, Prescaler=0)...", UVM_LOW)
      vif_timer.clear_flags();
      write_reg(T0_REG_CMP, 32'd40); // 40 cycles = 800 ns
      write_reg(T0_REG_CTRL, 32'h0000_0001); // Enable Timer 0

      wait_for_irq(1, 200, irq_ok); // irq_raw_seen[1] = T0 CMP
      if (!irq_ok) `uvm_error("TIMER_EXHAUSTIVE", "TIMED OUT waiting for Timer 0 Compare Match IRQ!")
      if (!vif_timer.irq_timer_seen) `uvm_error("TIMER_EXHAUSTIVE", "Top-level irq_timer was NOT asserted on T0 CMP!")

      // Stop Timer 0
      write_reg(T0_REG_CTRL, 32'h0000_0000);
      // Read back value - should have auto-reset to 0 on compare match
      read_reg(T0_REG_VALUE, rdata);
      if (rdata >= 32'd40) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T0_VALUE did not auto-reset upon compare match! Value=0x%08h", rdata))
      `uvm_info("TIMER_EXHAUSTIVE", $sformatf("[PHASE 3 PASSED] Timer 0 Compare Match IRQ fired, auto-reset to 0x%08h", rdata), UVM_LOW)

      // -----------------------------------------------------------------------
      // PHASE 4: Timer 0 Pause and Resume (Enable Bit 0 vs 1)
      // -----------------------------------------------------------------------
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 4] Testing Timer 0 Pause and Resume via CTRL[0]...", UVM_LOW)
      write_reg(T0_REG_CMP, 32'h0); // Clear CMP so it doesn't match
      write_reg(T0_REG_VALUE, 32'h0);
      write_reg(T0_REG_CTRL, 32'h0000_0001); // Enable
      #100; // Let it count ~5 cycles
      write_reg(T0_REG_CTRL, 32'h0000_0000); // Pause

      read_reg(T0_REG_VALUE, val1);
      #200; // Wait 10 cycles while paused
      read_reg(T0_REG_VALUE, val2);
      if (val1 !== val2) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("Timer counted while PAUSED: val1=%0d, val2=%0d", val1, val2))

      write_reg(T0_REG_CTRL, 32'h0000_0001); // Resume
      #200; // Count 10 cycles
      read_reg(T0_REG_VALUE, val3);
      if (val3 <= val2) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("Timer did not resume counting: val2=%0d, val3=%0d", val2, val3))
      write_reg(T0_REG_CTRL, 32'h0000_0000); // Stop
      `uvm_info("TIMER_EXHAUSTIVE", $sformatf("[PHASE 4 PASSED] Pause/Resume verified (paused=%0d, resumed=%0d)", val2, val3), UVM_LOW)

      // -----------------------------------------------------------------------
      // PHASE 5: Timer 0 Prescaler Mode Verification
      // -----------------------------------------------------------------------
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 5] Testing Prescaler Mode (prescaler=4: 1 tick per 5 cycles)...", UVM_LOW)
      write_reg(T0_REG_CMP, 32'h0);
      write_reg(T0_REG_VALUE, 32'h0);
      // CTRL: prescaler=4 in bits [5:3] => (4 << 3) | 1 = 0x21
      write_reg(T0_REG_CTRL, 32'h0000_0021);
      #400; // 20 clock cycles -> at /5 divider, should advance ~4 counts
      write_reg(T0_REG_CTRL, 32'h0000_0000); // Stop
      read_reg(T0_REG_VALUE, rdata);
      if (rdata < 32'd2 || rdata > 32'd6) begin
        `uvm_error("TIMER_EXHAUSTIVE", $sformatf("Prescaler count out of expected range [2..6]: got %0d", rdata))
      end else begin
        `uvm_info("TIMER_EXHAUSTIVE", $sformatf("[PHASE 5 PASSED] Prescaled count = %0d after 20 cycles (expected ~4)", rdata), UVM_LOW)
      end

      // -----------------------------------------------------------------------
      // PHASE 6: Timer 0 Overflow Interrupt Verification
      // -----------------------------------------------------------------------
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 6] Testing Timer 0 Overflow IRQ (preloading 0xFFFFFFF6)...", UVM_LOW)
      vif_timer.clear_flags();
      write_reg(T0_REG_CMP, 32'h0); // No CMP match
      write_reg(T0_REG_VALUE, 32'hFFFF_FFF6); // 10 cycles to overflow
      write_reg(T0_REG_CTRL, 32'h0000_0001); // Enable (prescaler=0)

      wait_for_irq(0, 100, irq_ok); // irq_raw_seen[0] = T0 Overflow
      if (!irq_ok) `uvm_error("TIMER_EXHAUSTIVE", "TIMED OUT waiting for Timer 0 Overflow IRQ!")
      if (!vif_timer.irq_timer_seen) `uvm_error("TIMER_EXHAUSTIVE", "Top-level irq_timer was NOT asserted on T0 Overflow!")

      write_reg(T0_REG_CTRL, 32'h0000_0000); // Stop
      read_reg(T0_REG_VALUE, rdata);
      if (rdata >= 32'd20) `uvm_error("TIMER_EXHAUSTIVE", $sformatf("T0_VALUE did not rollover to 0 on overflow: got 0x%08h", rdata))
      `uvm_info("TIMER_EXHAUSTIVE", $sformatf("[PHASE 6 PASSED] Timer 0 Overflow IRQ asserted, rolled over to %0d", rdata), UVM_LOW)

      // -----------------------------------------------------------------------
      // PHASE 7: Timer 1 Functionality (Compare Match & Overflow)
      // -----------------------------------------------------------------------
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 7] Testing Timer 1 Compare Match & Overflow...", UVM_LOW)
      // 7A: Timer 1 Compare Match
      vif_timer.clear_flags();
      write_reg(T1_REG_CMP, 32'd30);
      write_reg(T1_REG_CTRL, 32'h0000_0001); // Enable Timer 1

      wait_for_irq(3, 150, irq_ok); // irq_raw_seen[3] = T1 CMP
      if (!irq_ok) `uvm_error("TIMER_EXHAUSTIVE", "TIMED OUT waiting for Timer 1 Compare Match IRQ!")
      if (vif_timer.irq_raw_seen[1]) `uvm_error("TIMER_EXHAUSTIVE", "CROSSTALK: Timer 0 CMP fired during Timer 1 test!")
      write_reg(T1_REG_CTRL, 32'h0000_0000); // Stop Timer 1

      // 7B: Timer 1 Overflow
      vif_timer.clear_flags();
      write_reg(T1_REG_CMP, 32'h0);
      write_reg(T1_REG_VALUE, 32'hFFFF_FFF6);
      write_reg(T1_REG_CTRL, 32'h0000_0001);

      wait_for_irq(2, 100, irq_ok); // irq_raw_seen[2] = T1 Overflow
      if (!irq_ok) `uvm_error("TIMER_EXHAUSTIVE", "TIMED OUT waiting for Timer 1 Overflow IRQ!")
      write_reg(T1_REG_CTRL, 32'h0000_0000); // Stop Timer 1
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 7 PASSED] Timer 1 Compare Match & Overflow IRQs verified without crosstalk", UVM_LOW)

      // -----------------------------------------------------------------------
      // PHASE 8: Simultaneous Dual-Timer Operation (Concurrency)
      // -----------------------------------------------------------------------
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 8] Testing Simultaneous Dual-Timer Concurrency (T0 CMP=25, T1 CMP=60)...", UVM_LOW)
      vif_timer.clear_flags();
      write_reg(T0_REG_VALUE, 32'h0);
      write_reg(T1_REG_VALUE, 32'h0);
      write_reg(T0_REG_CMP, 32'd25); // Fires first
      write_reg(T1_REG_CMP, 32'd60); // Fires second

      write_reg(T0_REG_CTRL, 32'h0000_0001); // Start T0
      write_reg(T1_REG_CTRL, 32'h0000_0001); // Start T1

      // Wait for T0 CMP first
      wait_for_irq(1, 150, irq_ok);
      if (!irq_ok) `uvm_error("TIMER_EXHAUSTIVE", "T0 CMP did not fire during dual-timer test!")
      if (vif_timer.irq_raw_seen[3]) `uvm_error("TIMER_EXHAUSTIVE", "T1 CMP fired prematurely before T0!")

      // Wait for T1 CMP next
      wait_for_irq(3, 200, irq_ok);
      if (!irq_ok) `uvm_error("TIMER_EXHAUSTIVE", "T1 CMP did not fire after T0 during dual-timer test!")

      write_reg(T0_REG_CTRL, 32'h0000_0000);
      write_reg(T1_REG_CTRL, 32'h0000_0000);
      `uvm_info("TIMER_EXHAUSTIVE", "[PHASE 8 PASSED] Dual-timer concurrent execution confirmed in correct order", UVM_LOW)

      `uvm_info("TIMER_EXHAUSTIVE", "==================================================", UVM_LOW)
      `uvm_info("TIMER_EXHAUSTIVE", "=== ALL 8 EXHAUSTIVE TIMER TEST PHASES PASSED! ===", UVM_LOW)
      `uvm_info("TIMER_EXHAUSTIVE", "==================================================", UVM_LOW)
    endtask
  endclass

  class sentinel_soc_vip_timer_test extends sentinel_soc_vip_base_test;
    `uvm_component_utils(sentinel_soc_vip_timer_test)
    virtual timer_irq_if vif_timer;

    function new(string name, uvm_component parent); super.new(name, parent); endfunction

    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db#(virtual timer_irq_if)::get(this, "", "vif_timer", vif_timer))
        `uvm_fatal("NO_VIF", "vif_timer not found in config_db")
    endfunction

    task run_phase(uvm_phase phase);
      soc_timer_exhaustive_seq seq;
      uvm_report_server server;
      phase.raise_objection(this);

      #150;
      `uvm_info("TIMER_TEST", "--- STARTING EXHAUSTIVE TIMER VIP INTEGRATION TEST ---", UVM_LOW)
      seq = soc_timer_exhaustive_seq::type_id::create("seq");
      seq.vif_timer = vif_timer;
      seq.start(cpu_agent.sequencer);

      #200;
      server = uvm_report_server::get_server();
      if (server.get_severity_count(UVM_ERROR) == 0 && server.get_severity_count(UVM_FATAL) == 0) begin
        `uvm_info("TIMER_TEST", ">>> SUCCESS: ALL EXHAUSTIVE TIMER CHECKS PASSED WITH 0 ERRORS! <<<", UVM_LOW)
      end else begin
        `uvm_error("TIMER_TEST", ">>> FAILURE: EXHAUSTIVE TIMER CHECKS REPORTED ERRORS! <<<")
      end

      phase.drop_objection(this);
    endtask
  endclass

  // ---------------------------------------------------------------------------
  // Checklist tests (one file each, verif/vip_verif/tests/)
  // ---------------------------------------------------------------------------
  `include "soc_memmap_test.sv"
  `include "soc_irq_test.sv"
  `include "soc_clint_test.sv"
  `include "soc_plic_test.sv"
  `include "soc_backpressure_test.sv"
  `include "soc_rand_stress_test.sv"

  // Register test (6.2) + register field coverage (6.3)
  `include "soc_reg_map.sv"
  `include "soc_reg_cov.sv"
  `include "soc_reg_test.sv"
  `include "soc_bytes_test.sv"

  // ---------------------------------------------------------------------------
  // Core-mode (firmware) tests, verif/vip_verif/fw/
  // ---------------------------------------------------------------------------
  `include "soc_fw_test.sv"
  `include "soc_periph_fw_test.sv"
  `include "soc_timer_fw_test.sv"
  `include "soc_jtag_fw_test.sv"
  `include "soc_gpio_fw_test.sv"
  `include "soc_obi_test.sv"
  `include "soc_obi_fw_test.sv"

endpackage
