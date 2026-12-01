# G6 Test Suite: How It Works and How to Use It

This is the shared test setup for the G6 checklist. Everyone adds their tests to it. It covers:

1. what was changed, and why;
2. how the UVM side works, explained for someone who has only used `full_soc_tb`;
3. how to run it, and how to add your own tests.

All commands run from the **repo root** unless a step says `cd`.

---

## 1. The idea in one picture

There is **one** testbench, `verif/vip_verif/sentinel_soc_vip_uvm_top.sv`, around the real chip (`final_soc_top`). It runs in one of two modes, chosen at compile time:

```
 NO-CORE mode  (+define+NO_CORE)              CORE mode  (default)
 ───────────────────────────────              ─────────────────────
  UVM "CPU agent"                              real Ibex
      │  forces the core's data bus               │  boots BootROM → secure boot
      ▼                                           ▼  → runs a signed firmware test
  ┌──────────────── final_soc_top ────────────────────┐
  │  crossbar · DSRAM · PLIC · CLINT · APB peripherals │
  └───────────────────────────────────────────────────┘
      │ pins                                      │ pins + DSRAM "mailbox"
      ▼                                           ▼
  UART / SPI / JTAG AVIPs, QSPI BFM,         flash model with the test image,
  GPIO VIP, timer and IRQ monitors           fw_if reads the result + UART text
```

