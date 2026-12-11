# SPI & QSPI Peripherals (`apb_spi_master`) — Architecture, Usage & Verification

**Accountable:** Vibhu  
**Module:** `apb_spi_master` (`rtl/peripheral/apb_spi_master/`)  
**Instances in `final_soc_top.sv`:**
* **QSPI (`u_apb_qspi`)**: Base `0x1050_0000`, Clock `clk_qspi_w` (gated by `clk_qspi_en_w`), PLIC Source `3` (`irq_qspi`)
* **SPI2 (`u_apb_spi`)**: Base `0x1050_2000`, Clock `clk_i` (50 MHz), PLIC Source `2` (`irq_spi2`)  
**Reset Domain:** `rst_periph_n` (active-low)  

---

## 1. Overview & Architecture

SentinelSOC instantiates two copies of the open-source PULP `apb_spi_master` IP:
* **`u_apb_qspi`** wires all 4 data lanes (`spi_sdo_o[3:0]`, `spi_sdi_i[3:0]`), `spi_mode_o[1:0]`, and 4 chip selects (`spi_csn_o[3:0]`) for external QSPI/SPI NOR boot flash.
* **`u_apb_spi` (SPI2)** is wired as a general-purpose single-lane SPI master: `spi_sdo0` → `spi2_sdo_o` (MOSI), **`spi_sdi1` ← `spi2_sdi_i` (MISO)**, and `spi2_csn_o[3:0]` (`sdi0/2/3 = 0`, `sdo1..3` & `spi_mode` unused).

```text
                       ┌───────────────────────────────────────────────────────────┐
  OBI → APB Bridge ───►│                      apb_spi_master                       │
  PADDR[11:0]/PWDATA   │  ┌───────────────────┐     ┌───────────────────────────┐  │
  PWRITE/PSEL/PENABLE  │  │ spi_master_apb_if │     │ TX/RX IRQ FSMs (top)      │──┼─► events_o[0] (PLIC)
  PRDATA/PREADY=1      │  │   (u_axiregs)     │     │ th_tx/rx, cnt_tx/rx       │  │   events_o[1] (eot)
                       │  └───────┬───────────┘     └───────────────────────────┘  │
                       │          │ 32-bit words                                   │
                       │  ┌───────▼────────┐   ┌───────────────────────────────┐   │
                       │  │ u_txfifo (10×32)├──►│     spi_master_controller     │──┼─► spi_clk, spi_csn0..3
                       │  └────────────────┘   │         (u_spictrl)           │──┼─► spi_mode[1:0]
                       │  ┌────────────────┐   │  ┌──────────┐  ┌───────────┐  │──┼─► spi_sdo0..3
                       │  │ u_rxfifo (10×32)│◄──┤  │ u_clkgen │  │ u_txreg / │  │◄─┼── spi_sdi0..3
                       │  └────────────────┘   │  └──────────┘  │ u_rxreg   │  │   │
                       └───────────────────────┴────────────────┴───────────┴──┴───┘
```

### Submodules (`rtl/peripheral/apb_spi_master/`)
| File | Module | Role |
|---|---|---|
| `apb_spi_master.sv` | `apb_spi_master` | Top wrapper + TX/RX 3-state interrupt FSMs (`INT_*_ACTIVE`, `GEN_INT_*`, `INT_*_INACTIVE`). |
| `spi_master_apb_if.sv` | `spi_master_apb_if` | APB slave (`PREADY=1`, `PSLVERR=0`, decodes `PADDR[5:2]`), register file, 1-cycle triggers. |
| `spi_master_fifo.sv` | `spi_master_fifo` | 10-deep × 32-bit circular FIFO (`BUFFER_DEPTH=10`), instantiated for `u_txfifo` and `u_rxfifo`, cleared by `spi_swrst`. |
| `spi_master_controller.sv` | `spi_master_controller` | Transaction FSM (`IDLE → CMD → ADDR → DUMMY → DATA_TX / DATA_RX → WAIT_EDGE → IDLE`), CS & `spi_mode` control. |
| `spi_master_clkgen.sv` | `spi_master_clkgen` | Generates `spi_clk`, `spi_rise`, `spi_fall` from `CLKDIV[7:0]` (CPOL=0, CPHA=0). |
| `spi_master_tx.sv` | `spi_master_tx` | 32-bit MSB-first TX shifter (1-lane `sdo0` or 4-lane quad `sdo3..0`, shifts on `spi_fall`). |
| `spi_master_rx.sv` | `spi_master_rx` | 32-bit MSB-first RX shifter (1-lane `sdi1` or 4-lane quad `sdi3..0`, samples on `spi_rise`). |

