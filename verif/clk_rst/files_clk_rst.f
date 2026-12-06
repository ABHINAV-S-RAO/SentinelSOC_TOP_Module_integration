-64bit -sv -timescale 1ns/1ps -access +rwc -top tb_clk_rst_ctrl
-coverage all -covoverwrite -covtest clk_rst_unit
rtl/soc/soc_clk_gate.sv
rtl/soc/soc_clk_rst_ctrl.sv
verif/clk_rst/tb_clk_rst_ctrl.sv
