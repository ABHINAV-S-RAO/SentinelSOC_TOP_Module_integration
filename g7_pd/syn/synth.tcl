set REPO /home/ed25519/project/SentinelSoC_va
set G7   $REPO/g7_pd
set TOP  final_soc_top
source $G7/tech/sky130.tcl
file mkdir rpt out

set_db max_cpus_per_server 8
set_db library     [list $LIB_SS]
set_db lef_library [list $TECH_LEF $CELL_LEF]
set_db hdl_error_on_latch true
set_db dft_scan_style muxed_scan

set IBEX $REPO/rtl/core/ibex_core/vendor/lowrisc_ip
set_db init_hdl_search_path [list $IBEX/ip/prim/rtl $IBEX/ip/prim_generic/rtl $IBEX/dv/sv/dv_utils $REPO/rtl/vendor/common_cells/include $REPO/rtl/vendor/apb/include $REPO/rtl/vendor/obi/include $REPO/rtl/obi_wrapper]

set FILES {}
set fh [open $G7/syn/files_syn.f r]
foreach l [split [read $fh] "\n"] {
  set l [string trim $l]
  if {$l ne "" && ![string match "//*" $l]} { lappend FILES $REPO/$l }
}
close $fh

read_hdl -sv -define {SYNTHESIS DIFT DV_FCOV_DISABLE} $FILES
elaborate $TOP
check_design -unresolved > rpt/check_unresolved.rpt

foreach p $DONT_USE { set c [get_db lib_cells $p]; if {[llength $c]} { set_db $c .avoid true } }
set_db [get_db hinsts *u_clk_rst_ctrl] .ungroup_ok false
set_db [get_db hinsts *u_icg*] .ungroup_ok false

read_sdc $G7/constraints/soc.sdc
report_clocks            > rpt/clocks.rpt
report_clocks -generated >> rpt/clocks.rpt
report_timing -lint -verbose > rpt/timing_lint_pre.rpt

# ---- DFT setup (7.5) ----
define_dft shift_enable -name scan_en   -active high scan_en_i
define_dft test_mode    -name test_mode -active high test_mode_i
define_dft test_mode    -name rst_off   -active high rst_ni
define_dft test_mode    -name trst_off  -active high jtag_trst_ni
define_dft test_clock   -name test_clk  -period 100000 clk_i
define_dft test_clock   -name test_tck  -period 100000 jtag_tck_i
set_db design:$TOP .dft_min_number_of_scan_chains 16
set_db design:$TOP .dft_mix_clock_edges_in_scan_chains true
check_dft_rules > rpt/dft_rules_pre.rpt

set_db syn_generic_effort medium
set_db syn_map_effort     medium
set_db syn_opt_effort     high

syn_generic
syn_map
syn_opt
write_db -to_file out/${TOP}_noscan.db

check_dft_rules > rpt/dft_rules.rpt
if {[catch {connect_scan_chains -auto_create_chains} m]} { puts "G7_SCAN_ERROR: $m" }
syn_opt -incremental
write_db -to_file out/${TOP}_syn.db

set_db use_tiehilo_for_const unique
set_db [get_db lib_cells */$TIE_CELL] .avoid false
if {[catch {add_tieoffs -high $TIE_CELL -low $TIE_CELL -all -max_fanout 1 -verbose} m]} { puts "G7_TIEOFF_ERROR: $m" }
if {[catch {set_remove_assign_options -buffer_or_inverter $BUF_CELL -verbose; remove_assigns_without_optimization -verbose} m]} { puts "G7_ASSIGN_ERROR: $m" }

report_qor                     > rpt/qor.rpt
report_area                    > rpt/area.rpt
report_gates                   > rpt/gates.rpt
report_timing -max_paths 30    > rpt/timing.rpt
report_timing -lint -verbose   > rpt/timing_lint.rpt
report_clock_gating            > rpt/clock_gating.rpt
report_power                   > rpt/power.rpt
check_design -all              > rpt/check_design.rpt
if {[catch {report_scan_setup > rpt/scan_setup.rpt} m]} { puts "G7_SCANRPT_ERROR: $m" }
if {[catch {report_scan_chains > rpt/scan_chains.rpt} m]} { puts "G7_SCANRPT_ERROR: $m" }
if {[catch {report_scan_registers > rpt/scan_registers.rpt} m]} { puts "G7_SCANRPT_ERROR: $m" }

write_hdl > out/${TOP}_netlist.v
write_sdc > out/${TOP}_mapped.sdc
write_sdf -timescale ns > out/${TOP}_syn.sdf
write_do_lec -revised_design out/${TOP}_netlist.v -logfile lec.log > out/rtl_to_netlist.lec.do
if {[catch {write_scandef > out/${TOP}.scandef} m]} { puts "G7_SCANDEF_ERROR: $m" }
if {[catch {write_dft_atpg -library $SIM_VLOG -directory out/atpg} m]} { puts "G7_ATPG_ERROR: $m" }
puts "G7_SYNTH_DONE"
exit