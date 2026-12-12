# CLINT (`clint_obi`) — Architecture, Usage & Verification

**Accountable:** Vibhu  
**Module:** `clint_obi` (`rtl/Interrupts/clint.sv`)  
**Instance in `final_soc_top.sv`:** `u_clint`  
**Base Address:** `0x0200_0000` (64 KB OBI slave window, `0x0200_0000`–`0x0200_FFFF`, `SEL_CLINT` in `soc_addr_decode.sv`)  
**Interrupt Outputs (Direct to Ibex, bypassing PLIC):**
* `msip_o` → `irq_msoft` → `u_ibex_top.irq_software_i` (`mip.MSIP`, bit 3, `mcause = 0x8000_0003`)
* `mtip_o` → `irq_mtimer` → `u_ibex_top.irq_timer_i` (`mip.MTIP`, bit 7, `mcause = 0x8000_0007`)  
**Clock / Reset Domain:** `clk_i` (50 MHz) / `rst_periph_n` (active-low, Stage 4 peripheral reset)  

---

## 1. Overview & Architecture

The **Core-Local Interruptor (CLINT)** implements the standard RISC-V / SiFive machine-mode timer (`mtime`, `mtimecmp`) and software interrupt (`msip`) block for Hart 0. Unlike UART, SPI, QSPI, GPIO, and `apb_timer` — which sit behind the OBI-to-APB bridge and route their interrupts through the PLIC — `clint_obi` sits **directly on the OBI data bus** (`SEL_CLINT`) and drives Ibex's dedicated `irq_timer_i` and `irq_software_i` pins directly.

```text
                                ┌──────────────────────────────────────────────┐
  Ibex Data OBI                 │              clint_obi (u_clint)             │
       │                        │                                              │
       ▼                        │  OBI Slave (gnt_o=1, 1-cycle rvalid_o)       │
  soc_addr_decode               │  Decodes addr_i[15:0], honours be_i[3:0]     │
  (SEL_CLINT, 0x0200_0000/64KB) │                                              │
       ├───────────────────────►│  +0x0000  msip_q (1b) ───────────────────────┼──► msip_o ──► irq_msoft ──► Ibex irq_software_i
       │  req/gnt/rvalid        │                                              │
       │  addr/we/be/wdata      │  +0xBFF8  mtime_q[31:0]  (64b free-running   │
       │  rdata/err             │  +0xBFFC  mtime_q[63:32]  +1 every clk_i)    │
       │                        │                │                             │
       │                        │                ▼ (unsigned 64-bit >=)        │
       │                        │         mtime_q >= mtimecmp_q ───────────────┼──► mtip_o ──► irq_mtimer ──► Ibex irq_timer_i
       │                        │                ▲                             │
       │                        │  +0x4000  mtimecmp_q[31:0]                   │
       │                        │  +0x4004  mtimecmp_q[63:32]                  │
       │                        └──────────────────────────────────────────────┘
```

### Why Does CLINT Exist Alongside Ibex and `apb_timer`?

| Timer / Counter | Location | Interface | Generates Interrupt? | Role in SentinelSOC |
|---|---|---|---|---|
| **CLINT (`u_clint`)** | `rtl/Interrupts/clint.sv` | Direct OBI (`0x0200_0000`) | **Yes** — direct to Ibex `irq_timer_i` (`MTIP`) + `irq_software_i` (`MSIP`), bypasses PLIC | **Architectural RISC-V machine timer & software IRQ.** Per the RISC-V Privileged Spec, `mtime`/`mtimecmp` live *outside* the core as memory-mapped registers so they tick continuously even if the core is halted/sleeping (`WFI`) and provide a shared wall-clock timebase. |
| **Ibex `mcycle` / `mcycleh`** | `rtl/core/ibex_core/rtl/ibex_cs_registers.sv` | Core CSRs (`0xB00` / `0xB80`) | **No** | **Performance counter only.** Ibex does *not* have a built-in compare-match timer or `mtime` CSR; `mcycle` simply counts core clock cycles (and can be paused via `mcountinhibit`). |
| **APB Timer (`u_apb_timer`)** | `rtl/peripheral/apb_timer/` | APB (`0x1050_1000`) | **Yes** — PLIC Source `5` → Ibex `irq_external_i` (`MEIP`) | **General-purpose peripheral timers** (2× 32-bit timers with prescalers, overflow + compare interrupts) for application/driver timing routed through PLIC priority/masking. |

