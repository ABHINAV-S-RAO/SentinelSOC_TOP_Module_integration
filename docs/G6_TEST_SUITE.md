# G6 Test Suite: Quick Guide

All commands run on the lab server (csh) from the **repo root**.

- **`verif/vip_verif/tests.list`**: every G6 test, one line each.
- **`verif/vip_verif/regress.sh`**: runs every line of the list and prints PASS/FAIL.
- To add a test: write the test file and add one line to the list.

---

## 1. Setup (once)

```
git clone --recursive <repo url>
cd SentinelSOC_TOP_Module_integration
git checkout main
source /home/install/imc_cshrc
which xrun imc
bash verif/vip_verif/regress.sh
```
`which` must show `XCELIUM2209` and `VMANAGER2209`. Add the `source` line to `~/.cshrc`.

---

## 2. Two ways to drive the chip

| | `nocore` | `fw` / `core` |
|---|---|---|
| Bus driven by | a UVM agent (no CPU) | the real Ibex running a signed assembly program |
| Good for | registers, bus access, random stress | interrupts, traps, peripherals from software, long runs |
| Speed | fast | ~485k cycles of secure boot first |
| Example | `verif/vip_verif/tests/soc_memmap_test.sv` | `software/tests/g6/g6_smoke.S` |

Both run in the same testbench, `verif/vip_verif/sentinel_soc_vip_uvm_top.sv`, around `final_soc_top`.

---

## 3. `tests.list`

```
# id              mode    target                              args      g6           owner
memmap            nocore  sentinel_soc_vip_memmap_test        -         6.7          abhinav
fw_smoke          fw      g6_smoke                            -         6.1          abhinav
full_soc_tamper   tb      verif/soc/files_full_soc.f          +TAMPER   6.9,6.10     abhinav
```

| mode | target | passes when |
|---|---|---|
| `fw` | firmware name (`software/tests/g6/<name>.S`) | firmware reports PASS |
| `core` | UVM class extending `soc_fw_base_test` (firmware + pin driving) | `UVM_ERROR : 0` |
| `nocore` | UVM class | `UVM_ERROR : 0` |
| `tb` | plain testbench filelist | log has `TEST PASSED` |

`args`: extra xrun options joined with commas (`+TAMPER,+FOO=1`), or `-`. Only add lines; only edit your own.

---

## 4. `regress.sh`

| Command | Does |
|---|---|
| `bash verif/vip_verif/regress.sh` | run all tests |
| `bash verif/vip_verif/regress.sh regs fw_smoke` | run only these ids |
| `bash -c "SEED=random bash verif/vip_verif/regress.sh"` | random seed for UVM tests |
| `bash -c "COV=1 bash verif/vip_verif/regress.sh"` | + merged code coverage → `regress_logs/coverage.txt` |

Results: `regress_logs/summary.txt`; per-test logs: `regress_logs/<id>.log`.
A UVM/fw test fails on any `UVM_ERROR`/`UVM_FATAL`, `*E`/`*F`, failed `check_eq`, unexpected trap or timeout.

---

## 5. Add a firmware test (`fw`)

```
git checkout -b <name>_<topic>
cp software/tests/g6/g6_smoke.S software/tests/g6/g6_traps.S
```
Edit `test_main`:
```asm
    .include "g6_start.S"          # first line
test_main:
    addi sp, sp, -16
    sw   ra, 0(sp)

    li   a0, <got>
    li   a1, <expected>
    li   a2, 1                     # check id
    call check_eq

    lw   ra, 0(sp)
    addi sp, sp, 16
    ret                            # ends the test
    .include "g6_lib.S"            # last line
```
Any trap fails the test unless you install a hook:
```asm
    la   a0, my_hook
    call set_trap_hook
my_hook:                           # a0 = mcause, a1 = mepc, a2 = mtval
    li   t0, MCAUSE_MTI
    beq  a0, t0, 1f
    li   a0, TRAP_FATAL            # anything else = failure
    ret
1:  li   a0, TRAP_RETURN           # or TRAP_SKIP to skip the instruction
    ret
```
Build (needs `python3` + `cryptography`), run, register:
```
bash software/tests/g6/build.sh g6_traps
cd verif/vip_verif
make fw FW=g6_traps
cd ../..
```
Add to `tests.list`: `traps   fw   g6_traps   -   6.13   <you>`.
Commit the `.S`, `verif/vip_verif/images/g6_traps.flash.hex` and `.sym` together.

