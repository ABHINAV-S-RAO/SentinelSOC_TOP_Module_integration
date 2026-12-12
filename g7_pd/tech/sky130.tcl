set PDK /home/ed25519/project/pdk/sky130_ciel/sky130A/libs.ref/sky130_fd_sc_hd
set LIB_SS   $PDK/lib/sky130_fd_sc_hd__ss_100C_1v60.lib
set LIB_TT   $PDK/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
set LIB_FF   $PDK/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib
set TECH_LEF $PDK/techlef/sky130_fd_sc_hd__nom.tlef
set CELL_LEF $PDK/lef/sky130_fd_sc_hd.lef

set ICG_OUT    GCLK
set TIE_CELL   sky130_fd_sc_hd__conb_1
set BUF_CELL   sky130_fd_sc_hd__buf_2
set DRIVE_CELL sky130_fd_sc_hd__buf_2
set DRIVE_PIN  X
# library capacitance unit is pF
set OUT_LOAD   0.03
# cells synthesis must not pick (probe, low-power, delay, set+reset flops)
set DONT_USE {*/sky130_fd_sc_hd__probe* */sky130_fd_sc_hd__lpflow* */sky130_fd_sc_hd__dly* */sky130_fd_sc_hd__clkdly* */sky130_fd_sc_hd__dfbb* */sky130_fd_sc_hd__sdfbb*}

set SIM_VLOG [list $PDK/verilog/primitives.v $PDK/verilog/sky130_fd_sc_hd.v]