---

## 2. Features & Specifications

* **SPI Mode**: Mode 0 (`CPOL=0`, `CPHA=0`), MSB-first.
* **Lane Modes**: Standard 1-lane (`spi_rd`/`spi_wr`, `spi_mode = 2'b00`) and Quad 4-lane (`spi_qrd`/`spi_qwr`, `spi_mode = 2'b01` TX / `2'b10` RX).
  * *Note*: BootROM / `full_soc` currently uses Standard 1-lane SPI read (`0x03`) on `u_apb_qspi`; Quad modes are supported in hardware and verified in `spi_vip`.
* **Phases**: Configurable `CMD` (0–63 bits), `ADDR` (0–63 bits), `DUMMY` (0–65535 cycles), and half-duplex `DATA_TX` or `DATA_RX` (0–65535 bits).
* **Clock Divider**: `spi_clk` toggles every `CLKDIV + 1` input clocks → $f_{\text{spi}} = \frac{f_{\text{HCLK}}}{2 \cdot (\text{CLKDIV} + 1)}$.
* **Buffering**: 10-word × 32-bit TX FIFO and 10-word × 32-bit RX FIFO.
* **Chip Selects**: 4 active-low outputs (`spi_csn0..3`), selected via `STATUS[11:8]` (`csreg`).

---

## 3. Register Map (`0x1050_0000` QSPI / `0x1050_2000` SPI2)

| Offset | `PADDR[5:2]` | Name | Access | Reset | Bitfields / Description |
|---|---|---|---|---|---|
| `+0x00` | `0x0` | **STATUS / CTRL** | RW | `0x0000_0001` | **Write (1-cycle triggers)**: `[0]` std RD, `[1]` std WR, `[2]` quad RD, `[3]` quad WR, `[4]` `swrst` (clears FIFOs), `[11:8]` `csreg` (must be non-zero to assert CS!).<br>**Read**: `[6:0]` controller status (`[0]`=IDLE), `[20:16]` RX FIFO count, `[28:24]` TX FIFO count. |
| `+0x04` | `0x1` | **CLKDIV** | RW | `0x00` | `[7:0]` Clock divider (`spi_clk` half-period = `CLKDIV + 1` clocks). |
| `+0x08` | `0x2` | **SPICMD** | RW | `0x0000_0000` | `[31:0]` Command word (MSB-aligned, e.g. 8-bit `0x03` → `0x0300_0000`). |
| `+0x0C` | `0x3` | **SPIADR** | RW | `0x0000_0000` | `[31:0]` Address word (MSB-aligned). |
| `+0x10` | `0x4` | **SPILEN** | RW | `0x0000_0000` | `[5:0]` `cmd_len`, `[13:8]` `addr_len`, `[31:16]` `data_len` (all in bits). |
| `+0x14` | `0x5` | **SPIDUM** | RW | `0x0000_0000` | `[15:0]` `dummy_rd` cycles, `[31:16]` `dummy_wr` cycles. |
| `+0x18` | `0x6` | **TXFIFO** | W | — | `[31:0]` Pushes one 32-bit word into TX FIFO. |
| `+0x20` | `0x8` | **RXFIFO** | R | — | `[31:0]` Pops one 32-bit word from RX FIFO. |
| `+0x24` | `0x9` | **INTCFG** | RW | `0x0000_0000` | `[4:0]` `th_tx`, `[12:8]` `th_rx`, `[20:16]` `cnt_tx`, `[28:24]` `cnt_rx`, `[30]` `cnt_en`, `[31]` `int_en`. |
| `+0x28` | `0xA` | **INTSTA** | R | `0x0000_0000` | Read re-arms TX/RX IRQ FSMs when `cnt_en = 0` (always reads `0`). |

---

## 4. Programming & Initialization Guide