### SoC Integration Notes (`rtl/soc/final_soc_top.sv` & `soc_addr_decode.sv`)
* **Address decode**: `soc_addr_decode` matches `(data_addr_i & 32'hFFFF_0000) == 32'h0200_0000` when `CLINT_IMPL = 1'b1` (enabled in `final_soc_top.sv`). Data bus only — instruction fetches from `0x0200_0000` are rejected by the fetch decoder.
* **Privilege & DIFT policy**: CLINT is **not** privileged-gated in `soc_addr_decode` (accessible in M-mode, U-mode, debug, and recovery) and is treated as trusted/clean on the DIFT tag path (reads return tag `0`).
* **Reset**: Held in reset by `rst_periph_n` (Stage 4 of `soc_clk_rst_ctrl`, released on `sys_rst_n = rst_ni & ~ndmreset`), so a debugger `ndmreset` cleanly resets `msip`, `mtime`, and `mtimecmp`.

---

## 2. Features & Specifications

* **Bus protocol**: Native 32-bit OBI slave (`AW=32`, `DW=32`), zero-wait grant (`gnt_o = 1'b1`), fixed 1-cycle response latency (`rvalid_o`).
* **Byte enables**: Fully honours `be_i[3:0]` on `mtimecmp_q` and `mtime_q` writes via `apply_be()`; `msip_q` updates only when `be_i[0] == 1'b1`.
* **64-bit free-running timer**: `mtime_q` increments by `1` every `clk_i` cycle (20 ns tick at 50 MHz; wraps after ~11,700 years).
  * Writing `MTIME_LO` updates `mtime_q[31:0]` with `be_i` and holds `mtime_q[63:32]` steady for that cycle.
  * Writing `MTIME_HI` updates `mtime_q[63:32]` with `be_i` while `mtime_q[31:0]` continues incrementing by `1`.
* **Timer interrupt (`mtip_o`)**: Level-sensitive combinational unsigned comparison `mtime_q >= mtimecmp_q`. Resets `mtimecmp_q` to `64'hFFFF_FFFF_FFFF_FFFF` so the timer interrupt is **off by default** after reset.
* **Software interrupt (`msip_o`)**: 1-bit level-sensitive register (`msip_q`), upper 31 bits RAZ/WI.
* **Error response**: Any read or write to an unmapped offset within the 64 KB CLINT window (`addr_i[15:0]` not in `{0x0000, 0x4000, 0x4004, 0xBFF8, 0xBFFC}`) sets `err_o = 1'b1` and `rdata_o = 32'h0` without modifying any register.

---

## 3. Register Map (Base: `0x0200_0000`)

| Offset | Address | Name | Access | Reset | Bitfields / Description |
|---|---|---|---|---|---|
| `+0x0000` | `0x0200_0000` | **MSIP** | RW | `0x0000_0000` | `[0]` Machine Software Interrupt Pending (`msip_o` → `irq_software_i`). `[31:1]` RAZ/WI. Only written when `be_i[0] == 1`. |
| `+0x4000` | `0x0200_4000` | **MTIMECMP_LO** | RW | `0xFFFF_FFFF` | `[31:0]` Lower 32 bits of 64-bit unsigned `mtimecmp_q`. Honours `be_i[3:0]`. |
| `+0x4004` | `0x0200_4004` | **MTIMECMP_HI** | RW | `0xFFFF_FFFF` | `[31:0]` Upper 32 bits of 64-bit unsigned `mtimecmp_q`. Honours `be_i[3:0]`. |
| `+0xBFF8` | `0x0200_BFF8` | **MTIME_LO** | RW | `0x0000_0000` | `[31:0]` Lower 32 bits of 64-bit free-running `mtime_q` (increments +1/cycle). Honours `be_i[3:0]`. |
| `+0xBFFC` | `0x0200_BFFC` | **MTIME_HI** | RW | `0x0000_0000` | `[31:0]` Upper 32 bits of 64-bit free-running `mtime_q`. Honours `be_i[3:0]`. |
| *Other* | *Unmapped* | — | — | — | Returns `err_o = 1'b1`, `rdata_o = 32'h0`. |

---

## 4. Programming & Initialization Guide

