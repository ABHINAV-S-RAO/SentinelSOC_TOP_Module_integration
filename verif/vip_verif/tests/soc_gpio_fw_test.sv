// =============================================================================
// soc_gpio_fw_test -- Exhaustive core-mode APB GPIO test (core as APB/PLIC
//                     driver + external GpioEnv active pin driver & monitor).
//
// Boots software/tests/g6/g6_gpio_fw.S on real Ibex and drives/checks the 32
// external GPIO pads through GpioEnv (`GpioDriver` + `GpioMonitor`), synced via
// MB_PROGRESS (core->TB) and vif_fw.uart_send(token) (TB->core).
// =============================================================================
class soc_gpio_pin_seq extends uvm_sequence #(gpio_pin_txn);
  `uvm_object_utils(soc_gpio_pin_seq)

  bit [31:0]   drv_en;
  bit [31:0]   drv_val;
  int unsigned hold_cycles = 10;

  function new(string name = "soc_gpio_pin_seq");
    super.new(name);
  endfunction

  task body();
    gpio_pin_txn g = gpio_pin_txn::type_id::create("g");
    start_item(g);
    g.drv_en      = drv_en;
    g.drv_val     = drv_val;
    g.hold_cycles = hold_cycles;
    finish_item(g);
  endtask
endclass

class soc_gpio_fw_test extends soc_fw_base_test;
  `uvm_component_utils(soc_gpio_fw_test)

  GpioEnvConfig gpio_cfg;
  GpioEnv       gpio_env;
  uvm_tlm_analysis_fifo #(gpio_mon_txn) mon_fifo;
  int           pin_checks_done;

  function new(string name = "soc_gpio_fw_test", uvm_component parent = null);
    super.new(name, parent);
    image       = "g6_gpio_fw";
    run_timeout = 5_000_000;
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    gpio_cfg = GpioEnvConfig::type_id::create("gpio_cfg");
    gpio_cfg.gpioAgentConfig = GpioAgentConfig::type_id::create("gpio_agent_cfg");
    gpio_cfg.gpioAgentConfig.isActive = UVM_ACTIVE;
    gpio_cfg.hasScoreboard = 0; // vif_obi is unwired in core mode
    uvm_config_db#(GpioEnvConfig)::set(this, "gpio_env", "gpioEnvConfig", gpio_cfg);
    gpio_env = GpioEnv::type_id::create("gpio_env", this);
    mon_fifo = new("mon_fifo", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    gpio_env.agent.monitor.ap.connect(mon_fifo.analysis_export);
  endfunction

  task automatic drive_pins(bit [31:0] en, bit [31:0] val, int unsigned hold_cyc = 10);
    soc_gpio_pin_seq s = soc_gpio_pin_seq::type_id::create("s");
    s.drv_en      = en;
    s.drv_val     = val;
    s.hold_cycles = hold_cyc;
    s.start(gpio_env.agent.sequencer);
  endtask

  task automatic check_pins(string label, logic [31:0] exp_pins);
    gpio_mon_txn m;
    mon_fifo.flush();
    repeat (4) mon_fifo.get(m);
    pin_checks_done++;
    if (m.pins !== exp_pins)
      `uvm_error("GPIO_FW", $sformatf(
          "%s pin mismatch: got 0x%08x, exp 0x%08x", label, m.pins, exp_pins))
    else
      `uvm_info("GPIO_FW", $sformatf(
          "%s pin OK: 0x%08x", label, m.pins), UVM_LOW)
  endtask

  task automatic wait_step(int unsigned step);
    wait (vif_fw.progress == step);
  endtask

  task stimulus();
    byte unsigned rx_tok;

    // Phase 3: Core output drive -> GpioMonitor pin checks
    wait_step(10); check_pins("Out 0xAAAAAAAA", 32'hAAAA_AAAA); vif_fw.uart_send(8'd10);
    wait_step(11); check_pins("Out 0x55555555", 32'h5555_5555); vif_fw.uart_send(8'd11);
    wait_step(12); check_pins("Out 0xFFFFFFFF", 32'hFFFF_FFFF); vif_fw.uart_send(8'd12);
    wait_step(13); check_pins("Out SET/CLR",    32'hF0F0_FFFF); vif_fw.uart_send(8'd13);
    wait_step(14); check_pins("Out release",    32'h0000_0000); vif_fw.uart_send(8'd14);

    // Phase 4: External GpioDriver inputs -> Core PADIN checks
    wait_step(20); drive_pins(32'hFFFF_FFFF, 32'hAAAA_AAAA, 10); vif_fw.uart_send(8'd20);
    wait_step(21); drive_pins(32'hFFFF_FFFF, 32'h5555_5555, 10); vif_fw.uart_send(8'd21);
    wait_step(22); drive_pins(32'hFFFF_FFFF, 32'hFFFF_FFFF, 10); vif_fw.uart_send(8'd22);
    wait_step(23); drive_pins(32'hFFFF_FFFF, 32'h1234_5678, 10); vif_fw.uart_send(8'd23);
    wait_step(24); drive_pins(32'hFFFF_FFFF, 32'h8765_4321, 10); vif_fw.uart_send(8'd24);
    wait_step(25); drive_pins(32'hFFFF_FFFF, 32'h0000_0000, 10); vif_fw.uart_send(8'd25);

    // Phase 5: Mixed bidirectional split (core + external VIP driving simultaneously)
    wait_step(30);
    drive_pins(32'h0000_FFFF, 32'h0000_5AA5, 10);
    check_pins("Mixed upper-core/lower-VIP", 32'hA55A_5AA5);
    vif_fw.uart_send(8'd30);

    wait_step(31); drive_pins(32'hFFFF_0000, 32'hC33C_0000, 10); vif_fw.uart_send(8'd31);
    wait_step(32); check_pins("Mixed lower-core/upper-VIP", 32'hC33C_3CC3); vif_fw.uart_send(8'd32);
    wait_step(33); drive_pins(32'h0, 32'h0, 6); vif_fw.uart_send(8'd33);

    // Phase 6: GPIOEN per-nibble input clock gating
    wait_step(40); drive_pins(32'hFFFF_FFFF, 32'hFFFF_FFFF, 10); vif_fw.uart_send(8'd40);
    wait_step(41); drive_pins(32'hFFFF_FFFF, 32'h0000_0000, 10); vif_fw.uart_send(8'd41);

    // Phase 7: Interrupts across all 32 pins (FALL, RISE, BOTH, NONE)
    // 7a: FALL
    wait_step(50); drive_pins(32'hFFFF_FFFF, 32'h0000_0000, 10); vif_fw.uart_send(8'd50);
    wait_step(51); drive_pins(32'hFFFF_FFFF, 32'hFFFF_FFFF, 10); vif_fw.uart_send(8'd51);
    wait_step(52); drive_pins(32'hFFFF_FFFF, 32'h0000_0000, 16); vif_fw.uart_send(8'd52);

    // 7b: RISE
    wait_step(53); drive_pins(32'hFFFF_FFFF, 32'hFFFF_FFFF, 10); vif_fw.uart_send(8'd53);
    wait_step(54); drive_pins(32'hFFFF_FFFF, 32'h0000_0000, 10); vif_fw.uart_send(8'd54);
    wait_step(55); drive_pins(32'hFFFF_FFFF, 32'hFFFF_FFFF, 16); vif_fw.uart_send(8'd55);

    // 7c: BOTH
    wait_step(56); drive_pins(32'hFFFF_FFFF, 32'h0000_0000, 16); vif_fw.uart_send(8'd56);
    wait_step(57); drive_pins(32'hFFFF_FFFF, 32'hFFFF_FFFF, 16); vif_fw.uart_send(8'd57);

    // 7d: NONE + mask
    wait_step(58);
    drive_pins(32'hFFFF_FFFF, 32'h0000_0000, 8);
    drive_pins(32'hFFFF_FFFF, 32'hFFFF_FFFF, 8);
    drive_pins(32'h0000_0000, 32'h0000_0000, 6);
    vif_fw.uart_send(8'd58);
  endtask

  function void final_checks();
    if (!vif_fw.uart_has("[GPIO_FW] ALL_GPIO_CHECKS_OK"))
      `uvm_error("GPIO_FW", "Expected UART completion banner '[GPIO_FW] ALL_GPIO_CHECKS_OK' not seen")
    if (pin_checks_done < 7)
      `uvm_error("GPIO_FW", $sformatf("Expected >=7 GpioMonitor pin checks, ran %0d", pin_checks_done))
    `uvm_info("GPIO_FW", $sformatf(
        "PASS: %0d firmware checks, %0d pin checks via GpioEnv",
        vif_fw.checks, pin_checks_done), UVM_LOW)
  endfunction
endclass
