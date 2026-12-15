# PLIC (`plic_top`) — Architecture, Usage & Verification

**Accountable:** Vibhu  
**Module:** `plic_top` (`rtl/Interrupts/plic/`)  
**Instance in `final_soc_top.sv`:** `u_plic`  
**Base Address:** `0x0C00_0000` (4 MB OBI slave window, `SEL_PLIC` in `soc_addr_decode.sv`)  
**Configuration:** `N_SOURCE = 12`, `N_TARGET = 1`, `MAX_PRIO = 3` (`PRIOW = 2`), `le_i = 12'h0` (all level-triggered)  
**Interrupt Output:** `eip_targets_o[0]` → `irq_external` → `u_ibex_top.irq_external_i` (`mip.MEIP`, bit 11, `mcause = 0x8000_000B`)  
**Clock / Reset Domain:** `clk_i` (50 MHz) / `rst_periph_n` (active-low, Stage 4 peripheral reset)  

---

## 1. Overview & Architecture

The **Platform-Level Interrupt Controller (PLIC)** funnels all external peripheral interrupts into a single **Machine External Interrupt (`irq_external_i`)** pin on Ibex, adding per-source **priorities (`0..3`)**, per-source **enables**, a **priority threshold**, and a **claim/complete handshake** so firmware knows *which* peripheral fired and can service them in priority order.

```text
  Peripheral IRQ Sources (irq_sources_i[11:0])
  [0]=UART(1)  [1]=SPI2(2)  [2]=QSPI(3)  [3]=GPIO(4)  [4]=Timer(5)  [7]=DIFT(8)
  ([5]=BUF, [6]=SHA, [8..11] tied 0 in final_soc_top)
         │
         ▼
  ┌───────────────────┐   ip[11:0]   ┌────────────────────────┐
  │  rv_plic_gateway  ├─────────────►│     rv_plic_target     │───► eip_targets_o[0]
  │  (le_i = 12'h0,   │              │  (SEQUENTIAL arbiter:  │     (irq_external → Ibex)
  │   tracks ip & ia) │◄──claim──────┤   ip & ie & prio > thr,│
  │                   │◄──complete───┤   highest prio, lowest │
  └───────────────────┘              │   ID tie-break)        │
                                     └───────────┬────────────┘
                                                 │ prio_q, ie_q, threshold_q, claim_id
                                                 ▼
  Ibex Data OBI ──► 1-cycle OBI→reg shim ──► plic_regs (0x0C00_0000..0x0C20_0004)
```

### Submodules (`rtl/Interrupts/plic/`)
| File | Module | Role |
|---|---|---|
| `plic_top.sv` | `plic_top` | Top wrapper holding `prio_q[11:0]`, `ie_q[0][11:0]`, `threshold_q[0]`, claim/complete decode, and connecting gateway, target, and regmap. |
| `rv_plic_gateway.sv` | `rv_plic_gateway` | Latches `ip` (pending) and `ia` (active) per source. Clears `ip` on `claim`; holds `ia=1` (suppressing re-pend) until `complete`. |
| `rv_plic_target.sv` | `rv_plic_target` | Arbitrates enabled pending sources with `prio > threshold`; registers `irq` (`eip_targets_o[0]`) and `irq_id` (`claim_id[0]`). |
| `plic_regmap.sv` | `plic_regs` | Combinational address decoder for priority, pending, enable, threshold, and claim/complete registers. |

### Interrupt Source Map (`final_soc_top.sv`)
| Source ID | `irq_sources_i` Bit | Peripheral / Net | Status in `final_soc_top` |
|---|---|---|---|
| `0` | — | Reserved (no source) | Always `0` (RAZ/WI) |
| `1` | `[0]` | `u_apb_uart` (`irq_uart`) | Connected |
| `2` | `[1]` | `u_apb_spi` (`irq_spi2`) | Connected |
| `3` | `[2]` | `u_apb_qspi` (`irq_qspi`) | Connected |
| `4` | `[3]` | `g_gpio.u_apb_gpio` (`irq_gpio`) | Connected |
| `5` | `[4]` | `u_apb_timer` (`irq_timer_periph`) | Connected |
| `6` | `[5]` | BUF (unimplemented) | Tied `1'b0` |
| `7` | `[6]` | SHA | Tied `1'b0` |
| `8` | `[7]` | DIFT violation (`irq_dift`) | Connected |
| `9..12` | `[8..11]` | Unused | Tied `4'h0` |

### SoC Integration Notes (`final_soc_top.sv`)
* **OBI → `reg_req_t` shim**: `plic_gnt = plic_req` (zero-wait grant); `plic_rvalid`, `plic_rdata`, and `plic_err` are registered for a fixed 1-cycle OBI response.
* **Byte enables**: `plic_regs` ignores `wstrb` — every write updates the whole register field from `wdata`.
* **DIFT / Privilege**: Unprivileged-accessible (no PMP); reads return DIFT tag `0` (clean/trusted).

