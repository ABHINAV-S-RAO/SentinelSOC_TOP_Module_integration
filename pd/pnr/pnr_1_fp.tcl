set PDK_DIR /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45
set SYN     /home/ed25519/project/SentinelSOC_TOP_Module_integration/pd/syn/out

set init_verilog   $SYN/final_soc_top_netlist_pnr.v
set init_top_cell  final_soc_top
set init_lef_file  [list $PDK_DIR/lef/NangateOpenCellLibrary.tech.lef $PDK_DIR/lef/NangateOpenCellLibrary.macro.lef]
set init_pwr_net   VDD
set init_gnd_net   VSS
set init_mmmc_file mmmc.view
setMultiCpuUsage -localCpu 8
setDesignMode -process 45
init_design

checkDesign -netlist -noHtml -outfile rpt/01_check_netlist.rpt

# Floorplan: square, 50% utilisation, 10um core margins (room for power rings)
floorPlan -site FreePDK45_38x28_10R_NP_162NW_34O -r 1.0 0.5 10 10 10 10

# Power: global connects, core ring, std-cell rails, vertical stripes on metal6
globalNetConnect VDD -type pgpin -pin VDD -inst * -override
globalNetConnect VSS -type pgpin -pin VSS -inst * -override
globalNetConnect VDD -type tiehi -inst *
globalNetConnect VSS -type tielo -inst *
addRing -nets {VDD VSS} -type core_rings -layer {top metal5 bottom metal5 left metal6 right metal6} -width 2.0 -spacing 1.5 -offset 1.0
sroute -connect {corePin} -nets {VDD VSS}
addStripe -nets {VDD VSS} -layer metal6 -direction vertical -width 1.0 -spacing 1.0 -set_to_set_distance 60 -start_from left -start_offset 20

checkFPlan -reportUtil > rpt/01_checkfplan.rpt
puts "CORE BOX: [dbGet top.fPlan.coreBox]"
saveDesign db/01_floorplan.enc
exit