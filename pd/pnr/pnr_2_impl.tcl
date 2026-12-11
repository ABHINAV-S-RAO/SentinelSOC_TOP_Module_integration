set PDK_DIR /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45
set TOP final_soc_top

setMultiCpuUsage -localCpu 8
restoreDesign db/01_floorplan.enc.dat $TOP
setDesignMode -process 45

# ---------------- Placement (+ IO pin assignment, pre-CTS optimisation) ----------------
setPlaceMode -place_global_place_io_pins true
place_opt_design
saveDesign db/02_place.enc
timeDesign -preCTS -outDir rpt/02_preCTS -prefix preCTS

# ---------------- Clock tree synthesis ----------------
set_ccopt_property buffer_cells   {CLKBUF_X1 CLKBUF_X2 CLKBUF_X3}
set_ccopt_property inverter_cells {INV_X1 INV_X2 INV_X4 INV_X8}
create_ccopt_clock_tree_spec -file ccopt.spec
source ccopt.spec
ccopt_design
report_ccopt_clock_trees -file rpt/03_clock_trees.rpt
report_ccopt_skew_groups -file rpt/03_skew_groups.rpt
optDesign -postCTS -hold -outDir rpt/03_postCTS_hold -prefix postCTS_hold
saveDesign db/03_cts.enc
timeDesign -postCTS -outDir rpt/03_postCTS -prefix postCTS

# ---------------- Routing + post-route optimisation (OCV) ----------------
setNanoRouteMode -routeWithTimingDriven true -routeWithSiDriven true
routeDesign
saveDesign db/04_route.enc
setAnalysisMode -analysisType onChipVariation -cppr both
optDesign -postRoute -setup -hold -outDir rpt/05_postRoute -prefix postRoute
saveDesign db/05_postroute.enc

# ---------------- Filler + sign-off checks ----------------
addFiller -cell {FILLCELL_X32 FILLCELL_X16 FILLCELL_X8 FILLCELL_X4 FILLCELL_X2 FILLCELL_X1} -prefix FILL
verifyConnectivity -type all -noAntenna -report rpt/06_connectivity.rpt
verify_drc -limit 100000 -report rpt/06_drc.rpt
verifyProcessAntenna -report rpt/06_antenna.rpt
timeDesign -postRoute        -outDir rpt/06_signoff_setup -prefix signoff
timeDesign -postRoute -hold  -outDir rpt/06_signoff_hold  -prefix signoff
report_timing -max_paths 20 > rpt/06_timing_setup.rpt
report_area                 > rpt/06_area.rpt
report_power -outfile rpt/06_power.rpt
summaryReport -noHtml -outfile rpt/06_summary.rpt

# ---------------- Outputs ----------------
saveNetlist out/${TOP}_post_pnr.v
write_sdf   out/${TOP}.sdf
streamOut   out/${TOP}.gds -merge [list $PDK_DIR/gds/NangateOpenCellLibrary.gds] -units 2000 -mode ALL
saveDesign  db/06_final.enc
exit