### Reading 64-bit `mtime` Atomically on RV32
Because `mtime_lo` can roll over into `mtime_hi` between two 32-bit loads, firmware should use the standard RISC-V loop:
```c
uint64_t clint_read_mtime(void) {
    uint32_t hi1, lo, hi2;
    do {
        hi1 = *(volatile uint32_t *)0x0200BFFCu;
        lo  = *(volatile uint32_t *)0x0200BFF8u;
        hi2 = *(volatile uint32_t *)0x0200BFFCu;
    } while (hi1 != hi2);
    return ((uint64_t)hi1 << 32) | lo;
}
```

### Safely Updating 64-bit `mtimecmp` (Glitch-Free)
To prevent a transient spurious timer interrupt between writing the low and high words, always park `MTIMECMP_HI` at `0xFFFF_FFFF` first (per the RISC-V Privileged Spec):
```c
void clint_set_mtimecmp(uint64_t cmp) {
    *(volatile uint32_t *)0x02004004u = 0xFFFFFFFFu;          // 1. Park HI
    *(volatile uint32_t *)0x02004000u = (uint32_t)(cmp);      // 2. Write LO
    *(volatile uint32_t *)0x02004004u = (uint32_t)(cmp >> 32);// 3. Write HI
}
```

### Enabling & Handling CLINT Interrupts on Ibex
1. **Timer IRQ**: Program `mtimecmp` to `clint_read_mtime() + delta`, enable `mie.MTIE` (bit 7 of CSR `mie`), and enable `mstatus.MIE` (bit 3). In the trap handler (`mcause == 0x8000_0007`), clear `MTIP` by advancing `mtimecmp` past `mtime` (or parking `mtimecmp = 64'hFFFF_FFFF_FFFF_FFFF`).
2. **Software IRQ**: Enable `mie.MSIE` (bit 3 of CSR `mie`) and `mstatus.MIE`. Write `1` to `0x0200_0000` to trigger (`mcause == 0x8000_0003`); write `0` to `0x0200_0000` inside the handler to clear.

---

## 5. Verification Plan & Test Suite

CLINT is verified at the SoC level (`final_soc_top`) in `verif/vip_verif/` (G6 regression, `tests.list`):

| Test ID | Mode | What It Verifies for CLINT | Location |
|---|---|---|---|
| `clint_vip` | `nocore` | **Dedicated 7-phase CLINT verification**:<br>1. **Post-reset defaults**: `msip=0`, `mtimecmp=64'hFFFF_FFFF_FFFF_FFFF`, `mtime` ticking, IRQs low.<br>2. **`MSIP`**: upper 31-bit RAZ/WI, `be_i=4'b1110` preservation (for both `0` and `1`), single-byte `be_i=4'b0001` set/clear.<br>3. **Byte-enable & 64-bit toggle sweep**: all 8 byte-enable masks (`0001/0010/0100/1000/0011/1100/0110/0000`) across `MTIMECMP_LO`, `MTIMECMP_HI`, `MTIME_LO`, and `MTIME_HI` (verifying `MTIME_LO` keeps ticking on `MTIME_HI` write and `MTIME_HI` is preserved on `MTIME_LO` write), plus `AAAA/5555/FFFF/0000` 64-bit toggle patterns.<br>4. **64-bit unsigned comparison**: high-word dominance (`hi>`, `lo<` → `1` and `hi<`, `lo>` → `0`), unsigned MSB=1 (`0x8000_0000_0000_0010 >= 0x7FFF_FFFF_FFFF_FFFF`), glitch-free update & tick-across threshold, and clearing `mtip` via both `mtimecmp` advance and `mtime` rewind.<br>5. **32→64-bit carry & 64-bit rollover**: carry from `0x5_FFFF_FFE0` → `0x6_0000_00xx` and full wrap across `64'hFFFF_FFFF_FFFF_FFFF` → `0` (verifying 1-cycle `mtip` pulse at max).<br>6. **Independent `{msip, mtip}` 4-state matrix**: `(0,0)`, `(0,1)`, `(1,0)`, `(1,1)`.<br>7. **Unmapped offsets (R & W)**: verifies `err_o=1`, `rdata_o=0`, and non-corruption of `msip`/`mtimecmp`.<br>+ Functional coverage (`cg_clint_irq`, `cg_clint_access`). | `verif/vip_verif/tests/soc_clint_test.sv` (`sentinel_soc_vip_clint_test`) |
| `irq` | `nocore` | End-to-end `irq_mtimer` and `irq_msoft` assertion/clear observed at Ibex input pins (`irq_mon_if`). | `verif/vip_verif/tests/soc_irq_test.sv` |
| `regs` | `nocore` | Reset values, RW bit-bashing on `MSIP`/`MTIMECMP_LO/HI`, and `MTIME_LO/HI` write + counting check. | `verif/vip_verif/tests/soc_reg_test.sv` |
| `bytes` | `nocore` | Partial byte-enable writes on `MTIMECMP_LO` and `MSIP` lane-0 masking. | `verif/vip_verif/tests/soc_bytes_test.sv` |
| `memmap` | `nocore` | Address decode routing to `0x0200_0000`, unmapped offset error (`0x0200_0008`), and past-window error (`0x0201_0000`). | `verif/vip_verif/tests/soc_memmap_test.sv` |
| `backpressure_rst` / `obi_stall_rst` | `nocore` / `tb` | Back-to-back slave switching into/out of CLINT and clean `sys_rst_n` reset recovery. | `verif/vip_verif/tests/soc_backpressure_test.sv`, `backpressure_reset_tb.sv` |
| `full_soc` / `traps` | `tb` / `fw` | Real Ibex CPU taking machine timer/software traps from CLINT in vectored `mtvec` mode. | `verif/soc/full_soc_tb.sv`, `verif/vip_verif/images/g6_traps.*` |