### Standard / Quad Write (`TX`)
1. Write `CLKDIV` (`+0x04`) with desired divider (e.g. `1` or `8`).
2. Write `SPICMD` (`+0x08`) and `SPIADR` (`+0x0C`) MSB-aligned (if used).
3. Write `SPILEN` (`+0x10`) = `{data_len, 2'b00, addr_len, 2'b00, cmd_len}` and `SPIDUM` (`+0x14`) if dummy cycles are needed.
4. Push 32-bit payload words to `TXFIFO` (`+0x18`).
5. Trigger transfer in `STATUS` (`+0x00`): e.g. `0x0102` (CS0 + `spi_wr`) or `0x0108` (CS0 + `spi_qwr`).
6. Poll `STATUS[0] == 1` (`IDLE`) for completion.

### Standard / Quad Read (`RX`)
1. Program `CLKDIV`, `SPICMD`, `SPIADR`, `SPILEN`, `SPIDUM`.
2. Trigger transfer in `STATUS` (`+0x00`): e.g. `0x0101` (CS0 + `spi_rd`) or `0x0104` (CS0 + `spi_qrd`).
3. Poll `STATUS[0] == 1` (or `STATUS[20:16] > 0`), then read 32-bit words from `RXFIFO` (`+0x20`).

### Interrupts
* `events_o[0]` pulses high for 1 clock when `int_en = 1` and either `elements_tx <= th_tx` (TX) or `elements_rx >= th_rx` (RX).
* Re-arming: if `cnt_en = 0`, read `INTSTA` (`+0x28`); if `cnt_en = 1`, the FSM automatically re-arms after `cnt_tx` / `cnt_rx` FIFO word transfers.

---

## 5. Verification Plan & Test Suite

| Test ID | Mode | What It Verifies for SPI / QSPI | Location |
|---|---|---|---|
| `spi_vip` | `nocore` | **Phase 1 (SPI2 + mBits SPI AVIP)**: Runs 8-bit CMD (`0xA5`) and 32-bit TX (`0xDEAD_BEEF`) on `u_apb_spi` CS0 against an active mBits `SpiEnv` slave responder, checked by `spi_vip_scoreboard`.<br>**Phase 2 (QSPI Data Integrity + Full QSPI/SPI2 Coverage)**:<br>• **Self-checking QSPI data integrity** against `qspi_flash_bfm` (preloaded `flash_mem`, `sdi1` MISO in STD mode, 4-lane `sdi3..0`/`sdo3..0` in Quad mode): verifies `RXFIFO` data on Standard Read (`0x03`), Fast Read with 4 dummy cycles (`0x0B`), and Quad Read with 4 dummy cycles (`0x6B`), plus verifies captured `CMD`/`ADDR`/TX payload words on `sdo0..3` for Standard Write (`0x02`) and Quad Write with 4 dummy cycles (`0x32`).<br>• **Full FSM/FIFO/IRQ sweep** on **both `u_apb_qspi` and `u_apb_spi`**: all reachable `spi_master_controller` paths, Quad RD/WR, CS0–CS3, 10-deep TX/RX FIFO full/overflow/backpressure (`WAIT_FIFO`/`WAIT_FIFO_DONE`)/TX underflow/`swrst` clear, and TX/RX IRQ FSMs (`cnt_en=0` and `cnt_en=1`). | `verif/vip_verif/sentinel_soc_vip_uvm_pkg.sv` (`sentinel_soc_vip_spi_test`), `verif/vip_verif/qspi_vip/qspi_flash_bfm.sv` |
| `regs` | `nocore` | Reset values, RW/RO/WO checks, TXFIFO status check, and **100% functional coverage** on `cg_spi_*` for both QSPI and SPI2. | `verif/vip_verif/tests/soc_reg_test.sv`, `soc_reg_cov.sv` |
| `irq` | `nocore` | End-to-end PLIC Source `2` (`irq_spi2`) and Source `3` (`irq_qspi`) masking, priority, threshold, claim/complete, and `INTSTA` re-arm. | `verif/vip_verif/tests/soc_irq_test.sv` |
| `full_soc` / `full_soc_big` | `tb` | Real Ibex BootROM reading signed firmware images over `u_apb_qspi` from `spi_flash_model`. | `verif/soc/full_soc_tb.sv` |

