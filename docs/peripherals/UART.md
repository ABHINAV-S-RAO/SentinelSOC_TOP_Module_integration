# UART Peripheral (`apb_uart`) — Architecture, Usage & Verification

**Accountable:** Vibhu  
**Module:** `apb_uart_sv` (`rtl/peripheral/apb_uart/`)  
**Base Address:** `0x1050_3000` (4 KB APB window)  
**PLIC Interrupt Source:** ID `1` (`irq_uart`)  
**Clock / Reset Domain:** `clk_i` (50 MHz) / `rst_periph_n` (active-low)  

---

## 1. Overview & Architecture

SentinelSOC integrates the open-source PULP 16550-style `apb_uart` peripheral inside `final_soc_top.sv`. It provides full-duplex asynchronous serial communication over an AMBA APB slave interface with internal 16-byte TX and RX FIFOs and a prioritized interrupt controller.

```text
                       ┌───────────────────────────────────────────────────────┐
  OBI → APB Bridge ───►│                     apb_uart_sv                       │
  PADDR/PWDATA/PWRITE  │  Register File (DLL/DLM, IER, FCR, LCR, LSR, IIR)     │
  PSEL/PENABLE         │                                                       │
  PRDATA/PREADY/PSLVERR│  ┌──────────────┐   tx_data/valid/ready  ┌─────────┐  │
                       │  │ TX FIFO (16B)│───────────────────────►│ uart_tx │──┼─► uart_tx_o
                       │  │  8-bit wide  │                        └─────────┘  │
                       │  └──────────────┘                                     │
                       │         │ tx_elements                                 │
                       │         ▼                                             │
                       │  ┌────────────────┐                      ┌─────────┐  │
                       │  │ uart_interrupt │◄─────────────────────┤ uart_rx │◄─┼── uart_rx_i
                       │  │  (IIR, prio)   │   ┌──────────────┐   └─────────┘  │
                       │  └───────┬────────┘◄──│ RX FIFO (16B)│◄── rx_data/val │
                       │          │            │  9-bit wide  │                │
                       └──────────┼────────────┴──────────────┴────────────────┘
                                  ▼
                               event_o  ──► irq_uart (PLIC Source 1)
```

### Submodules (`rtl/peripheral/apb_uart/`)
| File | Module | Role |
|---|---|---|
| `apb_uart.sv` | `apb_uart_sv` | Top-level wrapper, APB slave interface (`PREADY=1`, `PSLVERR=0`), 16550 register file, FIFO/IRQ glue. |
| `io_generic_fifo.sv` | `io_generic_fifo` | 16-entry circular buffer instantiated twice: TX FIFO (8-bit wide) and RX FIFO (9-bit wide: `{parity_error, rx_data}`). |
| `uart_tx.sv` | `uart_tx` | Serial transmitter FSM (`IDLE`, `START_BIT`, `DATA`, `PARITY`, `STOP_BIT_FIRST`, `STOP_BIT_LAST`). |
| `uart_rx.sv` | `uart_rx` | Serial receiver with 3-FF input synchronizer, half-bit start alignment, FSM (`IDLE`, `START_BIT`, `DATA`, `SAVE_DATA`, `PARITY`, `STOP_BIT`). |
| `uart_interrupt.sv` | `uart_interrupt` | Interrupt priority encoder, RX FIFO trigger comparator (1/4/8/14 bytes), `IIR` latch, and clear-on-read acknowledge logic. |

### SoC Integration Notes (`rtl/soc/final_soc_top.sv`)
* `apb_uart_sv` decodes registers on `PADDR[2:0]`, while Ibex issues word-aligned 32-bit addresses. `final_soc_top` passes `.PADDR({2'b00, apb_req_struct.paddr[11:2]})`, placing register `n` at **byte offset `+4*n`** from `0x1050_3000`.
* `PREADY` is permanently `1'b1` (zero wait states) and `PSLVERR` is permanently `1'b0`.

---

## 2. Features & Specifications

