# ED25519-ASIC-Implementation

## Project Overview
This repository contains a high-performance, area-optimized hardware accelerator for Ed25519 digital signature verification. Targeted for integration into resource-constrained environments like 65nm RISC-V IoT SoCs, the core provides complete hardware offloading for the complex elliptic curve cryptography (ECC) and hashing operations required to authenticate signatures. 

## Architecture & Key Features
To balance silicon footprint and computational throughput, the design relies on a shared-resource datapath orchestrated by a dual-level control scheme. 

*   **Microcoded Control Logic**: The execution flow is governed by a two-tier finite state machine. The `master_fsm` handles macro-level ECC operations (such as point decompression, scalar multiplication, and the final $P_1 == P_2$ authentication check). It interfaces with a ROM-driven `micro_sequencer` that issues atomic, cycle-by-cycle routing commands to the datapath.
*   **Area-Optimized Datapath**: Features a custom 256-bit ALU paired with a area-optimized iterative 64x32 multiplier (34-cycle, product scanning) that generates 512-bit products.
*   **Fast Field Arithmetic**: Modulo arithmetic for the Ed25519 prime ($p=2^{255}-19$) is drastically accelerated using a dedicated, purely combinatorial Pseudo-Mersenne reducer. The micro-sequencer also natively executes Barrett reductions when required.
*   **Integrated SHA-512 Engine**: Includes a self-contained SHA-512 hardware core with a dedicated message scheduler and an automated preprocessor to handle message padding and the $h = H(R \parallel A \parallel M)$ digest generation.
*   **Disciplined Memory Management**: Operates on a strict 32-word $\times$ 256-bit register map. Memory is highly structured into persistent storage zones for constants and base points, alongside volatile active execution scratchpads that are aggressively overwritten during loops to minimize register overhead.

---

## Hardware Developer Workflow

This project uses a version-controlled Tcl workflow to keep the repository clean. **Do not push `.xpr`, `.cache`, or `.runs` folders to GitHub.**

### How to Build the Project
When you pull new code from GitHub, you must regenerate your local Vivado project:
1. Delete the inner `ED25519/ED25519` folder if it exists (this clears old caches).
2. Open Vivado.
3. Open the Tcl Console at the bottom of the welcome screen.
4. Run: `cd [Your-Path]/ED25519-ASIC-Implementation/ED25519`
5. Run: `source build_project.tcl`

### How to Add New Hardware Files
Do not use Vivado's "Create File" button, as it will bury your code in ignored folders.
1. Create your new `.v` or `.sv` file directly inside the `ED25519.srcs/` folder using VS Code.
2. In Vivado, click **Add Sources -> Add Files**.
3. **CRITICAL:** Uncheck the *"Copy sources into project"* box before clicking Finish.
4. Before you commit your code to Git, run `write_project_tcl -force build_project.tcl` in the Vivado console so the build script knows about your new file!

---

## Standards compliance (pure Ed25519 verification)

Implements verification per RFC 8032 section 5.1.7 (pure Ed25519, 64-byte signature, `h = SHA-512(R || A || M) mod L`). Checks enforced by `master_fsm`; any failure sets a sticky `reject_flag` and the verdict becomes invalid (the computation still runs to completion):

| Check | Where |
|---|---|
| `S < L` | `ST_CHK_S_LT_L` (microcode seq 24) |
| `y < p` for A and R (canonical encoding) | `y_ge_p` in `alu.sv`, latched after `ST_DECOMP_START` |
| `x = 0` with sign bit 1 rejected | `a_is_p` in `alu.sv`, latched after `ST_S3_FIX_SIGN` |
| Invalid square root rejected | `ST_S3_RECHECK` (x^2 == u/v again after the sqrt(-1) fudge) |

Behaviour that is intentional or open:
- **Message length must be a multiple of 4 bytes.** The SHA-512 padder and the CSR interface work in 32-bit words. Fixing this needs changes outside `rtl/crypto/` (wrapper); acknowledged and waived. The wrapper also rejects empty messages.
- The check is the cofactorless equation `[S]B = R + [h]A` (allowed by RFC 8032). Small-order A or R are not rejected (RFC 8032 does not require it).
- FIPS 186-5 section 7.7 (checked against the standard text): decoding failures of R or A and `S >= L` must reject (enforced above); the cofactored equation is the specified form, and checking `[S]B = R + [h]A` instead is explicitly permitted ("sufficient, but not required"). No small-order rejection is required.
- One verification per reset (wrapper behaviour).

