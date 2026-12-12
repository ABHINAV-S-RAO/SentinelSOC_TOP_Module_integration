#!/bin/bash
# Coverage report for soc_clk_rst_ctrl (run after run_xrun.sh). Repo root.
#   verif/clk_rst/cov_report.sh            text summary + detail
#   verif/clk_rst/cov_report.sh gui        open IMC
cd -P "$(dirname "$0")/../.." && cd build/sim
if [ "$1" = "gui" ]; then imc -load cov_work/scope/clk_rst_unit & exit; fi
cat > /tmp/clk_rst_imc.tcl <<'TCL'
load cov_work/scope/clk_rst_unit
puts "=============== code coverage: all configurations, DUT only ==============="
report -summary -metrics all -inst tb_clk_rst_ctrl.u0.dut tb_clk_rst_ctrl.u1.dut tb_clk_rst_ctrl.u2.dut tb_clk_rst_ctrl.u3.dut tb_clk_rst_ctrl.u4.dut tb_clk_rst_ctrl.s0.dut tb_clk_rst_ctrl.s1.dut tb_clk_rst_ctrl.s2.dut
puts "=============== uncovered items ==============="
report -detail -uncovered -metrics block:expression:fsm -inst tb_clk_rst_ctrl.u1.dut tb_clk_rst_ctrl.s0.dut
puts "=============== functional coverage ==============="
report -summary -metrics covergroup -inst tb_clk_rst_ctrl.u1 tb_clk_rst_ctrl.u4
report -detail -metrics covergroup -inst tb_clk_rst_ctrl.u1
exit
TCL
imc -exec /tmp/clk_rst_imc.tcl 2>&1 | tee logs/clk_rst_cov.log