* **Data widths**: 5, 6, 7, or 8 bits (`LCR[1:0]`).
* **Stop bits**: 1 or 2 stop bits on TX (`LCR[2]`); RX always expects 1 stop bit.
* **Parity**: Optional even parity (`LCR[3]`).
* **Buffering**: 16-byte TX FIFO and 16-byte RX FIFO, independently flushable via `FCR`.
* **Baud rate generator**: No 16× oversampling — **1 bit period = `{DLM, DLL} + 1` system clock cycles**.
  $$\text{Divisor} = \frac{f_{\text{clk}}}{\text{Baud Rate}} - 1$$
  * Example at 50 MHz:
    * 9600 baud → `50_000_000 / 9600 - 1 = 5207` (`0x1457` → `DLM = 0x14`, `DLL = 0x57`)
    * 115200 baud → `50_000_000 / 115200 - 1 = 433` (`0x01B1` → `DLM = 0x01`, `DLL = 0xB1`)
    * Fast sim rate → `DLL = 15`, `DLM = 0` (`16` clocks/bit, matching BootROM `UART_DIV`)

---

## 3. Register Map (Base: `0x1050_3000`)

| Offset | `PADDR[2:0]` | DLAB (`LCR[7]`) | Name | Access | Reset | Bitfields / Description |
|---|---|---|---|---|---|---|
| `+0x00` | `0` | `0` | **RBR** | R | — | `[7:0]` Pops oldest byte from RX FIFO. Clears RDA interrupt (`4'b1000`). |
| `+0x00` | `0` | `0` | **THR** | W | — | `[7:0]` Pushes byte into TX FIFO. |
| `+0x00` | `0` | `1` | **DLL** | RW | `0x00` | `[7:0]` Baud divisor low byte (`cfg_div_i[7:0]`). |
| `+0x04` | `1` | `0` | **IER** | RW | `0x00` | `[0]` RDA enable, `[1]` THRE enable, `[2]` RLS error enable. |
| `+0x04` | `1` | `1` | **DLM** | RW | `0x00` | `[7:0]` Baud divisor high byte (`cfg_div_i[15:8]`). |
| `+0x08` | `2` | Any | **IIR** | R | `0xC1` | `[7:6]` `2'b11` (FIFO mode), `[3:0]` `IIR_o` (`0001` none, `0100` THRE, `1000` RDA, `1100` RLS). Clears THRE interrupt (`4'b0100`). |
| `+0x08` | `2` | Any | **FCR** | W | `0x00` | `[1]` Clear RX FIFO (self-clearing), `[2]` Clear TX FIFO (self-clearing), `[7:6]` RX trigger level (`00`=1, `01`=4, `10`=8, `11`=14). |
| `+0x0C` | `3` | Any | **LCR** | RW | `0x00` | `[1:0]` Data bits (`00`=5, `01`=6, `10`=7, `11`=8), `[2]` Stop bits (`0`=1, `1`=2), `[3]` Parity enable, `[7]` DLAB. |
| `+0x10` | `4` | Any | **MCR** | — | `0x00` | Unused 16550 placeholder. |
| `+0x14` | `5` | Any | **LSR** | R | `0x60` | `[0]` RX Data Ready (`fifo_rx_valid`), `[2]` Parity Error, `[5]` TX FIFO Empty, `[6]` TX Empty & Idle. Clears RLS interrupt (`4'b1100`). |
| `+0x18` | `6` | Any | **MSR** | — | `0x00` | Unused 16550 placeholder. |
| `+0x1C` | `7` | Any | **SCR** | — | `0x00` | Unused 16550 placeholder. |

---

## 4. Programming & Initialization Guide

### Step 1: Initialize UART (8N1, chosen baud rate)
1. Set `DLAB = 1` and frame format in `LCR` (`+0x0C`): write `0x83` (8 data bits, 1 stop bit, no parity, `DLAB=1`).
2. Write `DLL` (`+0x00`) with `divisor[7:0]` and `DLM` (`+0x04`) with `divisor[15:8]`.
3. Lock divisor (`DLAB = 0`) in `LCR` (`+0x0C`): write `0x03`.
4. Flush FIFOs and set RX trigger level in `FCR` (`+0x08`): e.g. write `0x06` (clear TX & RX FIFOs, trigger = 1 byte).
5. Configure `IER` (`+0x04`): `0x00` for polled I/O, `0x01` for RX RDA interrupt, `0x02` for TX empty interrupt.

### Step 2: Polled Transmit (TX)
1. Poll `LSR` (`+0x14`) until `LSR[5] == 1` (TX FIFO empty) — or push up to 16 bytes in a burst.
2. Write byte to `THR` (`+0x00`).

### Step 3: Polled Receive (RX)
1. Poll `LSR` (`+0x14`) until `LSR[0] == 1` (Data Ready).
2. Read byte from `RBR` (`+0x00`).

