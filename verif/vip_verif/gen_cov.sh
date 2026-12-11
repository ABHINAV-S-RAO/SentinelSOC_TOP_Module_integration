#!/bin/bash
# =============================================================================
# gen_cov.sh -- Merge G6 IMC coverage runs and package text + HTML reports
#               for a target instance under final_soc_top.
#
# Usage (from anywhere in the repo on the lab server):
#   bash verif/vip_verif/gen_cov.sh [instance_name]
#
# Examples:
#   bash verif/vip_verif/gen_cov.sh                # defaults to u_apb_uart
#   bash verif/vip_verif/gen_cov.sh u_apb_uart
#   bash verif/vip_verif/gen_cov.sh u_apb_spi
#   bash verif/vip_verif/gen_cov.sh u_apb_qspi
#
# Output: /tmp/cov_<USER>.tar.gz (contains HTML report + cov_report.txt)
# =============================================================================
set -e

INST="${1:-u_apb_uart}"
REPO_ROOT="$(git rev-parse --show-toplevel)"
TMP_DIR="/tmp/cov_${USER}"
TAR_FILE="/tmp/cov_${USER}.tar.gz"

cd "$REPO_ROOT"
export PATH="/home/install/VMANAGER2209/tools/bin:/home/install/XCELIUM2209/tools/bin:$PATH"

rm -rf "$TMP_DIR" "$TAR_FILE" cov_work/g6_merged
mkdir -p "$TMP_DIR"

# Absolute paths are required: IMC 22.09 prefixes relative merge paths with cov_work/
RUNS=$(find "$PWD/cov_work/g6" -mindepth 1 -maxdepth 1 -type d ! -name "*merged*" | tr "\n" " ")
if [ -z "$RUNS" ]; then
  echo "Error: no coverage runs found in $PWD/cov_work/g6 (run with COV=1 first)" >&2
  exit 1
fi

MERGED="$PWD/cov_work/g6_merged"

imc -exec /dev/stdin << IMC_EOF
merge $RUNS -out $MERGED -overwrite -initial_model union_all
load -run $MERGED
report -summary -metrics block:expression:fsm:toggle -inst final_soc_top.${INST} final_soc_top.${INST}.* final_soc_top.${INST}.*.* -out ${TMP_DIR}/cov_report.txt
report -detail -metrics block:expression:fsm -uncovered -inst final_soc_top.${INST} final_soc_top.${INST}.* final_soc_top.${INST}.*.* -out ${TMP_DIR}/cov_detail.txt
report_metrics -out ${TMP_DIR}/html -metrics all -detail
IMC_EOF

cat "${TMP_DIR}/cov_detail.txt" >> "${TMP_DIR}/cov_report.txt"
mv "${TMP_DIR}/cov_report.txt" "${TMP_DIR}/html/"
tar -czf "$TAR_FILE" -C "${TMP_DIR}/html" .
echo "Done: ${TAR_FILE} (user: ${USER}, instance: ${INST})"
