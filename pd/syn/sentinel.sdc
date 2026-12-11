# SentinelSoC - final_soc_top functional constraints (Nangate45)
set CLK_PERIOD  10.0
set JTAG_PERIOD 50.0

# Clocks. clk_crypto / clk_qspi are ICG-gated clk_i: timing propagates through the ICGs.
create_clock -name clk_sys  -period $CLK_PERIOD  [get_ports clk_i]
create_clock -name clk_jtag -period $JTAG_PERIOD [get_ports jtag_tck_i]
set_clock_groups -asynchronous -group [get_clocks clk_sys] -group [get_clocks clk_jtag]
set_clock_uncertainty 0.2 [all_clocks]

# Async resets and static straps: no timing
set_false_path -from [get_ports {rst_ni jtag_trst_ni boot_mode_i crypto_verified_i}]

# JTAG pins (riscv-dbg TAP)
set_input_delay  [expr 0.3*$JTAG_PERIOD] -clock clk_jtag [get_ports {jtag_tms_i jtag_tdi_i}]
set_output_delay [expr 0.3*$JTAG_PERIOD] -clock clk_jtag [get_ports jtag_tdo_o]

# Everything else is synchronous to clk_i (30% of the period outside the chip)
set NON_SYS_IN [get_ports {clk_i jtag_tck_i jtag_tms_i jtag_tdi_i jtag_trst_ni rst_ni boot_mode_i crypto_verified_i}]
set SYS_IN  [remove_from_collection [all_inputs]  $NON_SYS_IN]
set SYS_OUT [remove_from_collection [all_outputs] [get_ports jtag_tdo_o]]
set_input_delay  [expr 0.3*$CLK_PERIOD] -clock clk_sys $SYS_IN
set_output_delay [expr 0.3*$CLK_PERIOD] -clock clk_sys $SYS_OUT

set_driving_cell -lib_cell BUF_X2 -pin Z [remove_from_collection [all_inputs] [get_ports {clk_i jtag_tck_i}]]
set_load 0.05 [all_outputs]