## Verification

`ref/ed25519_ref.py` is an independent pure-Python model (no RTL code shared). From the repo root:

    python3 -I rtl/crypto/ref/ed25519_ref.py [--seed N]     # writes ref/vectors.mem, ref/vectors.txt

`tb_ed25519_ref.sv` runs every vector from reset and compares `signature_valid` with the model (fails the run on any mismatch). Run with the crypto file list without `tb_top_most_firmware.sv`; add `+define+WHITEBOX` to also check that `reject_flag` fires for invalid inputs; `+VEC_START/+VEC_MAX/+VERBOSE` select vectors. Cycle counts are engine-clock cycles (one `clk_i` pulse per `CRYPTO_CLK_DIV`). 

Wycheproof (C2SP `testvectors_v1/ed25519_test.json`, 210 cases) is run through the same testbench:

    python3 -I rtl/crypto/ref/wycheproof_to_vectors.py <path to ed25519_test.json>   # writes ref/wycheproof.mem/.txt
    ... +VECFILE=rtl/crypto/ref/wycheproof.mem

The converter keeps only cases the interface can take: 96 of 210 (87 accept, 9 reject; 15 of them are
"acceptable" cases checked against the model's cofactorless verdict). 102 are skipped because the message length
is not a multiple of 4 bytes (known limitation) and 12 because the signature is not 64 bytes. The model agrees with
Wycheproof on every valid/invalid case. The final RTL and the pre-optimisation engine both pass all 96.

## Area and timing optimisations
Functional behaviour is unchanged. Every register-file write (destination and value, in order)
of the optimised engine equals that of the engine before these changes, on all 127 test vectors.
Only the number of cycles per verification changes (see the multiplier).

- `ALU/alu.sv`: the reduced add (`a+b`, then compare/subtract p) and reduced subtract are computed in
  parallel with the plain result and selected at the end, instead of in series.
- `ALU/alu_top.sv`, `ALU/alu.sv`: the pseudo-Mersenne reducer is now in `alu_top` and its output is
  registered. The multiplier raises `done` on the same edge as its last word, and the sequencer needs
  one more cycle before it reads the result, so the register adds no cycle.
- `ed/micro_seq.sv`: the microcode ROM is looked up one step ahead and its outputs are registered
  (22 flops), so the state -> seq_id -> ROM decode is no longer in series with the register-file read
  and the ALU. No cycle change.
- `ed/reg_file.sv`: registers 6 and 22 only ever hold the constant 1 (Z of an affine point), so they
  are constants and have no flops. A write of any other value is flagged by a simulation-only check.
- `ALU/multiplier.sv`: 64x32 product scanning (32 products, 104-bit column accumulator) instead of the
  64x64 array. Latency is 34 cycles instead of 18 (fixed, same interface and `done` behaviour).
  A verification takes about 8449 multiplies: ~202k -> ~338k engine cycles; in the full SoC the power-on to
  handoff time rises from 462,555 to 727,227 cycles (demo image) and from 661,488 to 933,714 cycles
  (largest 8 KB image), against the 2,000,000 cycle boot watchdog (47% used in the worst case).
  `verif/debugger/secure_boot_dbg_tb.sv` scales its own watchdog (`WDT_CYCLES`); it was raised from
  600,000 to 1,000,000 because one verification now takes ~678k cycles there.

Sky130 synthesis (Genus, slow corner, crypto block only, cell area / worst slack):

| | baseline | final |
|---|---|---|
| 10 ns target | 1,242,255 um2 / -3574 ps | 825,275 um2 (-34%) / met (s12; the final adds only the reducer register) |
| 8 ns target | not run | -717 ps, i.e. about 8.7 ns |

The limit is now the register-file read -> ALU add/sub -> register-file write path. Sky130 numbers do
not carry over to the 28 nm target; they show relative improvement only, and no 28 nm timing or area
target has been demonstrated.

Verification of the final RTL: 127-vector model comparison (all pass, `reject_flag` checks), write-trace
equivalence against the pre-optimisation engine (127/127 identical), `tb_top_most_firmware` (512 KB),
and the full 28-test regression with seeds 1 and 7 (28 passed, 0 failed).
