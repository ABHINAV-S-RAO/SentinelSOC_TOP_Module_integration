#!/bin/csh -f
# usage (from dv/uvm/core_ibex): cov_flow/merge_cov.csh out_s1 cov_flow/dift_cov
rm -rf cov_dut cov_fcov
mkdir cov_dut cov_fcov
foreach d ($argv)
  set r = `realpath $d`
  find $r -name '*.ucd' | grep -v '/merged/' | grep -v '/fcov/' | xargs -r -n1 dirname >> cov_dut/runs.txt
  find $r -name '*.ucd' | grep -v '/merged/' | grep '/fcov/' | xargs -r -n1 dirname >> cov_fcov/runs.txt
end
if (-e cov_flow/exclude.txt) then
  grep -v -F -f cov_flow/exclude.txt cov_dut/runs.txt > cov_dut/runs.tmp
  mv cov_dut/runs.tmp cov_dut/runs.txt
endif
foreach m (cov_dut cov_fcov)
  if (-z $m/runs.txt) continue
  wc -l $m/runs.txt
  cd $m
  imc -exec ../cov_flow/merge_cov.cmd >& merge.log
  cd ..
  grep -n -E '^\*E|MERGL1: No Sim|WEMBL|WEMIN|WEMAS|PROGWARN|SMER' $m/merge.log
end
echo 'done: check the grep output above; empty means clean'