Assembler is `rvasm.py`: RV32IM + CSRs, `.word .byte .ascii .asciz .align .equ .rept .include`. No compressed instructions, no `.half`.

**Mailbox** (DSRAM `0x0002_0000`): `0x00` result (`0xB007B007` = pass), `0x2C` PROGRESS (write step numbers to debug timeouts). Scratch data: `0x0002_0100–0x0002_07FF`.

---

## 6. Add a `core` test (firmware + driving pins)

```systemverilog
class soc_uart_rx_test extends soc_fw_base_test;
  `uvm_component_utils(soc_uart_rx_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
    image = "g6_uart_rx";
  endfunction
  task stimulus();                       // runs after boot, parallel to firmware
    repeat (2000) @(posedge vif_fw.clk_i);
    vif_fw.uart_send(8'h5A);
  endtask
  function void final_checks();
    if (!vif_fw.uart_has("got 5A")) `uvm_error("UART_RX", "no echo")
  endfunction
endclass
```
Put it in `verif/vip_verif/tests/`, add `` `include `` at the bottom of `sentinel_soc_vip_uvm_pkg.sv`, then:
```
cd verif/vip_verif
make test T=soc_uart_rx_test CORE=1
```

---

## 7. Add a `nocore` test

Copy `verif/vip_verif/tests/soc_memmap_test.sv`: a sequence of `obi_seq_item`s (set `addr`, `we`, `be`, `data`; after `finish_item` read `data`, `err`) and a test class that starts it on `cpu_agent.sequencer`. Include it in the package, then:
```
cd verif/vip_verif
make test T=<class>
```

---

## 8. G6 status

| Row | What | Status | Owner | Test type |
|---|---|---|---|---|
| 6.1 | Test environment | Done | Abhinav | `fw_smoke` |
| 6.2 | Register test | Done (1423 checks) | Abhinav | `regs` |
| 6.3 | Register field coverage | Done (100%) | Abhinav | `regs` |
| 6.4 | Peripheral VIP tests | Done (basic) | — | `*_vip` |
| 6.5 | Interrupt path | Done | Abhinav | `irq` |
| 6.6 | Byte / halfword accesses | Not started | Abhinav | nocore |
| 6.7 | Address map | Done | Abhinav | `memmap` |
| 6.8 | Random bus stress | **Open** | | nocore |
| 6.9–6.11 | Boot ROM / SPI flash / large image | Done | Abhinav | `full_soc*`, `secure_boot_dbg` |
| 6.12 | Bare-metal suite (memory march, timer, UART/SPI/GPIO) | **Open** | | fw |
| 6.13 | Trap robustness (illegal, misaligned, access fault, ecall, nested IRQ) | **Open** | | fw |
| 6.14 | Backpressure / reset during traffic | **Open** | | nocore |
| 6.15 | SoC functional coverage | Not started | Abhinav | covergroups |
| 6.16 | Code coverage (block 75%, expr 72%, toggle 74%, FSM 70%) | In progress | Abhinav | `COV=1` |
| 6.17 | Full regression clean | 13/13 | all | `regress.sh` |
| 6.18 | Long runs, no deadlock | **Open** (partial: `full_soc_big`) | | fw / nocore |
| 6.19 | RTL freeze | Not started | | — |

Weak coverage worth targeting: UART RX (42%), SPI2 (66%), debug module (68%), Ibex core (59%).

---

## 9. Rules

- Own branch, own test files. Shared files (`tests.list`, package `` `include `` list, Makefile): add lines only.
- Don't change `g6_start.S`, `g6_lib.S`, `sentinel_soc_vip_uvm_top.sv`, `regress.sh` without telling the group.
- No RTL changes to make a test pass; report suspected bugs.
- Full `regress.sh` passes before merging.

---

## 10. Troubleshooting

| Symptom | Fix |
|---|---|
| FAIL in table | open `regress_logs/<id>.log`, find the first `UVM_ERROR`, `*E` or `FAILED` |
| `did not boot` | image missing/stale: rerun `build.sh <name>` |
| `unexpected trap, mcause=N` | 2 illegal, 4/6 misaligned, 5/7 access fault, 11 ecall; add a hook if expected |
| timeout | write step numbers to `MB_PROGRESS` to see where it stopped |
| `imc ... serialization exception` | `source /home/install/imc_cshrc` |
| odd compile errors after pull | `rm -rf xcelium_*.d` and rerun |
