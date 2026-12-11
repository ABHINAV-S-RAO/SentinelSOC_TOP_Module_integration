RTL-to-GDSII Replication Guide (Nangate 45nm / Cadence Toolchain)
A reusable, step-by-step reference manual for bringing any cloned digital hardware project inside /home/ed25519/project/pdtest through functional simulation (Xcelium), logic synthesis (Genus), and Place & Route (Innovus) on the Nangate 45nm Open Cell Library in a Linux csh environment.

Quick Reference: Environment & Placeholders
Base Workspace: /home/ed25519/project/pdtest
PDK Root: /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45
Shell: csh (all commands below are single-line csh-compatible)
Substitute these placeholders for each new project:

Placeholder	Meaning	Example (riscv5stage)
<PROJ>	Project directory and file prefix	riscv5stage
<TOP_MODULE>	Top-level synthesizable Verilog module	FullyPipelinedCore
<CLK_PORT>	Top-level clock port name	clk
<RST_PORT>	Top-level reset/start port name	start
<PERIOD_NS>	Target clock period in nanoseconds	20.0 (50 MHz)
<MEM_FILE>	Binary/hex instruction or data test vector	TEST_INSTRUCTIONS.dat
Step 1: Clone & Normalize an Unconventional Repository
Cloned repositories often contain nested directories, documentation, C/Python software scripts, or non-synthesizable files. Isolate only the active HDL sources and test vectors into a clean, predictable directory layout.

1.1 Clone and Create Standard Subdirectories
csh cd /home/ed25519/project/pdtest && git clone <REPO_URL> <PROJ> && cd /home/ed25519/project/pdtest/<PROJ> && mkdir -p rtl tb pd sim Creates <PROJ> inside pdtest and initializes clean rtl/, tb/, pd/, and sim/ directories.

1.2 Discover All HDL Files
csh find . -maxdepth 4 \( -name "*.v" -o -name "*.sv" -o -name "*.vh" -o -name "*.svh" \) | sort Lists all Verilog/SystemVerilog headers and source files up to 4 levels deep so you can separate synthesizable RTL from testbenches.

1.3 Copy Active RTL, Testbench, and Memory Vectors
csh cp <FOUND_RTL_FILES> rtl/ && cp <FOUND_TB_FILE> tb/tb_<PROJ>.v && cp <FOUND_MEM_FILE> tb/ Populates rtl/ with synthesizable modules and tb/ with the testbench and memory initialization files.

Step 2: RTL & Testbench Readiness Check
Before running synthesis or physical design, audit three common pitfalls that cause silent simulation passes or empty synthesized netlists:

Top-Level Observability: If the top module only exposes a 1-bit tap or unused outputs, Genus will propagate constants and prune away active datapath logic (Cell Count = 0). Ensure real status, Program Counter, bus, or writeback outputs are exposed at the top level.
Synthesis-Safe Memory Initialization: Wrap $readmemb, $readmemh, or initial memory blocks inside `ifndef SYNTHESIS guards so synthesis does not treat uninitialized arrays as tied-off constants or fail on file I/O.
Reset Polarity: Verify whether reset is active-low (0 = reset, 1 = run) or active-high (1 = reset, 0 = run) across the top module, registers, and testbench.
2.1 Synthesis Guard Template for Memory Modules
verilog `ifndef SYNTHESIS initial begin $readmemb("<MEM_FILE>", mem_array); end `endif

2.2 Self-Checking Testbench Template (tb/tb_<PROJ>.v)
``verilogtimescale 1ns/1ps

module tb_; reg clk; reg rst_n; wire [31:0] pc_obs; wire [31:0] data_obs;

<TOP_MODULE> dut (
    .<CLK_PORT>(clk),
    .<RST_PORT>(rst_n),
    .pc_out(pc_obs),
    .wb_data_out(data_obs)
);

initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
end

initial begin
    rst_n = 1'b0;
    #12;
    rst_n = 1'b1;
    #400;
    $display("t=%0t | pc=0x%08h | data=0x%08h", $time, pc_obs, data_obs);
    if (pc_obs === 32'd0)
        $display("WARNING: pc_obs stayed 0 after reset release.");
    else
        $display("PASS: pc_obs advanced to 0x%08h.", pc_obs);
    $finish;
end
endmodule ```

