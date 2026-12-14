#!/bin/csh -f
if ($#argv != 2) then
  echo 'usage: run_regression.csh <seed> <outdir>'
  exit 1
endif
set seed = $1
set out  = $2
rm -rf ${out}
nohup make IBEX_CONFIG=sentinel SIMULATOR=xlm ISS=spike COV=1 SEED=${seed} OUT=${out} >& run_${out}.log &
echo started ${out}, log run_${out}.log
