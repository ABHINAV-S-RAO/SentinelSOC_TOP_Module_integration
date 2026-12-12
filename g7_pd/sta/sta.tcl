set REPO /home/ed25519/project/SentinelSoC_va
set G7   $REPO/g7_pd
source $G7/tech/sky130.tcl
file mkdir rpt

read_lib $LIB_SS
read_verilog $G7/syn/out/final_soc_top_netlist.v
set_top_module final_soc_top
read_sdc $G7/constraints/soc.sdc
# pre-layout only: reset trees are buffered in place and route
set_ideal_network [get_pins -leaf -of_objects [get_nets u_clk_rst_ctrl/*rst_*no] -filter {direction == out}]

check_timing -verbose        > rpt/check_timing.rpt
report_analysis_coverage     > rpt/coverage.rpt
report_timing -max_paths 30  > rpt/setup.rpt
report_timing -check_type setup -max_slack 0 -max_paths 500 > rpt/setup_only.rpt
exit