### Step 4: Interrupt-Driven Flow
`uart_interrupt` asserts `event_o = ~iir_q[0]` into PLIC Source 1 with strict priority:
1. **RLS (`4'b1100`)** — `IER[2] & error_i` → cleared by reading `LSR` *(see Known Limitations below)*.
2. **RDA (`4'b1000`)** — `IER[0] & (trigger_level_reached | LSR[0])` → cleared by draining RX FIFO via `RBR`.
3. **THRE (`4'b0100`)** — `IER[1] & (tx_elements == 0)` → cleared by reading `IIR` (after masking `IER[1]` or refilling TX FIFO).

> **1-cycle clear note**: On the cycle `RBR` pops the *last* byte, `fifo_rx_valid` is still `1` prior to the clock edge, so `iir_q` remains latched until the next `RBR` read (or `IER[0]` mask).

---

## 5. Verification Plan & Test Suite

UART is verified at the SoC level (`final_soc_top`) in `verif/vip_verif/` (G6 regression, `tests.list`):

| Test ID | Mode | What It Verifies for UART | Location |
|---|---|---|---|
| `uart_vip` | `nocore` | **Phase 1 (TX + mBits UART AVIP)**: Configures 9600 baud 8N1 (`DLL=0x57, DLM=0x14`), burst-writes 17 bytes (`"Hello mBits VIP!"` + `0xAA`) to fill all 16 TX FIFO entries (`full=1`) + 1 overflow write (`0xFF`) + `0x55`, then transmits `0x01` with `LCR=0x0F` (even parity + 2 stop bits), all verified bit-by-bit by `UartRxMonitorBfm`, `UartRxAssertions`, and `UartScoreboard`.<br>**Phase 2 (RX + Format + FIFO + IRQ)**: Switches to fast baud (`DLL=15`, 16 clks/bit), drives `uart_rx_i` via `fw_if.uart_rx_drive`: 8N1 patterns (`0x55/AA/00/FF/A5`), 5/6/7/8-bit data width sweep, valid & invalid even parity, RX FIFO trigger levels (1/4/8/14), 16-byte FIFO full + 17th-byte `SAVE_DATA` backpressure + pointer wraparound, `FCR[1]` RX clear, spurious RDA regression check, RDA assert/clear, and THRE (`IER[1]`) assert + `IIR` clear. | `verif/vip_verif/sentinel_soc_vip_uvm_pkg.sv` (`sentinel_soc_vip_uart_test`) |
| `regs` | `nocore` | Reset values, RW/RO/WO bit-bashing (`FFFF/0000/A5A5/5A5A`), DLAB aliasing, `LSR.TEMT` check, and **100% functional coverage** on `cg_uart_lcr`, `cg_uart_ier`, `cg_uart_fcr`, `cg_uart_div`. | `verif/vip_verif/tests/soc_reg_test.sv`, `soc_reg_cov.sv` |
| `irq` | `nocore` | End-to-end PLIC Source 1 (`irq_uart`) enable masking, priority, threshold masking, claim/complete, and peripheral quiesce via `IER[1]` + `IIR`. | `verif/vip_verif/tests/soc_irq_test.sv` |
| `memmap` | `nocore` | Address decode routing to `0x1050_3000` and surrounding APB holes. | `verif/vip_verif/tests/soc_memmap_test.sv` |
| `fw_smoke` / `full_soc` | `fw` / `tb` | Real Ibex CPU executing BootROM and signed firmware printing console output over UART TX. | `software/tests/g6/g6_smoke.S`, `verif/soc/full_soc_tb.sv` |

### How to Run & View Coverage
```csh
source /home/install/imc_cshrc
bash -c "COV=1 bash verif/vip_verif/regress.sh uart_vip regs irq"
bash verif/vip_verif/gen_cov.sh u_apb_uart
```
See [COVERAGE_WORKFLOW.md](../COVERAGE_WORKFLOW.md) for pulling `cov_report.txt` and hosting the IMC HTML report locally on your laptop (`pull_cov`).

---

## 6. RTL Bug Found & Fixed