### How to Run & View Coverage
```csh
source /home/install/imc_cshrc
rm -rf cov_work/g6 cov_work/g6_merged
bash -c "COV=1 bash verif/vip_verif/regress.sh clint_vip irq regs bytes memmap"
bash verif/vip_verif/gen_cov.sh u_clint
```
See [COVERAGE_WORKFLOW.md](../COVERAGE_WORKFLOW.md) for pulling `cov_report.txt` and hosting the IMC HTML report locally (`pull_cov`).

---

## 6. Implementation Details & Waived Coverage Holes

No functional RTL bugs were found in `rtl/Interrupts/clint.sv`. The following structural/design details are documented for IMC coverage sign-off:

1. **Constant `gnt_o = 1'b1` in `do_access = req_i & gnt_o`** (`clint.sv` lines 35, 38):
   * Because `clint_obi` is a zero-wait register peripheral, `gnt_o` is tied permanently high (`1'b1`).
   * *IMC waiver*: `gnt_o == 0` term in `req_i & gnt_o` expression coverage, and `gnt_o` toggle coverage.
2. **Upper address bits `addr_i[31:16]` constant at `u_clint`**:
   * `soc_addr_decode` only routes `0x0200_xxxx` transactions to `u_clint`, so `addr_i[31:16]` never toggles to arbitrary values inside `u_clint` (only between `0` when idle and `16'h0200` when selected).
   * *IMC waiver*: Unused `addr_i[31:16]` toggle bits.
3. **Writing `MTIME_HI` while `MTIME_LO == 32'hFFFF_FFFF`** (`clint.sv` lines 71–74):
   * On a `MTIME_HI` write, `mtime_q[63:32]` takes `apply_be(...)` and `mtime_q[31:0]` increments independently (`mtime_q[31:0] + 1'b1`), so a simultaneous low-word wrap does not override the newly written high word.
4. **No privilege gating**:
   * By SoC design (no PMP), CLINT is accessible from both M-mode and U-mode.

---

## 7. Coverage Report Summary (Final Merged: `clint_vip` + `irq` + `regs` + `bytes` + `memmap`)

| Instance | Block | Expression | FSM | Toggle | Status |
|---|---|---|---|---|---|
| `u_clint` (`clint_obi`) | **100.00%** (34/34) | **100.00%** (15/15) | n/a | **93.04%** (254/273) | **100% reachable** (19 missed toggles are fixed `addr_i[31:16]`, word-aligned `addr_i[1:0]`, and constant `gnt_o`) |

*(Baseline before `clint_vip`: `mtime_q[63:0]` toggle was **29.69%** (19/64), `err_o` was **0%**, and overall toggle was **79.81%**.)*

### Functional Coverage
* **CLINT Covergroups** (`verif/vip_verif/tests/soc_clint_test.sv` — `cg_clint_irq`, `cg_clint_access`): **100%** in `clint_vip`.
* **SoC Functional Coverage** (`verif/cov/soc_func_cov.sv`): Covers `R_CLINT` read/write accesses, `E_BAD_OFFSET` error response, `irq_i[6]` (`clint_timer`), and `irq_i[7]` (`clint_soft`).
