#!/bin/bash
# =============================================================================
# regress.sh -- run every test in verif/vip_verif/tests.list, print a table.
#
#   bash verif/vip_verif/regress.sh                 all tests
#   bash verif/vip_verif/regress.sh memmap fw_smoke only these ids
#   SEED=random bash verif/vip_verif/regress.sh     seed for every UVM test
#   COV=1 bash verif/vip_verif/regress.sh           + code coverage (6.16)
#   MERGE_ONLY=1 bash verif/vip_verif/regress.sh    no tests, only redo the
#                                                   coverage merge + reports
#
# Run from the repo root. Logs: regress_logs/<id>.log, table:
# regress_logs/summary.txt. Exit code 1 if anything failed.
#
# COV=1: every test that contains final_soc_top also collects code coverage
# (block/expression/toggle/fsm) into cov_work/g6/<id>. At the end IMC merges
# them into cov_work/g6_merged and writes regress_logs/coverage.txt.
# Needs IMC 22.09 (source /home/install/imc_cshrc), or IMC=<path to imc>.
# Coverage builds use their own libraries (xcelium_*_cov.d).
#
# PASS rules
#   nocore / core / fw : xrun exit code 0, "UVM_ERROR :    0" and
#                        "UVM_FATAL :    0" in the UVM report, no *E/*F
#                        (incl. xmsim assertion errors)
#   tb                 : "TEST PASSED" or "ALL TESTS PASSED", no "FAILED" line
# =============================================================================
LIST=verif/vip_verif/tests.list
FLIST=verif/vip_verif/sentinel_soc_vip_files.f
LOGS=regress_logs
SEED=${SEED:-1}
UVM="-uvm -access +rw -top sentinel_soc_vip_uvm_top -timescale 1ns/1ps -svseed $SEED -coverage functional -covoverwrite"
COV=${COV:-0}
MERGE_ONLY=${MERGE_ONLY:-0}
[ "$MERGE_ONLY" = "1" ] && COV=1
IMC=${IMC:-imc}
CS=""
[ "$COV" = "1" ] && CS="_cov"

if [ ! -f "$LIST" ]; then
  echo "run from the repo root" >&2
  exit 2
fi
bash verif/sim_dir.sh && cd build/sim || exit 2
mkdir -p "$LOGS"
want=" $* "
summary="$LOGS/summary.txt"
printf "%-18s %-7s %-6s %-12s %s\n" "id" "mode" "result" "g6" "owner" > "$summary"
nfail=0
npass=0

uvm_ok() {
  [ "$2" -eq 0 ] &&
  grep -Eq "UVM_ERROR *: *0\b" "$1" && grep -Eq "UVM_FATAL *: *0\b" "$1" &&
    ! grep -Eq "^xmelab: \*E|^xmvlog: \*E|^xrun: \*E|^xmsim: \*E|\*F," "$1"
}
tb_ok() {
  grep -Eq "TEST PASSED|ALL TESTS PASSED" "$1" && ! grep -Eq "TEST FAILED|TESTS FAILED" "$1"
}