---

## 2. Register Map (Base: `0x0C00_0000`)

| Offset | Address | Name | Access | Reset | Bitfields / Description |
|---|---|---|---|---|---|
| `+0x0000` | `0x0C00_0000` | **PRIO0** | R (RAZ/WI) | `0x0` | Reserved source 0 priority (always reads `0`). |
| `+0x0004..+0x0030` | `0x0C00_0004 + 4*(id-1)` | **PRIO1..PRIO12** | RW | `0x0` | `[1:0]` Priority of source `id` (`0` = never interrupt, `1..3` = increasing priority). |
| `+0x1000` | `0x0C00_1000` | **PENDING (`ip`)** | RO | `0x0` | `[12:1]` Pending bit for source `1..12` (`[0]` = `0`). Writes return bus error (`err=1`). |
| `+0x2000` | `0x0C00_2000` | **ENABLE (`ie`)** | RW | `0x0` | `[12:1]` Enable bit for source `1..12` on Target 0 (`[0]` = `0`). |
| `+0x200000` | `0x0C20_0000` | **THRESHOLD** | RW | `0x0` | `[1:0]` Target 0 priority threshold. Only sources with `prio > threshold` can interrupt (`3` masks all). |
| `+0x200004` | `0x0C20_0004` | **CLAIM / COMPLETE (`cc`)** | RW | `0x0` | **Read (Claim)**: Returns highest-priority pending+enabled source ID (`0` if none) and clears its `ip` bit.<br>**Write (Complete)**: Writes `[3:0]` source ID to clear its `ia` (active) bit in the gateway. |
| *Other* | *Unmapped* | — | — | — | Returns `err_o = 1'b1`, `rdata_o = 32'h0`. |

---

## 3. Programming & Interrupt Lifecycle (End-to-End)

1. **Configure**: Write non-zero priorities (`1..3`) to `PRIO[id]`, set enable mask in `ENABLE`, set `THRESHOLD = 0`, and enable `mie.MEIE` (bit 11) + `mstatus.MIE` (bit 3) in Ibex.
2. **Event fires**: Peripheral asserts `irq_sources_i[id-1]`. Gateway latches `ip[id-1] = 1` and `ia[id-1] = 1`.
3. **Arbitration**: `rv_plic_target` finds the highest-priority source with `ip & ie == 1` and `prio > threshold` (lowest ID wins ties) and raises `irq_external = 1`.
4. **Claim**: Ibex enters the external-interrupt handler (`mcause = 0x8000_000B`) and reads `CLAIM/COMPLETE` (`0x0C20_0004`). PLIC returns `id` and clears `ip[id-1] = 0` (`irq_external` drops if no other source is pending).
5. **Service**: Firmware handles and clears the interrupt cause at the peripheral itself. While `ia[id-1] == 1`, the gateway ignores the source line so it cannot re-pend mid-ISR.
6. **Complete**: Firmware writes `id` back to `CLAIM/COMPLETE` (`0x0C20_0004`), clearing `ia[id-1] = 0` so future interrupts from `id` can be accepted.

---

## 4. Verification Plan & Test Suite

| Test ID | Mode | What It Verifies for PLIC | Location |
|---|---|---|---|
| `plic_vip` | `nocore` | **Dedicated 6-phase PLIC verification**:<br>1. Reset defaults, `PRIO0` RAZ/WI, empty claim returns `0`.<br>2. `prio = 0` masking (`ip=1`, `irq_external=0`, claim=`0`).<br>3. **Full 4×4 Priority × Threshold sweep** (`prio 0..3` × `thr 0..3`), including `thr = 3` (`MAX_PRIO`) which reproduces the `rv_plic_target` overflow bug.<br>4. 3-source simultaneous arbitration & lowest-ID tie-breaking (`GPIO(4, p=3) → Timer(5, p=3) → SPI2(2, p=1) → 0`).<br>5. Gateway `ia` suppression while level-high UART IRQ remains asserted, wrong/OOB complete IDs (`2`, `15`) ignored, and immediate re-pend upon `complete(1)` while still high.<br>6. RO `PENDING` write error + unmapped offset R/W errors.<br>+ Functional coverage (`cg_plic_prio_thr`, `cg_plic_cc`). | `verif/vip_verif/tests/soc_plic_test.sv` (`sentinel_soc_vip_plic_test`) |
| `irq` | `nocore` | All 6 connected sources (`1,2,3,4,5,8`) end-to-end: enable masking, `thr=1` vs `prio=1`, claim/complete, and 2-source priority/tie-break. | `verif/vip_verif/tests/soc_irq_test.sv` |
| `regs` | `nocore` | Reset values and RW/RO bit-bashing on `PRIO0..12`, `PENDING`, `ENABLE`, `THRESHOLD`, `CC`. | `verif/vip_verif/tests/soc_reg_test.sv` |
| `bytes` | `nocore` | Confirms `plic_regmap` ignores `wstrb`. | `verif/vip_verif/tests/soc_bytes_test.sv` |
| `memmap` | `nocore` | Address decode for `0x0C00_0000`, unmapped offset (`0x0C00_0100`), and past-4MB error. | `verif/vip_verif/tests/soc_memmap_test.sv` |
| `backpressure_rst` / `obi_stall_rst` | `nocore` / `tb` | Back-to-back slave switching and clean `sys_rst_n` reset recovery. | `verif/vip_verif/tests/soc_backpressure_test.sv` |

