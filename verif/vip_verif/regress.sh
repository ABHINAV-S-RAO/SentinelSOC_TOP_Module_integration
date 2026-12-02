#!/bin/bash
# =============================================================================
# regress.sh -- run every test in verif/vip_verif/tests.list, print a table.
#
#   bash verif/vip_verif/regress.sh                 all tests
#   bash verif/vip_verif/regress.sh memmap fw_smoke only these ids
#   SEED=random bash verif/vip_verif/regress.sh     seed for every UVM test
#
# Run from the repo root. Logs: regress_logs/<id>.log, table:
# regress_logs/summary.txt. Exit code 1 if anything failed.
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

if [ ! -f "$LIST" ]; then
  echo "run from the repo root" >&2
  exit 2
fi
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
  case "$id" in ''|\#*) continue ;; esac
  if [ "$want" != "  " ] && [[ "$want" != *" $id "* ]]; then continue; fi
  [ "$args" = "-" ] && args="" || args=${args//,/ }
  log="$LOGS/$id.log"
  echo ">>> $id ($mode $target $args)"
  case "$mode" in
    nocore) xrun -f $FLIST $UVM +define+NO_CORE -xmlibdirname xcelium_nocore.d +UVM_TESTNAME=$target $args -l "$log" < /dev/null > /dev/null 2>&1
            uvm_ok "$log" $? ;;
    core)   xrun -f $FLIST $UVM -xmlibdirname xcelium_core.d +UVM_TESTNAME=$target $args -l "$log" < /dev/null > /dev/null 2>&1
            uvm_ok "$log" $? ;;
    fw)     xrun -f $FLIST $UVM -xmlibdirname xcelium_core.d +UVM_TESTNAME=soc_fw_test +FW=$target $args -l "$log" < /dev/null > /dev/null 2>&1
            uvm_ok "$log" $? ;;
    tb)     xrun -f $target $args -xmlibdirname "xcelium_tb_$(basename "$target" .f).d" -l "$log" < /dev/null > /dev/null 2>&1
            tb_ok "$log" ;;
    *)      echo "    unknown mode '$mode'"; false ;;
  esac
  if [ $? -eq 0 ]; then res=PASS; npass=$((npass+1)); else res=FAIL; nfail=$((nfail+1)); fi
  echo "    $res   ($log)"
  printf "%-18s %-7s %-6s %-12s %s\n" "$id" "$mode" "$res" "$g6" "$owner" >> "$summary"
done < "$LIST"

echo
cat "$summary"
echo "--- $npass passed, $nfail failed (seed $SEED) ---"
[ $nfail -eq 0 ]
