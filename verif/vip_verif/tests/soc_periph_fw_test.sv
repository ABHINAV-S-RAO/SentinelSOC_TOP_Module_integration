// =============================================================================
// soc_periph_fw_test.sv -- Core-mode test for G6 6.12 bare-metal peripherals
//
// Boots software/tests/g6/g6_periph_baremetal.S on the real Ibex core, drives
// external UART RX and GPIO pins in lockstep with MB_PROGRESS, passively sniffs
// SPI2 MOSI on the pins, and verifies UART transcript + pin observations.
//
// Run: cd verif/vip_verif && make test T=soc_periph_fw_test CORE=1
// =============================================================================

class soc_periph_fw_test extends soc_fw_base_test;
  `uvm_component_utils(soc_periph_fw_test)

  virtual gpio_if      vif_gpio;
  virtual SpiInterface vif_spi;
  SpiEnvConfig         spi_cfg;
  SpiEnv               spi_env;

  bit          spi2_seen;
  logic [39:0] spi2_rx_bits;
  int unsigned spi2_bit_cnt;
  logic [7:0]  gpio_out_obs;
  bit          gpio_out_ok;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    image       = "g6_periph_baremetal";
    run_timeout = 3_000_000;
  endfunction

  function void build_phase(uvm_phase phase);
    spi_fd_error_catcher fd_catcher;
    super.build_phase(phase);
    fd_catcher = new();
    uvm_report_cb::add(null, fd_catcher);

    if (!uvm_config_db#(virtual gpio_if)::get(this, "", "vif_gpio", vif_gpio))
      `uvm_fatal("PERIPH_FW", "vif_gpio not found in config_db")
    if (!uvm_config_db#(virtual SpiInterface)::get(this, "", "vif_spi", vif_spi))
      `uvm_fatal("PERIPH_FW", "vif_spi not found in config_db")

    // Active SPI slave responder keeps miso0 valid whenever SPI2 asserts cs[0]=0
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
  endfunction

  task monitor_spi2();
    spi2_seen    = 1'b0;
    spi2_rx_bits = '0;
    spi2_bit_cnt = 0;
    wait (vif_fw.boot_done === 1'b1);
    forever begin
      @(negedge vif_spi.cs[0]);
      spi2_bit_cnt = 0;
      spi2_rx_bits = '0;
      while (vif_spi.cs[0] === 1'b0) begin
        @(posedge vif_spi.sclk or posedge vif_spi.cs[0]);
        if (vif_spi.cs[0] === 1'b0) begin
          spi2_rx_bits = {spi2_rx_bits[38:0], vif_spi.mosi0};
          spi2_bit_cnt++;
        end
      end
      if (spi2_bit_cnt == 40) spi2_seen = 1'b1;
    end
  endtask

  task stimulus();
    spi2_seen   = 1'b0;
    gpio_out_ok = 1'b0;

    fork
      monitor_spi2();
      begin : SPI2_SLAVE_RESPONDER
        forever begin
          SpiSlaveFdCpol0Cpha0Seq slave_seq;
          slave_seq = SpiSlaveFdCpol0Cpha0Seq::type_id::create("slave_seq");
          slave_seq.start(spi_env.spiSlaveAgent[0].spiSlaveSequencer);
        end
      end
    join_none

    // Step 10: Firmware ready for UART RX bytes (0xA5, 0x5A, 0x3C)
    wait (vif_fw.progress == 32'd10 || vif_fw.result !== 32'h0);
    if (vif_fw.result !== 32'h0) return;
    repeat (300) @(posedge vif_fw.clk_i);
    vif_fw.uart_send(8'hA5);
    repeat (64) @(posedge vif_fw.clk_i);
    vif_fw.uart_send(8'h5A);
    repeat (64) @(posedge vif_fw.clk_i);
    vif_fw.uart_send(8'h3C);

    // Step 20: Firmware finished GPIO output test and awaits input 4'h6 on [3:0]
    wait (vif_fw.progress == 32'd20 || vif_fw.result !== 32'h0);
    if (vif_fw.result !== 32'h0) return;
    gpio_out_obs = vif_gpio.gpio_pins[23:16];
    gpio_out_ok  = (gpio_out_obs === 8'hF0);

    @(posedge vif_fw.clk_i);
    vif_gpio.drv_val[3:0] = 4'h6;
    vif_gpio.drv_en[3:0]  = 4'hF;

    // Step 21: Firmware armed GPIO interrupts (pin0 rising, pin1 falling)
    wait (vif_fw.progress == 32'd21 || vif_fw.result !== 32'h0);
    if (vif_fw.result !== 32'h0) begin
      vif_gpio.drv_en[3:0] = 4'h0;
      return;
    end
    repeat (20) @(posedge vif_fw.clk_i);
    vif_gpio.drv_val[1:0] = 2'b01;     // pin0: 0->1 (rise), pin1: 1->0 (fall)

    // Step 22: Firmware finished GPIO IRQ check -> release pins
    wait (vif_fw.progress >= 32'd22 || vif_fw.result !== 32'h0);
    vif_gpio.drv_en[3:0] = 4'h0;
  endtask

  function void final_checks();
    if (!vif_fw.uart_has("[PERIPH] UART_TX_BANNER_OK"))
      `uvm_error("PERIPH_FW", "UART TX banner missing from firmware transcript")
    if (!vif_fw.uart_has("[PERIPH] ALL_PERIPHERALS_OK"))
      `uvm_error("PERIPH_FW", "Completion banner missing from firmware transcript")
    if (!spi2_seen || spi2_rx_bits !== 40'hA5_12345678)
      `uvm_error("PERIPH_FW", $sformatf("SPI2 pin check failed: seen=%0b bits=%010h (expected A512345678)",
                                        spi2_seen, spi2_rx_bits))
    if (!gpio_out_ok)
      `uvm_error("PERIPH_FW", $sformatf("GPIO output pin mismatch: observed [23:16]=%02h (expected F0)",
                                        gpio_out_obs))
  endfunction
endclass
