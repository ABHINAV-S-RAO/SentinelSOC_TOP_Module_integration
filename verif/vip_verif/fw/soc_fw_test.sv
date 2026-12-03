// =============================================================================
// soc_fw_test.sv -- core-mode tests: the real Ibex boots a signed firmware test
// (software/tests/g6/<name>.S) through secure boot, runs it, and reports the
// result in the DSRAM mailbox (fw_if).
//
// Build the images first:  bash software/tests/g6/build.sh
// Compile WITHOUT +define+NO_CORE (Makefile: make fw FW=<name>).
//
// soc_fw_base_test   boots `image`, waits for the mailbox result, reports.
//                    A test that needs pin stimulus (UART RX, GPIO, SPI...)
//                    extends it and overrides stimulus(); one that needs extra
//                    end checks overrides final_checks().
// soc_fw_test        runs any image chosen with +FW=<name> (no SV needed).
//
// PASS = image booted (boot_done), mailbox result == TEST_PASS, at least one
// check ran, no check failed, and no UVM errors from final_checks().
// =============================================================================

class soc_fw_base_test extends sentinel_soc_vip_base_test;
  `uvm_component_utils(soc_fw_base_test)

  virtual fw_if vif_fw;

  localparam logic [31:0] FW_PASS = 32'hB007_B007;   // g6_start.S TEST_PASS

  string           image          = "g6_smoke";  // default; +FW=<name> overrides
  longint unsigned boot_timeout   = 3_000_000;   // cycles to boot_done
  longint unsigned run_timeout    = 2_000_000;   // cycles from boot_done to a result

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    string fw;
    use_uart_env = 0;      // the firmware UART runs at the BootROM's sim-fast rate
    super.build_phase(phase);
    if (!uvm_config_db#(virtual fw_if)::get(this, "", "vif_fw", vif_fw))
      `uvm_fatal("FW_TEST", "no vif_fw: compile without +define+NO_CORE (make fw ...)")
    if ($value$plusargs("FW=%s", fw)) image = fw;
    vif_fw.image = image;  // the top loads it into the flash model at #1
  endfunction

  // Pin stimulus while the firmware runs (override in a derived test)
  virtual task stimulus();
  endtask

  // Extra end-of-test checks (override; raise `uvm_error on a failure)
  virtual function void final_checks();
  endfunction

  task run_phase(uvm_phase phase);
    longint unsigned n;
    phase.raise_objection(this);
    `uvm_info("FW_TEST", $sformatf("--- core mode: booting firmware '%s' ---", image), UVM_LOW)

    wait (vif_fw.rst_ni === 1'b1);

    // 1. Secure boot: the image must be verified and entered
    n = 0;
    while (vif_fw.boot_done !== 1'b1 && vif_fw.recovery !== 1'b1 && n < boot_timeout) begin
      @(posedge vif_fw.clk_i);
      n++;
    end
    if (vif_fw.boot_done !== 1'b1) begin
      `uvm_error("FW_TEST", $sformatf("image '%s' did not boot (%s after %0d cycles). Built and signed? bash software/tests/g6/build.sh",
                                      image, vif_fw.recovery === 1'b1 ? "chip went to RECOVERY" : "timeout", n))
      phase.drop_objection(this);
      return;
    end
    `uvm_info("FW_TEST", $sformatf("image verified and entered after %0d cycles", n), UVM_LOW)

    // 2. Run until the firmware writes a result
    fork
      stimulus();
    join_none
    n = 0;
    while (vif_fw.result === 32'h0 && n < run_timeout) begin
      @(posedge vif_fw.clk_i);
      n++;
    end
    disable fork;
    repeat (10) @(posedge vif_fw.clk_i);

    // 3. Report
    if (vif_fw.result === 32'h0)
      `uvm_error("FW_TEST", $sformatf("TIMEOUT: no result after %0d cycles (progress=%0d, checks=%0d, traps=%0d, last mcause=%08h mepc=%08h)",
                                      n, vif_fw.progress, vif_fw.checks, vif_fw.trap_count,
                                      vif_fw.last_mcause, vif_fw.last_mepc))
    else if (vif_fw.result[31:12] == 20'hDEADE)
      `uvm_error("FW_TEST", $sformatf("UNEXPECTED TRAP: mcause=%08h mepc=%08h (result=%08h)",
                                      vif_fw.last_mcause, vif_fw.last_mepc, vif_fw.result))
    else if (vif_fw.result !== FW_PASS || vif_fw.fails != 0 || vif_fw.checks == 0)
      `uvm_error("FW_TEST", $sformatf("FAILED: %0d of %0d checks failed; first: id %0d got %08h expected %08h (result=%08h)",
                                      vif_fw.fails, vif_fw.checks, vif_fw.fail_id, vif_fw.fail_got,
                                      vif_fw.fail_exp, vif_fw.result))
    final_checks();

    if (vif_fw.result === FW_PASS && vif_fw.fails == 0 && vif_fw.checks != 0)
      `uvm_info("FW_TEST", $sformatf(">>> FIRMWARE '%s' PASSED: %0d checks, %0d traps <<<",
                                     image, vif_fw.checks, vif_fw.trap_count), UVM_LOW)
    phase.drop_objection(this);
  endtask
endclass

// Generic: any firmware test, chosen with +FW=<name>
class soc_fw_test extends soc_fw_base_test;
  `uvm_component_utils(soc_fw_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