2.3 Run Xcelium Simulation & Inspect Logs
csh cd /home/ed25519/project/pdtest/<PROJ>/tb && xrun ../rtl/*.v tb_<PROJ>.v -access +rwc -timescale 1ns/1ps -l ../sim/xrun_sim.log Compiles and simulates the design in Cadence Xcelium and writes output to sim/xrun_sim.log.

csh grep -E "PASS|WARNING|ERROR|pc=" /home/ed25519/project/pdtest/<PROJ>/sim/xrun_sim.log | tail -n 25 Verifies that state/PC progressed after reset release and flags any compiler or runtime warnings.

Step 3: Logic Synthesis (Cadence Genus)
3.1 Timing Constraints Template (pd/<PROJ>.sdc)
tcl create_clock -name clk -period <PERIOD_NS> [get_ports <CLK_PORT>] set_input_delay 2.0 -clock clk [all_inputs] set_output_delay 2.0 -clock clk [all_outputs] set_load 0.05 [all_outputs]

3.2 Multi-Mode Multi-Corner View (pd/mmmc.view)
```tcl set PDK_DIR /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45

create_library_set -name lib_typ -timing [list $PDK_DIR/lib/NangateOpenCellLibrary_typical.lib] create_rc_corner -name rc_typ -T 25 create_delay_corner -name delay_typ -library_set lib_typ -rc_corner rc_typ create_constraint_mode -name mode_func -sdc_files [list .sdc] create_analysis_view -name view_typ -constraint_mode mode_func -delay_corner delay_typ set_analysis_view -setup [list view_typ] -hold [list view_typ] ```

3.3 Genus Synthesis Script (pd/synth_<PROJ>.tcl)
```tcl set PDK_DIR /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45

set_db init_lib_search_path [list $PDK_DIR/lib $PDK_DIR/lef] set_db library [list NangateOpenCellLibrary_typical.lib] set_db lef_library [list $PDK_DIR/lef/NangateOpenCellLibrary.tech.lef $PDK_DIR/lef/NangateOpenCellLibrary.macro.lef] set_db hdl_verilog_defines SYNTHESIS

read_hdl [glob ../rtl/*.v] elaborate init_design read_sdc .sdc

set_db syn_generic_effort medium set_db syn_map_effort medium set_db syn_opt_effort medium

syn_generic syn_map syn_opt

report_area > report_area.txt report_timing > report_timing.txt report_power > report_power.txt write_hdl > _netlist.v write_sdc > _mapped.sdc

exit ```

3.4 Run Genus & Verify Synthesis Quality
csh cd /home/ed25519/project/pdtest/<PROJ>/pd && genus -no_gui -f synth_<PROJ>.tcl Runs generic, mapped, and incremental synthesis and exports the gate-level netlist, mapped SDC, and PPA reports.

csh cat /home/ed25519/project/pdtest/<PROJ>/pd/report_area.txt && echo "---" && grep -E "Path 1|Slack:|data path|Arrival" /home/ed25519/project/pdtest/<PROJ>/pd/report_timing.txt | head -n 20 Confirms non-zero mapped cell count (proving no constant-propagation pruning) and positive setup slack (MET).

Step 4: Place & Route and Signoff (Cadence Innovus)
4.1 Innovus P&R Script (pd/pnr_<PROJ>.tcl)
Critical Tool Safeguards Included: * create_ccopt_clock_tree_spec + source ccopt.spec before ccopt_design prevents incomplete clock traversal graphs (IMPCCOPT-2215). * setAnalysisMode -analysisType onChipVariation -cppr both before optDesign -postRoute satisfies AAE-SI optimization requirements (IMPOPT-6080).

```tcl set PDK_DIR /home/ed25519/project/pdk/nangate45/OpenROAD-flow-scripts/flow/platforms/nangate45

set init_verilog _netlist.v set init_top_cell set init_lef_file [list $PDK_DIR/lef/NangateOpenCellLibrary.tech.lef $PDK_DIR/lef/NangateOpenCellLibrary.macro.lef] set init_pwr_net VDD set init_gnd_net VSS set init_mmmc_file mmmc.view

init_design

1. Floorplan (1.0 aspect ratio, 50% core density, 6um core margins)
floorPlan -site FreePDK45_38x28_10R_NP_162NW_34O -r 1.0 0.5 6.0 6.0 6.0 6.0

2. Power Planning (VDD/VSS global nets, core rings, and standard-cell rails)
globalNetConnect VDD -type pgpin -pin VDD -inst * globalNetConnect VSS -type pgpin -pin VSS -inst * addRing -nets {VDD VSS} -type core_rings -layer {top metal5 bottom metal5 left metal6 right metal6} -width 0.8 -spacing 0.5 -offset 1.0 sroute -connect {corePin} -nets {VDD VSS}

3. Standard Cell Placement
place_opt_design

4. Clock Tree Synthesis (CTS)
create_ccopt_clock_tree_spec -file ccopt.spec source ccopt.spec ccopt_design

5. Signal Routing & Post-Route OCV Optimization
routeDesign setAnalysisMode -analysisType onChipVariation -cppr both optDesign -postRoute

6. Filler Insertion & Physical/Connectivity Signoff
addFiller -cell {FILLCELL_X1 FILLCELL_X2 FILLCELL_X4 FILLCELL_X8} -prefix FILL verifyConnectivity -type all -noAntenna verify_drc

7. Reports & GDSII Export
report_timing > pnr_timing.txt report_area > pnr_area.txt saveNetlist _post_pnr.v streamOut .gds -merge [list $PDK_DIR/gds/NangateOpenCellLibrary.gds] -units 1000 -mode ALL

exit ```

4.2 Run Innovus & Verify Post-P&R Signoff
csh cd /home/ed25519/project/pdtest/<PROJ>/pd && innovus -no_gui -files pnr_<PROJ>.tcl Executes full physical implementation and outputs <PROJ>_post_pnr.v, <PROJ>.gds, pnr_area.txt, and pnr_timing.txt.

csh cat /home/ed25519/project/pdtest/<PROJ>/pd/pnr_area.txt && echo "---" && grep -E "Path 1|Slack:|Arrival Time|Required Time" /home/ed25519/project/pdtest/<PROJ>/pd/pnr_timing.txt | head -n 15 && echo "---" && grep -iE "violation|drc|connectivity" /home/ed25519/project/pdtest/<PROJ>/pd/innovus.log | tail -n 15 && ls -lh /home/ed25519/project/pdtest/<PROJ>/pd/<PROJ>_post_pnr.v /home/ed25519/project/pdtest/<PROJ>/pd/<PROJ>.gds Displays post-P&R instance count/area, worst setup slack, DRC/connectivity violation summary (0 expected), and generated GDS/netlist sizes.

Step 5: Repository Hygiene & Version Control
Cadence tools generate incremented log and command files (.log1, .log2, .cmd1, .cmd2) on repeated runs. These are benign to tool execution, but should be excluded from Git alongside bulky netlists, waveforms, and GDSII files.

5.1 Standard .gitignore Template
gitignore *.log *.log[0-9]* *.cmd *.cmd[0-9]* sim/ *.vcd *.fsdb *.gds *.map *_netlist.v *_post_pnr.v *_mapped.sdc ccopt.spec report_*.txt pnr_*.txt

5.2 Commit Clean Sources & Scripts
csh cd /home/ed25519/project/pdtest/<PROJ> && git status && git add .gitignore rtl/ tb/ pd/ && git commit -m "Add RTL simulation, Genus synthesis, and Innovus P&R flow for <PROJ>" Commits only reproducible source RTL, testbench, SDC constraints, and EDA scripts.

Troubleshooting Cheat Sheet
Symptom / Error Code	Root Cause	Resolution
Genus Cell Count = 0 or 1	Top-level outputs are missing, constant-driven, or pruned due to uninitialized memory.	Expose active status/data outputs on <TOP_MODULE> and guard $readmemb/initial blocks with `ifndef SYNTHESIS.
PC or state frozen at 0 in Xcelium	Reset polarity mismatch (active-low vs. active-high) between testbench and RTL.	Check if (!rst) vs. if (rst) in sequential blocks and invert reset stimulus in tb_<PROJ>.v.
IMPCCOPT-2215 (Clock traversal graph incomplete)	ccopt_design ran without an explicit clock tree spec.	Add create_ccopt_clock_tree_spec -file ccopt.spec and source ccopt.spec right before ccopt_design.
IMPOPT-6080 (AAE-SI requires OCV mode)	optDesign -postRoute ran with default single-mode analysis instead of On-Chip Variation.	Run setAnalysisMode -analysisType onChipVariation -cppr both before optDesign -postRoute.
Routing congestion or DRC shorts	Core utilization too dense for datapath routing.	Lower floorPlan density from 0.5 to 0.4 or 0.45 and increase core margins from 6.0 to 8.0.