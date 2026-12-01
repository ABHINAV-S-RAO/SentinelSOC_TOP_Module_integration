#!/bin/bash
# Build and sign every G6 core-mode firmware test (no RISC-V toolchain needed).
#   software/tests/g6/<name>.S  ->  verif/vip_verif/images/<name>.flash.hex
# Every image is signed with the same TEST-ONLY key as verif/soc/images, so the
# UVM top uses verif/soc/images/app.pubkey.mem as the OTP key.
# Run from the repo root:  bash software/tests/g6/build.sh [name ...]
# With no names, builds every .S in software/tests/g6/ (lib/ is not a test).
set -e
SRC=software/tests/g6
OUT=verif/vip_verif/images
BLD=build/g6
mkdir -p "$OUT" "$BLD"

if [ $# -gt 0 ]; then
  names="$*"
else
  names=$(cd "$SRC" && ls *.S | sed 's/\.S$//')
fi

for n in $names; do
  n=${n%.S}
  python3 software/tools/rvasm.py "$SRC/$n.S" -I "$SRC/lib" --base 0x00010044 -o "$BLD/$n"
  python3 software/tools/sign_image.py "$BLD/$n.bin" -o "$BLD/$n.img"
  cp "$BLD/$n.img.flash.hex" "$OUT/$n.flash.hex"
  cp "$BLD/$n.sym" "$OUT/$n.sym"
done

# All images share the TEST-ONLY key: make sure it is the one the TB loads.
if ! diff -q <(grep -v '^//' "$BLD/$n.img.pubkey.mem") <(grep -v '^//' verif/soc/images/app.pubkey.mem) > /dev/null; then
  echo "ERROR: signing key differs from verif/soc/images/app.pubkey.mem" >&2
  exit 1
fi
echo "images in $OUT"