### How to Run & View Coverage
```csh
source /home/install/imc_cshrc
rm -rf cov_work/g6 cov_work/g6_merged
bash -c "COV=1 bash verif/vip_verif/regress.sh plic_vip irq regs bytes memmap"
bash verif/vip_verif/gen_cov.sh u_plic
```

---

## 5. RTL Bug Found & Fixed (`rv_plic_target.sv`)

### Bug: `threshold = MAX_PRIO` (`3`) Overflows `max_prio` to `0` and Unmasks All Interrupts
* **Location:** `rtl/Interrupts/plic/rv_plic_target.sv` lines 48–62.
* **Root Cause:** `max_prio` was declared as `logic [PRIOW-1:0]` (2 bits when `MAX_PRIO = 3`) and initialized to `max_prio = threshold + 1'b1`. When `threshold = 2'b11` (`3`, intended to mask all interrupts), `2'b11 + 1'b1` wrapped to `2'b00` (`0`), causing `prio[i] >= max_prio` (`prio[i] >= 0`) to evaluate **true for every enabled pending source — including `prio == 0`**.
* **Why previous tests missed it:** `irq` (`soc_irq_test.sv`) only tested `prio = 1` vs `threshold = 1`, never `threshold = MAX_PRIO` (`3`) or `prio = 0`.
* **Fix:** Widened `max_prio` to `logic [PRIOW:0]` and zero-extended comparisons (`max_prio = {1'b0, threshold} + 1'b1`, `{1'b0, prio[i]} >= max_prio`), so `threshold = 3` yields `max_prio = 3'd4`, which no 2-bit `prio[i]` can satisfy.
* **Verification:** Reproduced first with `plic_vip` Phase 3 failing on `thr = 3`, then re-verified with the fix applied.

---

## 6. Known Upstream IP Limitations & Waived Coverage Holes

1. **Edge-triggered gateway path unreachable (`le_i = 12'h0`)**: `final_soc_top.sv` hardwires all 12 sources to level-triggered (`le_i = 12'h0`), making `src[i] & ~src_d[i]` in `rv_plic_gateway` dead at the SoC level → *IMC waiver*.
2. **6 unused sources tied low**: Sources `6` (BUF), `7` (SHA), and `9..12` are tied `0` in `final_soc_top.sv`, so their `src`/`ip`/`ia`/`claim`/`complete` bits cannot toggle → *IMC waiver*.
3. **Minor lint nits (non-breaking)**: `ip_re_o` lacks a default `'0` assignment in `plic_regmap.sv` (unconnected in `plic_top.sv`), and `plic_top.sv` line 56 does not bounds-check `complete_id[i] <= N_SOURCE` (out-of-bounds writes to `complete[11:0]` are ignored).

---

## 7. Coverage Report Summary (Merged: `plic_vip` + `irq` + `regs` + `bytes` + `memmap`)

| Instance | Block | Expression | FSM | Toggle | Notes |
|---|---|---|---|---|---|
| `u_plic.i_rv_plic_gateway` | **100.00%** (12/12) | n/a | n/a | **43.88%** (43/98) | 98 = 8 signals x 12 sources + `clk_i` + `rst_ni`. Structurally dead: `le[11:0]` (tied 0), 6 tied-low sources x `src/src_d/set/ip/ia/claim`, `rst_ni`. The `complete[i]` bits of the unused sources ARE software-reachable (write that ID to CLAIM/COMPLETE); `plic_vip` Phase 5 now sweeps all 16 complete IDs to hit them. |
| `u_plic.gen_target[0].i_target` | **100.00%** | **100.00%** | n/a | **78.79%** (26/33) | Missed bits are tied-low `ip` bits and `rst_ni`; not yet itemised from the IMC detail report. |
| `u_plic` (`plic_top`), `i_plic_regs` (`plic_regs`) | not in report | not in report | n/a | not in report | **Open item**: `gen_cov.sh u_plic` printed only the gateway and target rows. Re-check `final_soc_top.u_plic.i_plic_regs` before sign-off. |

### Functional Coverage
* **PLIC covergroups** (`soc_plic_test.sv`: `cg_plic_prio_thr`, `cg_plic_cc`): the `plic_vip` log prints `Functional coverage: ...`. Value not yet confirmed from a log.
* **SoC functional coverage** (`verif/cov/soc_func_cov.sv`): `R_PLIC` R/W, `E_BAD_OFFSET`, each connected source line raised and ID claimed.
