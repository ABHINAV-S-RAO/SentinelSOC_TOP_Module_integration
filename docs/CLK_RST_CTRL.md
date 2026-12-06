# SentinelSoC — Clock & Reset Controller (`soc_clk_rst_ctrl`)

| | |
|---|---|
| Status | **Implemented and verified on Xcelium** (Phase 1 clock gating + crypto divider + QSPI bus-error guard, and Phase 2 5-stage staggered reset sequencer wired in `final_soc_top`). SoC-level firmware tests and coverage closure are pending (see Section 8). |
| RTL | [`rtl/soc/soc_clk_rst_ctrl.sv`](../rtl/soc/soc_clk_rst_ctrl.sv), [`rtl/soc/soc_clk_gate.sv`](../rtl/soc/soc_clk_gate.sv) |
| Integrated in | [`rtl/soc/final_soc_top.sv`](../rtl/soc/final_soc_top.sv) (APB `0x1050_4000`), [`rtl/soc/soc_secure_boot.sv`](../rtl/soc/soc_secure_boot.sv) |
| Unit test | [`verif/clk_rst/tb_clk_rst_ctrl.sv`](../verif/clk_rst/tb_clk_rst_ctrl.sv) (`verif/clk_rst/run_xrun.sh`) |

---

## 1. Overview & Phased Bring-Up

`soc_clk_rst_ctrl` is the SoC's Clock Control Unit (CCU) and Reset Sequencer. It sits on the APB peripheral bus at **`0x1050_4000`** (4 KB window) and provides:

1. **Clock distribution & gating** — generates `clk_sys_o`, gated `clk_qspi_o`, and divided + gated `clk_crypto_o` (plus synchronous enable strobe `crypto_ce_o`).
2. **Post-boot crypto shutdown** — when `LOCK_CRYPTO_ON_BOOT = 1`, hardware automatically gates off `clk_crypto_o` once `boot_done_i` asserts, and blocks software from re-enabling it.
3. **Reset synchronization & staggered sequencing** — synchronizes cold POR (`rst_ni` → `por_rst_no`) and sequences five active-low domain resets on POR and debugger warm reset (`ndmreset_i`).

To keep integration risk low, bring-up is split into two phases controlled by the `STAGGERED_RST` parameter:

| Phase | `STAGGERED_RST` | Behaviour |
|---|---|---|
| **Phase 1** | `1'b0` | **Clock gating only.** All five reset outputs pass through `sys_rst_ni` (`rst_ni & ~ndmreset`), and the internal `CLK_EN` register and crypto divider reset on `sys_rst_ni`. |
| **Phase 2 (current)** | `1'b1` | **Staggered reset sequencer enabled.** The FSM drives all five domain resets in order, spaced by `RST_STAGE_DELAY` cycles, and `por_rst_no` drives cold-POR-only blocks. |

---

## 2. Block Diagram

```
                     ┌──────────────────────────────────────────────────┐
  clk_i ────────────►│  clk_sys_o ──────────────────────────────────────┼──► SoC fabric / CPU / periphs
                     │                                                  │
                     │  ┌──────────────┐   ┌──────────────┐             │
  rst_ni ───────────►│  │ 2-FF POR     │──►│ Staggered    │──► por_rst_no
  ndmreset_i ───────►│  │ Synchronizer │   │ Reset FSM    │──► rst_interconnect_no
  sys_rst_ni ───────►│  └──────────────┘   │ (Phase 2)    │──► rst_mem_dift_no
  test_en_i ────────►│                     └──────┬───────┘──► rst_crypto_no
                     │                            │        ──► rst_periph_no
                     │                            ▼        ──► rst_cpu_no
  APB (0x1050_4000) ◄┼─► CLK_EN (0x000)    RST_STATUS (0x004)           │
  boot_done_i ──────►│     │         │                                  │
                     │     │ [1]     │ [0] & ~(LOCK && boot_done)       │
                     │     ▼         ▼                                  │
                     │  ┌─────┐   ┌────────────┐                        │
                     │  │ ICG │   │ Pulse Div  ├──► crypto_ce_o ────────┼──► soc_secure_boot (CSR bridge)
                     │  └──┬──┘   │ (/ N) +ICG ├──► clk_crypto_o ───────┼──► soc_secure_boot (top_most + OTP)
                     │     │      └────────────┘                        │
                     │     ├──► clk_qspi_o ─────────────────────────────┼──► u_apb_qspi.HCLK
                     │     └──► clk_qspi_en_o ──────────────────────────┼──► APB error guard + irq_qspi mask
                     └──────────────────────────────────────────────────┘
```

