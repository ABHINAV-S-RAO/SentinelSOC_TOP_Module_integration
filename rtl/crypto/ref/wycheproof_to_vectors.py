#!/usr/bin/env python3
"""Convert the Wycheproof Ed25519 test file into the vector format of tb_ed25519_ref.sv.

Source (not stored in the repo): https://github.com/C2SP/wycheproof  testvectors_v1/ed25519_test.json
Run from the repo root:
    python3 -I rtl/crypto/ref/wycheproof_to_vectors.py <path to ed25519_test.json>
Writes rtl/crypto/ref/wycheproof.mem and rtl/crypto/ref/wycheproof.txt, run with
    +VECFILE=rtl/crypto/ref/wycheproof.mem

Only cases the hardware interface can take are written: signature of 64 bytes and a message length
that is a multiple of 4 bytes (the acknowledged limitation). The rest are counted and listed in the
summary. Expected verdicts: "valid" -> accept, "invalid" -> reject (both cross-checked against the
independent model in ed25519_ref.py; any disagreement stops the script). "acceptable" cases (small or
mixed order public keys, where cofactored and cofactorless verification may differ) use the model's
cofactorless verdict, which is the equation this design implements.
"""
import importlib.util
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("ed25519_ref", os.path.join(here, "ed25519_ref.py"))
ref = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ref)

if len(sys.argv) != 2:
    sys.exit(__doc__)
data = json.load(open(sys.argv[1]))
cat = {"valid": "WYCHEPROOF_VALID", "invalid": "WYCHEPROOF_INVALID", "acceptable": "WYCHEPROOF_ACCEPTABLE"}

rows, skipped_len, skipped_sig, n = [], 0, 0, 0
for g in data["testGroups"]:
    pk = bytes.fromhex(g["publicKey"]["pk"])
    for t in g["tests"]:
        n += 1
        msg, sig = bytes.fromhex(t["msg"]), bytes.fromhex(t["sig"])
        if len(sig) != 64 or len(pk) != 32:
            skipped_sig += 1
            continue
        if len(msg) % 4:
            skipped_len += 1
            continue
        mine = ref.verify(pk, msg, sig)
        if t["result"] == "valid":
            exp = True
        elif t["result"] == "invalid":
            exp = False
        else:
            exp = mine
        if t["result"] != "acceptable" and mine != exp:
            sys.exit("model disagrees with Wycheproof tcId %d" % t["tcId"])
        rows.append((exp, ref.CATS.index(cat[t["result"]]), pk, sig, msg, t["tcId"], ",".join(t["flags"])))

with open(os.path.join(here, "wycheproof.mem"), "w") as f, open(os.path.join(here, "wycheproof.txt"), "w") as tx:
    tx.write("idx expect category M_words tcId flags\n")
    for i, (e, c, A, sg, m, tc, fl) in enumerate(rows):
        rec = [int(e), c, len(m) // 4] + ref.words(A) + ref.words(sg[:32]) + ref.words(sg[32:]) + ref.words(m)
        f.write("".join("%08x\n" % w for w in rec))
        tx.write("%d %d %s %d %d %s\n" % (i, int(e), ref.CATS[c], len(m) // 4, tc, fl))
print("Wycheproof cases: %d | run on hardware: %d (accept %d, reject %d) | skipped: message length not a "
      "multiple of 4: %d, signature not 64 bytes: %d"
      % (n, len(rows), sum(r[0] for r in rows), sum(not r[0] for r in rows), skipped_len, skipped_sig))
