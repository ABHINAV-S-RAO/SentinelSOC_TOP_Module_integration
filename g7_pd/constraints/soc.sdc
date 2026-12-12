# SentinelSoC final_soc_top functional constraints (7.1). Time unit: ns.
set CLK_PERIOD  20.0
set JTAG_PERIOD 50.0

# System clock: single external clock, 50 MHz target
create_clock -name clk_sys -period $CLK_PERIOD [get_ports clk_i]
# JTAG test clock from the debug probe (20 MHz)
create_clock -name clk_jtag -period $JTAG_PERIOD [get_ports jtag_tck_i]
# Crypto clock: soc_clk_rst_ctrl passes one clk_i pulse every 2 cycles (CRYPTO_CLK_DIV=2).
# Crypto-to-crypto paths get 2 cycles; paths to and from clk_sys stay 1 cycle.
# This replaces hand-written multicycle exceptions.
create_generated_clock -name clk_crypto -source [get_ports clk_i] -edges {1 2 5} [get_pins u_clk_rst_ctrl/u_icg_crypto/u_icg/$::ICG_OUT]

# JTAG is unrelated to clk_i; crossings go through the 2-phase CDC in dmi_cdc
set_clock_groups -asynchronous -group [get_clocks {clk_sys clk_crypto}] -group [get_clocks clk_jtag]

# Pre-CTS margins: setup covers jitter + expected skew, hold covers skew only
set_clock_uncertainty -setup 0.5 [all_clocks]
set_clock_uncertainty -hold  0.1 [all_clocks]
set_clock_transition 0.15 [all_clocks]

# Asynchronous resets: rst_ni is synchronised in soc_clk_rst_ctrl, TRST is async by JTAG definition
set_false_path -from [get_ports {rst_ni jtag_trst_ni}]
# Static strap, and a legacy pin unused when SECURE_BOOT=1
set_false_path -from [get_ports {boot_mode_i crypto_verified_i}]
# Asynchronous serial input, 3-flop synchroniser in uart_rx
set_false_path -from [get_ports uart_rx_i]

# JTAG pins: 30% of the TCK period outside the chip
set_input_delay  [expr {0.3*$JTAG_PERIOD}] -clock clk_jtag [get_ports {jtag_tms_i jtag_tdi_i}]
set_output_delay [expr {0.3*$JTAG_PERIOD}] -clock clk_jtag [get_ports jtag_tdo_o]

# Functional mode: DFT pins held inactive
set_case_analysis 0 [get_ports {test_mode_i scan_en_i}]

# All other pins are synchronous to clk_i: 30% of the period outside the chip
set NON_SYS_IN [get_ports {clk_i jtag_tck_i jtag_tms_i jtag_tdi_i jtag_trst_ni rst_ni boot_mode_i crypto_verified_i uart_rx_i}]
set SYS_IN  [remove_from_collection [all_inputs] $NON_SYS_IN]
set SYS_OUT [remove_from_collection [all_outputs] [get_ports jtag_tdo_o]]
set_input_delay  [expr {0.3*$CLK_PERIOD}] -clock clk_sys $SYS_IN
set_output_delay [expr {0.3*$CLK_PERIOD}] -clock clk_sys $SYS_OUT

# Board-level environment
set_driving_cell -lib_cell $::DRIVE_CELL -pin $::DRIVE_PIN [remove_from_collection [all_inputs] [get_ports {clk_i jtag_tck_i}]]
set_load $::OUT_LOAD [all_outputs]

# Memory macros decode only their own address bits (ISRAM 8 KB: [12:2],
# BootROM and DSRAM 4 KB: [11:2]). Upper bits are region select, not connected.
for {set i 13} {$i < 32} {incr i} {
  set_false_path -to [get_ports "isram_addr_o\[$i\]"]
}
for {set i 12} {$i < 32} {incr i} {
  set_false_path -to [get_ports "bootrom_addr_o\[$i\] data_addr_o\[$i\]"]
}