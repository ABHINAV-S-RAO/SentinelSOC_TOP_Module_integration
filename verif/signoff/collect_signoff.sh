#!/bin/bash
# =============================================================================
# verif/signoff/collect_signoff.sh -- freeze one regression run as sign-off
# evidence: a small folder that is committed once and linked from the G6 sheet.
#
#   bash verif/vip_verif/regress.sh            (or COV=1 ..., from the repo root)
#   bash verif/signoff/collect_signoff.sh [name]      default name g6_<YYYYMMDD>
#
# Writes verif/signoff/<name>/:
#   README.md              commit, branch, date, host, tool versions, command,
#                          pass/fail count, coverage headline
#   summary.txt            regress_logs/summary.txt (every test, PASS/FAIL)
#   coverage.txt           code coverage per instance        (COV=1 runs only)
#   coverage_overall.txt   code coverage totals              (COV=1 runs only)
#   func_coverage.txt      functional coverage, every bin    (COV=1 runs only)
#   tests/<id>.txt         the result part of each test log: tool version,
#                          seed, UVM report summary, errors, TEST PASSED/FAILED,
#                          [FCOV] lines (not the whole log)
# regress_logs/ itself stays git-ignored. Refuses to overwrite an existing
# folder: one run = one folder.
# =============================================================================
set -e
cd "$(git rev-parse --show-toplevel)"
LOGS=regress_logs
NAME=${1:-g6_$(date +%Y%m%d)}
OUT=verif/signoff/$NAME

[ -f "$LOGS/summary.txt" ] || { echo "no $LOGS/summary.txt: run verif/vip_verif/regress.sh first" >&2; exit 1; }
[ -e "$OUT" ] && { echo "$OUT already exists: pick another name (bash $0 <name>)" >&2; exit 1; }
mkdir -p "$OUT/tests"

cp "$LOGS/summary.txt" "$OUT/"
for f in coverage.txt coverage_overall.txt func_coverage.txt; do
  [ -f "$LOGS/$f" ] && cp "$LOGS/$f" "$OUT/" || echo "note: no $LOGS/$f (not a COV=1 run?)"
done

# one trimmed file per test in summary.txt
ids=$(awk 'NR > 1 {print $1}' "$LOGS/summary.txt")
for id in $ids; do
  log="$LOGS/$id.log"
  t="$OUT/tests/$id.txt"
  if [ ! -f "$log" ]; then
    echo "log $log missing" > "$t"
    continue
  fi
  {
    echo "# $id -- extract of $log ($(wc -l < "$log") lines in full)"
    grep -m1 -E "^TOOL:|xrun\(64\):|xrun: [0-9]" "$log" || true
    grep -m1 -E "svseed|SVSEED|seed" "$log" || true
    echo
    echo "## errors / failures"
    grep -E "UVM_ERROR [^:]*@|UVM_FATAL [^:]*@|\*E,|\*F,|TEST FAILED|TESTS FAILED|\[(APP|TEST)\] FAIL" "$log" | head -40 || true
    echo
    echo "## result"
    grep -E "TEST PASSED|ALL TESTS PASSED|\[FCOV\]|\[APP\]|PASS" "$log" | grep -v "UVM_INFO.*RNTST" | tail -40 || true
    if grep -q "UVM Report Summary" "$log"; then
      echo
      sed -n '/UVM Report Summary/,/\*\* Report counts by id/p' "$log"
    fi
  } > "$t"
done

npass=$(awk 'NR > 1 && $3 == "PASS"' "$LOGS/summary.txt" | wc -l)
ntot=$(awk 'NR > 1' "$LOGS/summary.txt" | wc -l)
xv=$(xrun -version 2>/dev/null | head -1)
[ -n "$xv" ] || xv="xrun not on PATH"
iv=$( (${IMC:-imc} -version 2>/dev/null || true) | grep -m1 -iE "imc|version" || echo "n/a")

cat > "$OUT/README.md" <<EOF
# Regression sign-off evidence: $NAME

| | |
|---|---|
| Result | **$npass / $ntot tests passed** |
| Commit | \`$(git rev-parse HEAD)\` ($(git rev-parse --abbrev-ref HEAD)) |
| Uncommitted changes when run | $( [ -z "$(git status --porcelain -- rtl verif software ':!verif/signoff')" ] && echo none || echo "**yes** (rtl/verif/software differ from the commit)" ) |
| Collected | $(date '+%Y-%m-%d %H:%M %Z') on $(hostname) by $(whoami) |
| Simulator | $xv |
| Coverage tool | $iv |
| Command | \`bash verif/vip_verif/regress.sh\` (COV=1 if coverage files are present), seed in each tests/<id>.txt |

## Files
- \`summary.txt\`: every test with PASS/FAIL, G6 item and owner
- \`coverage.txt\`, \`coverage_overall.txt\`: code coverage (merged over all tests, no waivers applied)
- \`func_coverage.txt\`: functional coverage, every bin
- \`tests/<id>.txt\`: the result section of each test log

## Tests
\`\`\`
$(cat "$LOGS/summary.txt")
\`\`\`
EOF
if [ -f "$LOGS/coverage.txt" ]; then
  { echo; echo "## Code coverage (head of coverage.txt)"; echo '```'; head -12 "$LOGS/coverage.txt"; echo '```'; } >> "$OUT/README.md"
fi

echo "evidence in $OUT ($(du -sh "$OUT" | cut -f1)): $npass/$ntot passed"
echo "commit it once:  git add $OUT && git commit -m \"G6 sign-off evidence: $NAME\""
