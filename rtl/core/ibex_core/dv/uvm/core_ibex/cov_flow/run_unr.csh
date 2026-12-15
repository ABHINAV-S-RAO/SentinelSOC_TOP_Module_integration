#!/bin/csh -f
# Run from dv/uvm/core_ibex: cov_flow/run_unr.csh
setenv REPO_ROOT `realpath $cwd/../../../../../..`
setenv COV_MODEL_DIR $cwd/cov_dut/merged
setenv CCF_FILE $cwd/cov_flow/sentinel_cover.ccf

if (! -d $COV_MODEL_DIR) then
  echo "ERROR: $COV_MODEL_DIR does not exist. Run cov_flow/merge_cov.csh first."
  exit 1
endif

rm -rf jgproject unr_report.txt unr_unreachable.txt cov_unr
jg -batch -tcl cov_flow/unr_sentinel.tcl -proj jgproject |& tee unr_jg.log
echo "Done. Check unr_jg.log, unr_unreachable.txt, and cov_unr/"