while read -r id mode target args g6 owner; do
  [ "$MERGE_ONLY" = "1" ] && break
  case "$id" in ''|\#*) continue ;; esac
  if [ "$want" != "  " ] && [[ "$want" != *" $id "* ]]; then continue; fi
  [ "$args" = "-" ] && args="" || args=${args//,/ }
  log="$LOGS/$id.log"
  cov=""
  if [ "$COV" = "1" ]; then
    if [ "$mode" != "tb" ] || grep -q "final_soc_top.sv" "$target"; then
      cov="-coverage all -covdut final_soc_top -covworkdir cov_work -covscope g6 -covtest $id -covoverwrite"
    fi
  fi
  echo ">>> $id ($mode $target $args)${cov:+ [cov]}"
  case "$mode" in
    nocore) xrun -f $FLIST $UVM +define+NO_CORE -xmlibdirname xcelium_nocore$CS.d +UVM_TESTNAME=$target $args $cov -l "$log" < /dev/null > /dev/null 2>&1
            uvm_ok "$log" $? ;;
    core)   xrun -f $FLIST $UVM -xmlibdirname xcelium_core$CS.d +UVM_TESTNAME=$target $args $cov -l "$log" < /dev/null > /dev/null 2>&1
            uvm_ok "$log" $? ;;
    fw)     xrun -f $FLIST $UVM -xmlibdirname xcelium_core$CS.d +UVM_TESTNAME=soc_fw_test +FW=$target $args $cov -l "$log" < /dev/null > /dev/null 2>&1
            uvm_ok "$log" $? ;;
    tb)     xrun -f $target $args $cov -xmlibdirname "xcelium_tb_$(basename "$target" .f)$CS.d" -l "$log" < /dev/null > /dev/null 2>&1
            tb_ok "$log" ;;
    *)      echo "    unknown mode '$mode'"; false ;;
  esac
  if [ $? -eq 0 ]; then res=PASS; npass=$((npass+1)); else res=FAIL; nfail=$((nfail+1)); fi
  echo "    $res   ($log)"
  printf "%-18s %-7s %-6s %-12s %s\n" "$id" "$mode" "$res" "$g6" "$owner" >> "$summary"
done < "$LIST"

if [ "$MERGE_ONLY" != "1" ]; then
  echo
  cat "$summary"
  echo "--- $npass passed, $nfail failed (seed $SEED) ---"
fi

if [ "$COV" = "1" ] && $IMC -version 2>&1 | grep -q "15\.20"; then
  echo "IMC on PATH is the old 15.20 (cannot read these databases)." >&2
  echo "Run: source /home/install/imc_cshrc   then: MERGE_ONLY=1 bash verif/vip_verif/regress.sh" >&2
  COV=0
  nfail=$((nfail+1))
fi

if [ "$COV" = "1" ]; then
  # absolute paths: IMC prefixes relative merge paths with cov_work/
  runs=$(ls -d "$PWD"/cov_work/g6/*/ 2>/dev/null | tr '\n' ' ')
  merged="$PWD/cov_work/g6_merged"
  if [ -z "$runs" ]; then
    echo "COV=1 but no coverage runs in cov_work/g6" >&2
  else
    echo ">>> merging coverage: $runs"
    rm -f "$LOGS/coverage.txt" "$LOGS/coverage_overall.txt"
    rep="final_soc_top final_soc_top.* final_soc_top.*.*"
    $IMC -execcmd "merge $runs -out $merged -overwrite -initial_model union_all; \
load -run $merged; \
report -summary -inst -cumulative on -metrics block:expression:toggle:fsm -out $LOGS/coverage.txt $rep; \
report -summary -inst -cumulative on -out $LOGS/coverage_overall.txt $rep; \
exit" > "$LOGS/imc.log" 2>&1
    if [ -f "$LOGS/coverage.txt" ]; then
      echo "code coverage: $LOGS/coverage.txt ($LOGS/coverage_overall.txt), IMC log $LOGS/imc.log"
      head -3 "$LOGS/coverage.txt"
    else
      echo "IMC report failed, see $LOGS/imc.log" >&2
    fi
    # 6.15 SoC functional coverage (verif/cov/soc_func_cov.sv, bound in the
    # chip): every bin, covered or not. Separate call so a problem here never
    # loses the code-coverage report above.
    rm -f "$LOGS/func_coverage.txt"
    $IMC -execcmd "load -run $merged; \
report -detail -metrics covergroup -all -out $LOGS/func_coverage.txt final_soc_top.u_func_cov; \
exit" > "$LOGS/imc_func.log" 2>&1
    if [ -f "$LOGS/func_coverage.txt" ]; then
      echo "functional coverage (6.15): $LOGS/func_coverage.txt"
    else
      echo "IMC functional report failed, see $LOGS/imc_func.log" >&2
    fi
  fi
fi
[ $nfail -eq 0 ]
