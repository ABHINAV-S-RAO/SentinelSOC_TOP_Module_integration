set REPO    /home/ed25519/project/SentinelSOC_TOP_Module_integration
set PDK_DIR /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45
set TOP     final_soc_top
file mkdir rpt out

set_db max_cpus_per_server 8
set_db init_lib_search_path [list $PDK_DIR/lib $PDK_DIR/lef]
set_db library [list NangateOpenCellLibrary_typical.lib]
set_db lef_library [list $PDK_DIR/lef/NangateOpenCellLibrary.tech.lef $PDK_DIR/lef/NangateOpenCellLibrary.macro.lef]

set_db init_hdl_search_path [list \
  $REPO/rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl \
  $REPO/rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl \
  $REPO/rtl/core/ibex_core/vendor/lowrisc_ip/dv/sv/dv_utils \
  $REPO/rtl/vendor/common_cells/include \
  $REPO/rtl/vendor/apb/include \
  $REPO/rtl/vendor/obi/include \
  $REPO/rtl/obi_wrapper ]

set FILES {}
set fh [open $REPO/pd/syn/files_syn.f r]
foreach l [split [read $fh] "\n"] {
  set l [string trim $l]
  if {$l ne "" && ![string match "//*" $l]} { lappend FILES $REPO/$l }
}
close $fh

read_hdl -sv -define {SYNTHESIS DIFT DV_FCOV_DISABLE} $FILES
elaborate $TOP
check_design -unresolved > rpt/check_unresolved.rpt

read_sdc $REPO/pd/syn/sentinel.sdc
report_timing -lint > rpt/timing_lint_pre.rpt

set_db syn_generic_effort medium
set_db syn_map_effort     medium
set_db syn_opt_effort     medium

syn_generic
syn_map
syn_opt

report_timing -lint               > rpt/timing_lint.rpt
report_qor                        > rpt/qor.rpt
report_area                       > rpt/area.rpt
report_gates                      > rpt/gates.rpt
report_timing -max_paths 20       > rpt/timing.rpt
report_clock_gating               > rpt/clock_gating.rpt
report_power                      > rpt/power.rpt
check_design -all                 > rpt/check_design_final.rpt

write_hdl        > out/${TOP}_netlist.v
write_sdc        > out/${TOP}_mapped.sdc
exit