### Bug: Spurious RX Interrupt (`RDA_i` wired to TX FIFO Empty)
* **Location**: `rtl/peripheral/apb_uart/apb_uart.sv` line 176.
* **Root Cause**: `uart_interrupt_i.RDA_i` (Receiver Data Available) was wired to `regs_n[LSR][5]` (**TX FIFO empty**) instead of `regs_n[LSR][0]` (**RX FIFO valid**).
* **Symptom**: Whenever software enabled RX interrupts (`IER[0] = 1`) with an empty TX FIFO, `uart_interrupt` immediately latched `IIR = 4'b1000` and asserted `irq_uart = 1` even with **0 bytes in the RX FIFO**, and reading `RBR` could not clear it.
* **Why previous tests missed it**: `irq` only tested THRE (`IER[1]`), `regs` swept `IER` without checking `IIR`/`irq_uart`, and `uart_vip`/firmware left `IER = 0`.
* **Fix**: Changed `.RDA_i(regs_n[LSR][5])` → `.RDA_i(regs_n[LSR][0])` in `rtl/peripheral/apb_uart/apb_uart.sv`.
* **Verification**: Reproduced first with `UART_IRQ_BUG` (`UVM_ERROR` on Step 7 of `uart_vip`), then verified passing after applying the 1-line RTL fix.

---

## 7. Known Upstream PULP IP Limitations & Waived Coverage Holes

Because `apb_uart` is pre-verified open-source IP, the following minor upstream quirks are **waived** rather than modified in RTL:

1. **Parity error flag (`LSR[2]`) & RLS interrupt (`IIR = 4'b1100`) unreachable**:
   * `apb_uart.sv` hardwires `.err_clr_i(1'b1)` into `uart_rx_i`, forcing `err_o <= 1'b0` every clock (and `SAVE_DATA` pushes to the RX FIFO before entering `PARITY`).
   * *IMC waiver*: `err_o <= 1'b1` in `uart_rx`, `IER_i[2] & error_i` (line 73–74) in `uart_interrupt`, and `LSR[2]` toggle.
2. **Hardwired constants (`CTI_i = 1'b0`, `cfg_en_i = 1'b1`)**:
   * Character Timeout Interrupt is unimplemented (`CTI_i` tied `0`), and `uart_rx`/`uart_tx` are always enabled (`cfg_en_i` tied `1`).
   * *IMC waiver*: `CTI_i` branch (line 79–80) in `uart_interrupt`, and `else` branches of `if (cfg_en_i)` in `uart_rx` / `uart_tx`.
3. **Even parity only & no framing-error check**:
   * `LCR[4]` (odd/even parity select) is not connected to `uart_rx`/`uart_tx` (both compute even parity only). `uart_rx` does not check that the stop bit is `1` (`LSR[3]` unused).

---

## 8. Coverage Report Summary (Final Post-Fix Merged: `uart_vip` + `regs` + `irq`)

| Instance | Block | Expression | FSM | Toggle | Status |
|---|---|---|---|---|---|
| `u_apb_uart` (`apb_uart_sv`) | **100.00%** (28/28) | **100.00%** (8/8) | n/a | 74.52% (117/157) | **100% reachable** |
| `uart_rx_i` (`uart_rx`) | **91.55%** (65/71) | **100.00%** (6/6) | **100.00%** (13/13) | 80.68% (71/88) | **100% reachable** (6 missed are dead `cfg_en_i=1`/`err_clr_i=1`/2-bit default) |
| `uart_tx_i` (`uart_tx`) | **96.23%** (51/53) | n/a | **100.00%** (14/14) | **92.59%** (75/81) | **100% reachable** (2 missed are dead `cfg_en_i=1`) |
| `uart_rx_fifo_i` | **100.00%** (29/29) | **94.74%** (18/19) | n/a | **93.18%** (41/44) | **Complete** (1 missed expr: simultaneous push+pop) |
| `uart_tx_fifo_i` | **100.00%** (29/29) | **94.74%** (18/19) | n/a | **97.62%** (41/42) | **Complete** (1 missed expr: simultaneous push+pop) |
| `uart_interrupt_i` | **93.10%** (27/29) | **100.00%** (3/3) | n/a | 78.95% (30/38) | **100% reachable** (2 missed are dead `error_i=0` & `CTI_i=0`) |

*(Baseline before this work: `uart_rx` was at **15.38%** average grade.)*

### Functional Coverage
* **Register/Mode Covergroups** (`verif/vip_verif/tests/soc_reg_cov.sv` — `cg_uart_lcr`, `cg_uart_ier`, `cg_uart_fcr`, `cg_uart_div`): **100%** (in `regs`).
* **SoC Functional Coverage** (`verif/cov/soc_func_cov.sv`): Covers `R_UART` region accesses and `irq_uart` assertion.
