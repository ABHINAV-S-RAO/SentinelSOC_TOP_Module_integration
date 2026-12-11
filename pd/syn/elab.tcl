set REPO    /home/ed25519/project/SentinelSOC_TOP_Module_integration
set PDK_DIR /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45

set_db init_lib_search_path [list $PDK_DIR/lib $PDK_DIR/lef]
set_db library [list NangateOpenCellLibrary_typical.lib]

set_db init_hdl_search_path [list \
  $REPO/rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl \
  $REPO/rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl \
  $REPO/rtl/core/ibex_core/vendor/lowrisc_ip/dv/sv/dv_utils \
  $REPO/rtl/vendor/common_cells/include \
  $REPO/rtl/vendor/apb/include \
  $REPO/rtl/vendor/obi/include \
  $REPO/rtl/obi_wrapper ]

# Read the ordered file list (paths relative to the repo root)
set FILES {}
set fh [open $REPO/pd/syn/files_syn.f r]
foreach l [split [read $fh] "\n"] {
  set l [string trim $l]
  if {$l ne "" && ![string match "//*" $l]} { lappend FILES $REPO/$l }
}
close $fh
puts "INFO: [llength $FILES] RTL files"

read_hdl -sv -define {SYNTHESIS DIFT DV_FCOV_DISABLE} $FILES
elaborate final_soc_top

check_design -unresolved > elab_unresolved.rpt
check_design -all        > elab_check_all.rpt
exit