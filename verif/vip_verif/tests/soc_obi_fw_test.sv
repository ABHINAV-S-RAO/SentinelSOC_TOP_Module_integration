// =============================================================================
// soc_obi_fw_test -- Core-mode OBI interconnect test (Ibex as simultaneous
//                    Instruction Fetch + Data OBI driver across all slaves).
//
// Boots software/tests/g6/g6_obi_fw.S on real Ibex and verifies all OBI
// checks, post-boot security denials, fetch fault recovery, and completion.
// =============================================================================
class soc_obi_fw_test extends soc_fw_base_test;
  `uvm_component_utils(soc_obi_fw_test)

  function new(string name = "soc_obi_fw_test", uvm_component parent = null);
    super.new(name, parent);
    image       = "g6_obi_fw";
    run_timeout = 3_000_000;
  endfunction

  function void final_checks();
    if (!vif_fw.uart_has("[OBI_FW] ALL_OBI_CHECKS_OK"))
      `uvm_error("OBI_FW", "Expected UART completion banner '[OBI_FW] ALL_OBI_CHECKS_OK' not seen")
    if (vif_fw.trap_count < 25)
      `uvm_error("OBI_FW", $sformatf(
          "Expected >= 25 handled OBI fault traps, got %0d", vif_fw.trap_count))
    `uvm_info("OBI_FW", $sformatf(
        "PASS: %0d OBI firmware checks, %0d recovered bus/fetch fault traps",
        vif_fw.checks, vif_fw.trap_count), UVM_LOW)
  endfunction
endclass

