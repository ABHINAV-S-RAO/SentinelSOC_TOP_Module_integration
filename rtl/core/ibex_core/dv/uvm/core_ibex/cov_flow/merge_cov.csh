#!/bin/csh -f
rm -rf cov_merge
mkdir cov_merge
foreach d ($argv)
  find `realpath $d` -name '*.ucd' >> cov_merge/runs.txt
end
wc -l cov_merge/runs.txt
cd cov_merge
imc -exec ../cov_flow/merge_cov.cmd >& merge.log
grep -i -E 'not merged|checksum|error' merge.log
echo 'merge finished; read merge.log fully the first time'