---

## 3. Parameters & Ports

### Parameters

| Parameter | Default | Description |
|---|---|---|
| `CRYPTO_CLK_DIV` | `1` (`2` in `final_soc_top`) | Crypto clock divisor ($N \ge 1$, any integer including odd). Generates one `clk_i` pulse every $N$ cycles. |
| `WAIT_OSC_CYCLES` | `4` | Oscillator stabilization cycles after `por_rst_no` deasserts before releasing Stage 1 (Phase 2). Override to ~5000 for silicon. |
| `RST_STAGE_DELAY` | `4` | Cycles between consecutive reset stage releases (Phase 2). |
| `LOCK_CRYPTO_ON_BOOT` | `1'b1` | `1`: force `clk_crypto_o` off once `boot_done_i = 1` and block software writes to `CLK_EN[0]`. `0`: software keeps control after boot. |
| `STAGGERED_RST` | `1'b0` | `0`: Phase 1 (reset outputs mirror `sys_rst_ni`). `1`: Phase 2 (staggered FSM drives reset outputs). |

### Key Ports

| Port | Dir | Description |
|---|---|---|
| `clk_i` | in | Root system clock |
| `rst_ni` | in | Raw asynchronous active-low Power-On Reset |
| `sys_rst_ni` | in | Existing SoC system reset (`rst_ni & ~ndmreset`), used when `STAGGERED_RST = 0` |
| `ndmreset_i` | in | Active-high warm reset from Debug Module (`dmcontrol.ndmreset`) |
| `boot_done_i` | in | Hardware `boot_done` flag from `soc_ctrl_regs` |
| `test_en_i` | in | DFT scan bypass — forces all reset outputs to `rst_ni` and forces all ICGs transparent |
| `paddr_i` .. `pslverr_o` | in/out | APB3 slave interface (12-bit offset, single-cycle `pready_o = 1`) |
| `clk_sys_o` | out | Direct passthrough of `clk_i` |
| `clk_qspi_o` | out | ICG-gated clock for `u_apb_qspi` |
| `clk_crypto_o` | out | Pulse-divided, ICG-gated clock for the SHA-512/Ed25519 engine and OTP |
| `crypto_ce_o` | out | Effective clock-enable pulse feeding `u_icg_crypto` (1 in the cycle immediately before a `clk_crypto_o` rising edge) |
| `clk_qspi_en_o` | out | Effective QSPI clock enable (used by `final_soc_top` for the APB error guard and IRQ mask) |
| `clk_crypto_en_o` | out | Effective crypto clock enable (`clk_crypto_en_q & ~(LOCK_CRYPTO_ON_BOOT && boot_done_i)`) |
| `por_rst_no`, `rst_*_no` | out | Active-low domain resets (see Section 7) |

---

## 4. Register Map (`0x1050_4000`)

Defined in [`software/soc.h`](../software/soc.h) under `APB_CLKRST_BASE = 0x10504000`.

### `0x000` — `CLK_EN` (RW, reset `0x0000_0003`)

| Bits | Name | Access | Reset | Description |
|---|---|---|---|---|
| `31:2` | Reserved | RO | `0` | Reads as 0, writes ignored. |
| `1` | `clk_qspi_en` | RW | `1` | `1`: QSPI clock running and APB window accessible. `0`: QSPI clock gated off; APB accesses to `0x1050_0000` return a bus error. |
| `0` | `clk_crypto_en` | RW* | `1` | `1`: crypto clock enabled. `0`: crypto clock gated off. **Read returns the effective enable** (reads `0` once locked off by `boot_done`). Writes are ignored while locked off. |