| | No-core mode | Core mode |
|---|---|---|
| **Who drives the bus** | A UVM agent issues reads and writes directly. There is no CPU and no boot. | The real Ibex runs a small assembly program. |
| **Good for** | Register checks, byte enables, address map, random bus stress, the protocol VIPs | Anything the CPU must do itself: interrupts, traps, peripheral loopbacks, long runs |
| **Speed** | Fast: the first access happens right after reset | About 485k cycles of secure boot before the test starts |
| **Existing tests** | memmap, irq, uart, spi, jtag, qspi, gpio, timer | g6_smoke (the new framework's own test) |

Both modes share the same top, the same filelist and the same Makefile, so there is nothing to duplicate.

---

## 2. UVM in two minutes (for `full_soc_tb` people)

In `full_soc_tb` you write one `initial` block that pokes signals and checks results. UVM splits that same work into named pieces:

| UVM word | What it means here | `full_soc_tb` equivalent |
|---|---|---|
| **test** (class) | The top-level "what to do" for one run. Picked at run time with `+UVM_TESTNAME=<class>`. | Your main `initial` block plus its plusargs |
| **sequence** | A list of bus transactions, e.g. "write 0x1 to UART, read it back". | A task that does several bus accesses |
| **agent** (driver + monitor) | The code that turns a transaction into wire wiggles, and watches the wires. | A BFM task like `obi_write()` |
| **interface / virtual interface** | The bundle of wires the agent drives. `config_db` hands it from the top module to the classes. | Hierarchical references like `u_dut.xxx` |
| **AVIP** | A ready-made agent for a standard protocol. We use third-party UART, SPI and JTAG AVIPs in `verif/vip/`. They sit on the chip pins and check the traffic. | A hand-written UART decoder in the TB |
| **objection** | "I'm still busy." The simulation ends when every test drops its objection. | `$finish` |
| **`UVM_ERROR` / `UVM_FATAL`** | A check failed. The UVM report at the end counts them. | `$display("FAIL")` plus an error counter |

**Pass rule for every UVM test:** the report at the end of the log says `UVM_ERROR : 0` and `UVM_FATAL : 0`.

**How no-core mode works:** with `+define+NO_CORE`, the top switches Ibex off and uses `force` to drive the core's data-bus wires (`core_data_req`, `addr`, `we`…) from the UVM CPU agent (`verif/vip_verif/cpu_agent/`). From the crossbar's point of view, the agent *is* the CPU. A test starts a sequence on that agent and checks the read data and the `err` bit of each access. `tests/soc_memmap_test.sv` is the clearest example.

---

## 3. What we changed

All of this is on branch `g6_suite`. Nothing in `rtl/` changed, and the existing no-core tests behave as before.

### New files

| File | What it is |
|---|---|
| `software/tests/g6/lib/g6_start.S` | Startup code for every firmware test: the vector table, clearing the mailbox, setting the stack, then `call test_main`. Also all the address and constant names (`UART_BASE`, `PLIC_CLAIM`, `MCAUSE_MSI`…). |
| `software/tests/g6/lib/g6_lib.S` | Shared routines: `check_eq`, the trap handler with a per-test **trap hook**, `puts`/`puthex`, and the end-of-test PASS/FAIL report. |
| `software/tests/g6/g6_smoke.S` | The example test (6 checks: multiply, DSRAM, byte store, an `ecall` exception, a CLINT software interrupt). **Copy this to start a new test.** |
| `software/tests/g6/build.sh` | Assembles and signs firmware tests into `verif/vip_verif/images/<name>.flash.hex`. |
| `verif/vip_verif/images/` | The built, signed images. They are committed, so a run doesn't need Python. |
| `verif/vip_verif/fw/fw_if.sv` | An interface that reads the DSRAM mailbox, decodes the chip's UART TX into the log, and can send bytes into UART RX. |
| `verif/vip_verif/fw/soc_fw_test.sv` | `soc_fw_base_test`: boots an image, waits for its result and reports. `soc_fw_test` runs any image given with `+FW=<name>`. |
| `verif/vip_verif/tests.list` | One line per test: id, mode, G6 row, owner. |
| `verif/vip_verif/regress.sh` | Runs every line of `tests.list` and prints a PASS/FAIL table. |

### Changed files

| File | Change |
|---|---|
| `sentinel_soc_vip_uvm_top.sv` | Core mode added. When `NO_CORE` is **not** defined, the top: loads the real BootROM (`verif/soc/images/bootrom.hex`); puts the SPI flash model from `full_soc_tb` on the boot-flash pins; forces the TEST-ONLY public key into OTP; loads the image the test picked into the flash; connects `fw_if` to the mailbox; adds weak pull-downs on GPIO pins so inputs aren't X. Core mode only dumps waves with `+WAVES`, because the runs are long. The no-core path is unchanged. |
| `sentinel_soc_vip_uvm_pkg.sv` | The base test gets `use_uart_env`, which core-mode tests turn off: the firmware UART runs at the BootROM's fast sim baud rate, not the AVIP's. Also includes `soc_fw_test.sv`. |
| `sentinel_soc_vip_files.f` | Adds `verif/vip_verif/fw`, `spi_flash_model.sv` and `fw_if.sv`. |
| `Makefile` | New generic targets: `test`, `fw`, `images`, `regress`. The old `test_*` targets are unchanged. Each mode compiles into its own library (`xcelium_nocore.d` / `xcelium_core.d`). |
| `software/tools/rvasm.py` | `.include "file"` plus a `-I <dir>` option, so tests can share the library. Also a fix for comment lines that contain quotes. The BootROM and app images rebuild byte-identical. |
| `.gitignore` | Ignores `xcelium_*.d/`, `logs/` and `regress_logs/`. |

---

## 4. How a core-mode test runs

1. **Build and sign** (`build.sh`). `rvasm.py` assembles `<name>.S` at the app address `0x0001_0044`, and `sign_image.py` signs it with the TEST-ONLY key. The result goes to `verif/vip_verif/images/<name>.flash.hex`.
2. **Load.** The UVM test sets the image name in `build_phase`. At time #1 the top loads that file into the flash model and forces the matching public key into OTP.
3. **Boot.** Exactly as in `full_soc_tb`: the BootROM copies the image into ISRAM, hardware Ed25519 verifies it, and the core jumps to `0x0001_0044`. The test waits for `boot_done`, up to 3M cycles. If the chip goes to recovery instead, the test fails with "did not boot".
4. **Run.** `g6_start.S` sets up traps and the stack, then calls your `test_main`. Each `check_eq` updates the mailbox. When `test_main` returns, the library prints PASS or FAILED on the UART and writes the result word **last**.
5. **Report.** The UVM test sees a non-zero result (or times out after 2M cycles) and turns it into a PASS or a `UVM_ERROR`.

### The mailbox (DSRAM `0x0002_0000`)

| Offset | Name | Meaning |
|---|---|---|
| 0x00 | RESULT | `0xB007B007` = pass · `0xDEADC0nn` = nn checks failed · `0xDEAD0000` = no checks ran · `0xDEADEccc` = unexpected trap (ccc = mcause; bit 11 set = interrupt) |
| 0x04 | CHECKS | number of `check_eq` calls |
| 0x08 | FAILS | number that failed |
| 0x0C / 0x10 / 0x14 | FAIL_ID / GOT / EXP | the first failing check |
| 0x1C | TRAP_COUNT | traps taken |
| 0x20 / 0x24 / 0x28 | LAST_MCAUSE / MEPC / MTVAL | the most recent trap |
| 0x2C | PROGRESS | free for a test to write "I got to step N", which helps debug timeouts |

Test scratch data goes in `0x0002_0100 – 0x0002_07FF` (`TEST_DATA`). The stack sits below `0x0002_1000`.

### What the log looks like
```
[FW-UART] [FW] test start
[FW-UART] [FW] PASS, checks: 0x00000006
UVM_INFO ... [FW_TEST] >>> FIRMWARE 'g6_smoke' PASSED: 6 checks, 2 traps <<<
```
A failing check prints its id, got value and expected value on the UART and again in the `UVM_ERROR`. An unexpected trap prints mcause, mepc and mtval.

---

## 5. Abhinav: first server run (bring-up checklist)

The firmware side was checked on Verilator: g6_smoke passes with 6 checks, and both failure paths (failed check, unexpected trap) were exercised. **The UVM side has never been compiled on Xcelium.** Run these in order:

```
cd verif/vip_verif
make fw FW=g6_smoke
make test_memmap
make test_irq
cd ../..
bash verif/vip_verif/regress.sh
```

| Step | Expect | If it fails |
|---|---|---|
| `make fw FW=g6_smoke` | `FIRMWARE 'g6_smoke' PASSED: 6 checks, 2 traps`, and `UVM_ERROR : 0` | **Compile errors:** send me the first `*E`. **"did not boot":** check the `[TB] core mode: firmware image ... loaded` line and that `verif/vip_verif/images/g6_smoke.flash.hex` exists. **If xrun rejects `-xmlibdirname`:** tell me and I'll remove it. |
| `make test_memmap` | 60/60 | Means the top or package change broke no-core mode. |
| `make test_irq` | all pass | Same. |
| `regress.sh` | A table in `regress_logs/summary.txt`, one PASS/FAIL per `tests.list` line | Open `regress_logs/<id>.log`. |

Once those pass, merge `g6_suite` to main and tell the others to pull.

---

## 6. Everyone: how to use it

### Commands

| Command (from `verif/vip_verif`) | Does |
|---|---|
| `make fw FW=<name>` | Core mode: boot firmware test `<name>` with the generic test |
| `make test T=<class>` | No-core UVM test |
| `make test T=<class> CORE=1` | Core-mode UVM test (your own SV class, see 6.3) |
| `make images` | Build and sign every `software/tests/g6/*.S` (needs `python3` plus the `cryptography` package) |
| `make regress` | Run everything in `tests.list` |

Options:
- `SEED=<n>` or `SEED=random`.
- `WAVES=1` dumps waves in core mode (they go to `waves_vip.shm`).
- `NOWAVES=1` turns them off in no-core mode.
- `EXTRA="<more xrun args>"`.

Logs go to `logs/<test>.log` in the repo root.

### 6.1 Add a firmware test (most of 6.9–6.13; no SystemVerilog needed)

```
cp software/tests/g6/g6_smoke.S software/tests/g6/g6_timer_irq.S
```

Every test has the same shape:

```asm
    .include "g6_start.S"          # first line

test_main:
    addi sp, sp, -16
    sw   ra, 0(sp)

    # ... do something, then check it:
    li   a0, <value you got>       # usually loaded from a register
    li   a1, <value you expected>
    li   a2, 1                     # check id, unique within the test
    call check_eq

    lw   ra, 0(sp)
    addi sp, sp, 16
    ret                            # returning ends the test

    .include "g6_lib.S"            # last line
```

**Expected traps and interrupts.** By default, any trap ends the test as FAILED. To expect one, install a hook first:

```asm
    la   a0, my_hook
    call set_trap_hook
    ...
my_hook:                           # a0 = mcause, a1 = mepc, a2 = mtval
    li   t0, MCAUSE_MTI
    beq  a0, t0, 1f
    li   a0, TRAP_FATAL            # anything else is a real failure
    ret
1:  # ...clear the interrupt source here...
    li   a0, TRAP_RETURN           # TRAP_RETURN = resume, TRAP_SKIP = skip the instruction
    ret
```

The handler saves `mepc` and `mstatus` on the stack, so a hook may re-enable interrupts (`csrsi mstatus, MSTATUS_MIE`) to test nested interrupts.

Then build, run and register the test:
```
bash software/tests/g6/build.sh g6_timer_irq
cd verif/vip_verif
make fw FW=g6_timer_irq
```
Finally, add a line to `tests.list` (see 6.4) and commit **both** the `.S` and the new `images/*.flash.hex` and `.sym` files.

**Assembler limits** (`rvasm.py`, not GCC):
- It supports RV32IM, CSR instructions, `li`/`la`/`call`/`ret`/`j`, the usual branches, labels, and the directives `.word`, `.byte`, `.ascii`/`.asciz`, `.align`, `.equ`, `.rept` and `.include`.
- Every instruction it emits is 32-bit; it can't produce compressed (C) instructions. To test the C extension, hand-encode the 16-bit instructions as `.byte` pairs or pack two into a `.word`. There is no `.half`.
- If you hit an unsupported instruction, ask before working around it.

### 6.2 Firmware tests that need the pins driven (UART RX, GPIO inputs…)

Write a small SV class that extends `soc_fw_base_test` and override `stimulus()`. It runs in parallel with the firmware, once boot is done:

```systemverilog
class soc_uart_rx_test extends soc_fw_base_test;
  `uvm_component_utils(soc_uart_rx_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
    image = "g6_uart_rx";                   // the firmware this test boots
  endfunction
  task stimulus();
    repeat (2000) @(posedge vif_fw.clk_i);  // let the firmware get ready
    vif_fw.uart_send(8'h5A);                // into the chip's UART RX pin
  endtask
  function void final_checks();
    if (!vif_fw.uart_has("got 5A")) `uvm_error("UART_RX", "firmware never echoed the byte")
  endfunction
endclass
```

To hook it up:
- put the class in `verif/vip_verif/tests/`;
- add one `` `include `` line to the bottom of `sentinel_soc_vip_uvm_pkg.sv`;
- run `make test T=soc_uart_rx_test CORE=1`.

Other pins can be reached through the top, e.g. `sentinel_soc_vip_uvm_top.u_gpio_if.gpio_pins` for GPIO. Ask if you need a new pin wired into `fw_if`.

### 6.3 No-core UVM tests (6.2, 6.6, 6.8, 6.14 stress)

Follow `tests/soc_memmap_test.sv`:
- write a sequence of `obi_seq_item`s (set `addr`, `we`, `be`, `data`, then read back `data` and `err` after `finish_item`);
- write a test class that starts it on `cpu_agent.sequencer`;
- include the file in the package;
- run `make test T=<class>`.

### 6.4 Register the test in `tests.list`

```
# id              mode    target                    args      g6        owner
timer_irq         fw      g6_timer_irq              -         6.11      <you>
uart_rx           core    soc_uart_rx_test          -         6.12      <you>
reg_reset         nocore  soc_reg_test              -         6.2       abhinav
```

| Mode | Target is |
|---|---|
| `fw` | the firmware name |
| `core` / `nocore` | the UVM class |
| `tb` | a plain testbench filelist (e.g. `full_soc_tb`), which passes on `TEST PASSED` |

Extra args go comma-separated (`+TAMPER,+FOO=1`), or `-` for none. `bash verif/vip_verif/regress.sh <id> <id>` runs just those lines.

---

## 7. Team rules

- **One file per test.** Don't edit someone else's test.
- **Shared files are append-only:** `tests.list`, the `` `include `` list in the package, the filelist and the Makefile. Add your lines; don't change other people's.
- **Don't change `g6_start.S` / `g6_lib.S`** without telling everyone, because every test depends on them. If you need a new helper, ask, or keep it in your own test file.
- **One branch each, off main.** Before merging, run `fw_smoke`, `memmap` and `irq` (`bash verif/vip_verif/regress.sh fw_smoke memmap irq`).
- **Commit the built image** together with its `.S`.

---

## 8. Known limits

- **The UVM side hasn't been compiled on Xcelium yet** (see section 5).
- **In core mode the UART AVIP is off**, because the firmware UART runs at the BootROM's fast sim baud rate (16 clocks per bit). `fw_if` decodes the UART instead and prints `[FW-UART]` lines. To check text, use `vif_fw.uart_has("...")`.
- **The C extension is untested.** The core supports it, but no existing test or image uses a compressed instruction (see 6.1).
- **Core mode is slow:** every test pays about 485k cycles of secure boot. Keep firmware tests focused rather than making one huge test.
- **No IMC licence**, so code coverage (6.16) can't be measured in xrun. Covergroup percentages (6.3, 6.15) still print in the log.
