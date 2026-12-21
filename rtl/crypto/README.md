# ED25519-ASIC-Implementation

## Project Overview
This repository contains a high-performance, area-optimized hardware accelerator for Ed25519 digital signature verification. Targeted for integration into resource-constrained environments like 65nm RISC-V IoT SoCs, the core provides complete hardware offloading for the complex elliptic curve cryptography (ECC) and hashing operations required to authenticate signatures. 

## Architecture & Key Features
To balance silicon footprint and computational throughput, the design relies on a shared-resource datapath orchestrated by a dual-level control scheme. 

*   **Microcoded Control Logic**: The execution flow is governed by a two-tier finite state machine. The `master_fsm` handles macro-level ECC operations (such as point decompression, scalar multiplication, and the final $P_1 == P_2$ authentication check). It interfaces with a ROM-driven `micro_sequencer` that issues atomic, cycle-by-cycle routing commands to the datapath.
*   **Area-Optimized Datapath**: Features a custom 256-bit ALU paired with a heavily optimized, 18-cycle iterative 64x64 schoolbook multiplier that generates 512-bit products.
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

`tb_ed25519_ref.sv` runs every vector from reset and compares `signature_valid` with the model (fails the run on any mismatch). Run with the crypto file list without `tb_top_most_firmware.sv`; add `+define+WHITEBOX` to also check that `reject_flag` fires for invalid inputs; `+VEC_START/+VEC_MAX/+VERBOSE` select vectors. Cycle counts are engine-clock cycles (one `clk_i` pulse per `CRYPTO_CLK_DIV`). Wycheproof vectors are not included.
