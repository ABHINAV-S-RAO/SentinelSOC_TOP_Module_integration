set PDK_DIR /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45

set_db init_lib_search_path [list $PDK_DIR/lib $PDK_DIR/lef]
set_db library [list NangateOpenCellLibrary_typical.lib]
set_db lef_library [list $PDK_DIR/lef/NangateOpenCellLibrary.tech.lef $PDK_DIR/lef/NangateOpenCellLibrary.macro.lef]

read_netlist out/final_soc_top_netlist.v
read_sdc     out/final_soc_top_mapped.sdc

# Constants -> LOGIC0_X1 / LOGIC1_X1 tie cells, one per pin/port
set_db use_tiehilo_for_const unique
set_db [get_db lib_cells */LOGIC0_X1] .avoid false
set_db [get_db lib_cells */LOGIC1_X1] .avoid false
add_tieoffs -high LOGIC1_X1 -low LOGIC0_X1 -all -max_fanout 1 -verbose

# Show the assign-removal commands available in this Genus version (for the log)
catch {help *assign*}

# Remaining assigns (feedthroughs) -> buffers
set_remove_assign_options -buffer_or_inverter BUF_X1 -verbose
remove_assigns_without_optimization -verbose

check_design -all          > rpt/check_design_fixed.rpt
report_timing -max_paths 5 > rpt/timing_fixed.rpt
write_hdl > out/final_soc_top_netlist_pnr.v
write_sdc > out/final_soc_top_mapped_pnr.sdc
exit