// =============================================================================
// soc_timer_fw_test -- core-mode APB Timer 0 & 1 verification test (6.4/6.16).
//
// Boots software/tests/g6/g6_timer_fw.S on real Ibex and monitors the physical
// APB timer interrupt wires via the timer_irq_if VIP ("vif_timer") alongside
// the firmware mailbox ("vif_fw"). Verifies all 4 raw timer IRQ sources
// (T0 ovf, T0 cmp, T1 ovf, T1 cmp) and combined irq_timer_periph fire on chip.
// =============================================================================
class soc_timer_fw_test extends soc_fw_base_test;
  `uvm_component_utils(soc_timer_fw_test)

  virtual timer_irq_if vif_timer;

  function new(string name = "soc_timer_fw_test", uvm_component parent = null);
    super.new(name, parent);
    image       = "g6_timer_fw";
    run_timeout = 3_000_000;
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual timer_irq_if)::get(this, "", "vif_timer", vif_timer))
      `uvm_fatal("TIMER_FW", "Cannot get vif_timer")
  endfunction

  task stimulus();
    logic [3:0] prev_raw = 4'h0;
    forever begin
      @(vif_timer.irq_raw_seen or vif_fw.result);
      if (vif_timer.irq_raw_seen !== prev_raw) begin
        `uvm_info("TIMER_FW", $sformatf(
            "Observed raw timer IRQs = 0b%04b (irq_timer_seen=%0b) @ progress=%0d",
            vif_timer.irq_raw_seen, vif_timer.irq_timer_seen, vif_fw.progress), UVM_LOW)
        prev_raw = vif_timer.irq_raw_seen;
      end
      if (vif_fw.result != 32'h0) break;
    end
  endtask

  function void final_checks();
    if (!vif_fw.uart_has("[TIMER_FW] ALL_TIMER_CHECKS_OK"))
      `uvm_error("TIMER_FW", "Expected UART completion banner '[TIMER_FW] ALL_TIMER_CHECKS_OK' not seen")
    if (vif_timer.irq_raw_seen !== 4'hF)
      `uvm_error("TIMER_FW", $sformatf(
          "Not all 4 raw timer IRQs observed via timer_irq_if VIP: got 0b%04b, exp 0b1111",
          vif_timer.irq_raw_seen))
    if (vif_timer.irq_timer_seen !== 1'b1)
      `uvm_error("TIMER_FW", "Combined irq_timer_periph never asserted on timer_irq_if VIP")
    `uvm_info("TIMER_FW", $sformatf(
        "PASS: %0d firmware checks, timer_irq_if irq_raw_seen=0b%04b, irq_timer_seen=%0b",
        vif_fw.checks, vif_timer.irq_raw_seen, vif_timer.irq_timer_seen), UVM_LOW)
  endfunction
endclass