### How to Run & View Coverage
```csh
source /home/install/imc_cshrc
rm -rf cov_work/g6 cov_work/g6_merged
bash -c "COV=1 bash verif/vip_verif/regress.sh spi_vip regs irq full_soc"
bash verif/vip_verif/gen_cov.sh u_apb_qspi
bash verif/vip_verif/gen_cov.sh u_apb_spi
```
See [COVERAGE_WORKFLOW.md](../COVERAGE_WORKFLOW.md) for pulling `cov_report.txt` and hosting the IMC HTML report locally (`pull_cov`).

---

## 6. Known Upstream PULP IP Quirks & Waived Coverage Holes

No functional RTL bugs requiring edits were found in `apb_spi_master`. The following upstream PULP IP quirks are documented/waived:

1. **Unreachable `MODE` FSM state** (`spi_master_controller.sv` lines 94, 420–426): Defined in enum/case, never transitioned into → IMC waiver.
2. **`spi_swrst` (`STATUS[4]`) clears FIFOs only** (`spi_master_controller.sv` line 31): Does not reset `u_spictrl` mid-transfer.
3. **`INTSTA` (`+0x28`) always reads `0`** (`spi_master_apb_if.sv` lines 82, 185–212): Reading `+0x28` re-arms the IRQ FSMs but returns `32'h0` (use `STATUS` FIFO counts to identify cause).
4. **Silent TX FIFO overflow** (`apb_spi_master.sv` line 285): `PREADY = 1` always; writes past 10 words are dropped.
5. **Unreachable `else` in `DUMMY`** (`spi_master_controller.sv` lines 453–457): `DUMMY` is only entered when `spi_data_len != 0`.
6. **Unused `do_tx` & `events_o[1]` (`s_eot`)**: `do_tx` is never read; `events_o[1]` is unconnected at SoC top.

---

## 7. Coverage Report Summary (Merged: `spi_vip` + `regs` + `irq` + `full_soc`)

### `u_apb_qspi` (QSPI)
| Sub-Block | Baseline | Post-Enhancement (Block / Expr / FSM / Toggle) | Status |
|---|---|---|---|
| `u_apb_qspi` (IRQ FSMs) | Block 79.07%, Expr 70.00%, FSM 91.67% | **100.00%** (43/43) / **90.00%** (18/20) / **100.00%** (12/12) / **92.04%** | **Complete** |
| `u_axiregs` | Block 100.00%, Expr 100.00% | **100.00%** (23/23) / **100.00%** (4/4) / n/a / **93.54%** | **100%** |
| `u_txfifo` | Block 75.86%, Expr 63.16% | **100.00%** (29/29) / **94.74%** (18/19) / n/a / **96.67%** | **Complete** |
| `u_rxfifo` | Block 93.10%, Expr 73.68% | **100.00%** (29/29) / **94.74%** (18/19) / n/a / **96.67%** | **Complete** |
| `u_spictrl` | Block 49.37%, Expr 35.29%, FSM 35.71% | **97.47%** (77/79) / **100.00%** (17/17) / **92.86%** (26/28) / **91.56%** | **100% reachable** (2 missed are dead `MODE` & `DUMMY else`) |

### `u_apb_spi` (SPI2)
| Sub-Block | Post-Enhancement (Block / Expr / FSM / Toggle) | Status |
|---|---|---|
| `u_apb_spi` (IRQ FSMs) | **100.00%** (43/43) / **90.00%** (18/20) / **100.00%** (12/12) / 76.99% | **Complete** |
| `u_axiregs` | **100.00%** (23/23) / **100.00%** (4/4) / n/a / 83.71% | **100%** |
| `u_txfifo` | **100.00%** (29/29) / **94.74%** (18/19) / n/a / **96.67%** | **Complete** |
| `u_rxfifo` | **100.00%** (29/29) / **94.74%** (18/19) / n/a / 25.56% | **Complete** (MISO static in Phase 2) |
| `u_spictrl` | **97.47%** (77/79) / **100.00%** (17/17) / **92.86%** (26/28) / 79.69% | **100% reachable** (2 missed are dead `MODE` & `DUMMY else`) |