*Both bits reset to `1` on **POR** and on **`ndmreset`**, so JTAG recovery and warm-reset re-verification always start with clocks enabled.*

### `0x004` — `RST_STATUS` (RO, reset `0x0000_0000` during POR; `0x0000_003E` once running after POR)

| Bits | Name | Access | Description |
|---|---|---|---|
| `31:6` | Reserved | RO | Reads as 0. |
| `5` | `rst_cpu_n` | RO | Live level of `rst_cpu_no` (`1` = released). |
| `4` | `rst_periph_n` | RO | Live level of `rst_periph_no`. |
| `3` | `rst_crypto_n` | RO | Live level of `rst_crypto_no`. |
| `2` | `rst_mem_dift_n` | RO | Live level of `rst_mem_dift_no`. |
| `1` | `rst_interconnect_n` | RO | Live level of `rst_interconnect_no`. |
| `0` | `last_rst_was_ndm` | RO | `0` after cold POR, `1` after debugger `ndmreset`. |

### Error Handling

- **Write to `RST_STATUS` (`0x004`)**: returns `pslverr_o = 1`, register unaffected.
- **Any read/write to unmapped offsets (`>= 0x008`)**: returns `pslverr_o = 1`, `prdata_o = 0`.
- `pready_o` is tied to `1` (gated with `PENABLE` in `final_soc_top`'s APB response mux to match `obi_to_apb`).

---

## 5. Clock Gating & Crypto Clock Architecture

### 5.1 Integrated Clock Gating Cell (`soc_clk_gate`)

Both `clk_qspi_o` and `clk_crypto_o` are gated through [`rtl/soc/soc_clk_gate.sv`](../rtl/soc/soc_clk_gate.sv):

- A transparent-low latch samples `en_i | test_en_i` while `clk_i == 0`, then ANDs the latched value with `clk_i`.
- Changes to `en_i` during the high phase of `clk_i` cannot cut a pulse short or create runt glitches.
- During synthesis, replace the behavioral body with the target PDK's standard ICG cell.

### 5.2 Synchronous Pulse-Divided Crypto Clock (No CDC)

Instead of dividing with a toggle flip-flop (which creates a generated clock with skew against `clk_i`), `soc_clk_rst_ctrl` uses a **pulse-gated divider**:

- A modulo-`CRYPTO_CLK_DIV` counter asserts `ce_div = 1` for one `clk_i` cycle out of every `CRYPTO_CLK_DIV` cycles (always `1` when `CRYPTO_CLK_DIV == 1`).
- `crypto_ce_o = ce_div & clk_crypto_en_o` feeds `u_icg_crypto.en_i`.
- Because `clk_crypto_o` is a gated subset of `clk_i` pulses, its rising edges are aligned to `clk_i` — **single synchronous clock domain, no CDC required**, and works for any integer divisor $N \ge 1$ (including odd values).
- In `soc_secure_boot`, the CSR bridge to `top_most` gates its `csr_req_i` and `start_verify_i` strobes with `crypto_ce_i`, so every access is presented in the exact cycle before a `clk_crypto_i` rising edge and read data is valid on the following `clk_i` cycle.

### 5.3 Post-Boot Crypto Shutdown (`LOCK_CRYPTO_ON_BOOT = 1`)

- During normal boot or JTAG recovery, `boot_done_i == 0`, so `clk_crypto_o` runs and `soc_secure_boot` verifies the firmware image.
- The moment Ibex fetches the first verified instruction at `ENTRY` (`0x0001_0044`), hardware sets `boot_done = 1`.
- `soc_clk_rst_ctrl` immediately forces `clk_crypto_en_o = 0` → `crypto_ce_o = 0` → `clk_crypto_o` stops cleanly at the next low phase.
- Software writes to `CLK_EN[0]` are ignored while `boot_done_i == 1`, and reads of `CLK_EN[0]` return `0`.
- `soc_secure_boot`'s VERIFY registers (`0x0005_0000`) remain clocked by `clk_i`, so firmware can still read `VERIFY_STATUS`, `CODE_WORDS`, and `ENTRY` without hanging or faulting.
- On `ndmreset` or POR, `boot_done` clears to `0` and `CLK_EN` resets to `2'b11`, restoring the crypto clock for the next boot or JTAG recovery attempt.

---

## 6. QSPI Clock Gating & APB Bus-Error Guard

The PULP `apb_spi_master` (`u_apb_qspi`) uses a single clock (`HCLK`) for both its APB interface and its SPI engine, and hardwires `PREADY = 1'b1`. If `HCLK` were simply gated off without protection, APB writes would be silently dropped and reads would return stale register values.

To make gating fail-loud in [`rtl/soc/final_soc_top.sv`](../rtl/soc/final_soc_top.sv):

1. **Clock:** `u_apb_qspi.HCLK` is driven by `clk_qspi_o`.
2. **PSEL masking:** `psel_qspi = psel_qspi_raw && clk_qspi_en_w`, so the gated block never sees a partial APB transaction.
3. **Bus-error interception:** When `psel_qspi_raw && !clk_qspi_en_w`, the APB response mux immediately returns `prdata = 0`, `pready = 1` (gated by `penable`), and `pslverr = 1`. `obi_to_apb` propagates `pslverr` as an OBI error, which raises a precise load/store access fault in Ibex instead of silently failing or hanging.
4. **IRQ masking:** `irq_qspi = qspi_events[0] & clk_qspi_en_w`, preventing a frozen interrupt line from holding a PLIC source high while gated.
5. **Software contract:** Software should only clear `CLK_EN[1]` when QSPI is idle (no transfer in progress), since gating `HCLK` mid-transfer freezes `spi_clk_o` and `spi_csn_o` in their current state.

---

## 7. Reset Architecture (Phase 1 vs Phase 2)

### 7.1 Cold POR Synchronizer

`rst_ni` passes through a 2-FF async-assert, sync-deassert synchronizer (`por_sync_q`) to produce `por_rst_no`. When `test_en_i = 1`, `por_rst_no` bypasses directly to `rst_ni`.

### 7.2 Staggered Reset Sequencer FSM

The FSM runs on `clk_i` and resets asynchronously on `por_rst_no`:

```
  POR (por_rst_no = 0)
    └─► ST_WAIT_OSC (WAIT_OSC_CYCLES)
          │
          ▼  ◄── ndmreset_i (re-asserts all 5 resets, sets last_rst_was_ndm = 1, skips osc wait)
        ST_RST_INTERCONNECT  (releases rst_interconnect_no, waits RST_STAGE_DELAY)
          ▼
        ST_RST_MEM_DIFT      (releases rst_mem_dift_no,     waits RST_STAGE_DELAY)
          ▼
        ST_RST_CRYPTO        (releases rst_crypto_no,       waits RST_STAGE_DELAY)
          ▼
        ST_RST_PERIPH        (releases rst_periph_no,       waits RST_STAGE_DELAY)
          ▼
        ST_RST_CPU           (releases rst_cpu_no)
          ▼
        ST_RUN               (stays here until POR or ndmreset_i)
```

- **Phase 1 (`STAGGERED_RST = 0`):** Legacy/bypass mode where all five `rst_*_no` outputs mirror `sys_rst_ni`.
- **Phase 2 (`STAGGERED_RST = 1`, active in `final_soc_top.sv`):** Each SoC domain is wired to its dedicated reset output:

| Reset Domain | Signal | Blocks in `final_soc_top.sv` |
|---|---|---|
| **Cold POR only** | `por_rst_no` | `u_dm_obi_top`, `u_dmi_jtag`, `u_soc_recovery.por_rst_ni`, DSRAM shadow `tag_mem` (survives `ndmreset`) |
| **Stage 1: Interconnect** | `rst_interconnect_no` | `u_soc_addr_decode`, `u_obi_to_apb`, `u_soc_ctrl_regs`, internal `CLK_EN` register |
| **Stage 2: Mem / DIFT** | `rst_mem_dift_no` | `u_dift_obi_ctrl`, DIFT tag pipeline registers |
| **Stage 3: Crypto** | `rst_crypto_no` | `u_secure_boot` (SHA-512, Ed25519, OTP, VERIFY registers) |
| **Stage 4: Peripherals** | `rst_periph_no` | `u_apb_uart`, `u_apb_qspi`, `u_apb_spi`, `u_apb_timer`, `u_apb_gpio`, `u_plic` (+ response flops), `u_clint` |
| **Stage 5: CPU** | `rst_cpu_no` | `u_ibex_top`, `u_soc_recovery.sys_rst_ni` (watchdog & halt-arm release with CPU) |

---

## 8. Verification

### Unit Testbench (`verif/clk_rst/`)

Run from the repository root on a machine with Cadence Xcelium:

```sh
verif/clk_rst/run_xrun.sh
```

`tb_clk_rst_ctrl.sv` instantiates five Phase-1 configurations (`DIV = 1, 2, 3, 4` with `LOCK = 1`, plus `DIV = 2` with `LOCK = 0`) and three Phase-2 staggered-reset configurations (`WAIT/STAGE = 4/4, 1/1, 8/3`), with functional covergroups and checks for:

- Reset values of `CLK_EN` (`0x3`) and `RST_STATUS` (`0x3E` after POR).
- QSPI gating via APB (edge count drops to 0, `clk_qspi_en_o` follows, resumes cleanly).
- Crypto divide ratio across even and odd `CRYPTO_CLK_DIV`, and cycle-exact alignment of `crypto_ce_o` to `clk_crypto_o` edges.
- `LOCK_CRYPTO_ON_BOOT`: `boot_done = 1` forces `clk_crypto_o` off, `CLK_EN[0]` reads `0`, software writes to bit 0 are ignored, QSPI remains controllable, and `ndmreset` restores both clocks.
- `ndmreset` restores gated clocks to enabled and sets `RST_STATUS[0]`.
- APB error responses on write to `RST_STATUS` (`0x004`) and any unmapped offset (`>= 0x008`).
- `test_en_i` bypass forces gated clocks on.
- Always-on pulse-width checker verifies zero glitches during random-phase toggling of `test_en_i` and `boot_done_i`, plus no X/Z on outputs.

### SoC Regressions

After the unit test passes, run the existing `final_soc_top` regressions to verify zero regressions across secure boot, QSPI boot, debugger, DIFT, and peripherals:

- `xrun -f verif/soc/files_full_soc.f` (plus `+TAMPER` and `+BIGIMAGE`)
- `xrun -f verif/debugger/files_secure_boot_dbg.f`
- `xrun -f verif/debugger/files_dift_dbg.f`
- `cd verif/vip_verif && make test_memmap` (plus `test_qspi`, `test_uart`, `test_spi`, `test_gpio`, `test_timer`, `test_irq`, `test_jtag`)

All unit and SoC regressions above pass on Xcelium.

### Pending / Open Items

- **SoC-level firmware tests (pending):** write a signed firmware test running on real Ibex to verify from software:
  - `CLKRST_CLK_EN[0]` reads `0` and stays write-locked after hardware `boot_done`;
  - `CLKRST_RST_STATUS` reports `0x3E` after POR (and bit 0 set after `ndmreset`);
  - clearing `CLKRST_CLK_EN[1]` triggers a precise load/store access fault when accessing `0x1050_0000`, and re-enabling restores normal QSPI access.
- **Coverage closure (deferred):** run `verif/clk_rst/cov_report.sh` and add IMC exclusions for structurally unreachable items (defensive `default:` branch, unused upper counter/data bits) before final sign-off.
