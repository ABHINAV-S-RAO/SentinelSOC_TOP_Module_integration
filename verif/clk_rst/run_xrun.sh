#!/bin/bash
# Unit test for soc_clk_rst_ctrl. Run from the repo root:  verif/clk_rst/run_xrun.sh
set -e
cd -P "$(dirname "$0")/../.."
bash verif/sim_dir.sh && cd build/sim
xrun -f verif/clk_rst/files_clk_rst.f -xmlibdirname xcelium_clkrst.d "$@" 2>&1 | tee logs/clk_rst_unit.log
grep -q "TB_CLK_RST: PASS" logs/clk_rst_unit.log
