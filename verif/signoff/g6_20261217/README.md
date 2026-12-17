# Regression sign-off evidence: g6_20261217

| | |
|---|---|
| Result | **28 / 28 tests passed** |
| Commit | `e10cdca269e9054d1f004c3fad63d49360396633` (main) |
| Uncommitted changes when run | **yes** (rtl/verif/software differ from the commit) |
| Collected | 2026-12-17 10:45 IST on ece.nitk.edu.in by ibexcore |
| Simulator | TOOL:	xrun(64)	22.09-s003 |
| Coverage tool | IMC: 22.09-s001: (c) Copyright 1995-2022 Cadence Design Systems Inc 2022-09-19 10:15:15 |
| Command | `bash verif/vip_verif/regress.sh` (COV=1 if coverage files are present), seed in each tests/<id>.txt |

## Files
- `summary.txt`: every test with PASS/FAIL, G6 item and owner
- `coverage.txt`, `coverage_overall.txt`: code coverage (merged over all tests, no waivers applied)
- `func_coverage.txt`: functional coverage, every bin
- `tests/<id>.txt`: the result section of each test log

## Tests
```
id                 mode    result g6           owner
memmap             nocore  PASS   6.7          abhinav
irq                nocore  PASS   6.5          abhinav
regs               nocore  PASS   6.2,6.3      abhinav
bytes              nocore  PASS   6.6          abhinav
uart_vip           nocore  PASS   6.4          vip
spi_vip            nocore  PASS   6.4          vip
jtag_vip           nocore  PASS   6.4          vip
fw_smoke           fw      PASS   6.1          abhinav
full_soc           tb      PASS   6.9,6.10     abhinav
full_soc_tamper    tb      PASS   6.9,6.10     abhinav
full_soc_big       tb      PASS   6.11,6.18    abhinav
secure_boot_dbg    tb      PASS   6.10         abhinav
dift_dbg           tb      PASS   6.17         abhinav
dift_core          tb      PASS   6.17         abhinav
mem_march          fw      PASS   6.12         maanya
periph_baremetal   core    PASS   6.12         maanya
backpressure_rst   nocore  PASS   6.14         maanya
obi_stall_rst      tb      PASS   6.14         maanya
rand_stress        nocore  PASS   6.8          maanya
traps              fw      PASS   6.13         maanya
timer_core         core    PASS   6.4,6.16     maanya
jtag_core          core    PASS   6.4,6.16     maanya
gpio_vip           nocore  PASS   6.4,6.16     maanya
gpio_core          core    PASS   6.4,6.16     maanya
obi_vip            nocore  PASS   6.6,6.7,6.16 maanya
obi_core           core    PASS   6.6,6.7,6.16 maanya
clint_vip          nocore  PASS   6.5,6.15     vibhu
plic_vip           nocore  PASS   6.5,6.15     vibhu
```

## Code coverage (head of coverage.txt)
```
Legend: Metric* means cumulative e.g. Block* means Cumulative Block Coverage
name                                     Block* Average       Block* Covered       Block                Expression* Average  Expression* Covered  Expression           Toggle* Average      Toggle* Covered      Toggle               Fsm* Average         Fsm* Covered         Fsm Average          Fsm Covered          
--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
final_soc_top                            96.37%               83.58% (3990/4774)   100.00% (27/27)      92.89%               85.03% (670/788/73)  100.00% (4/4)        76.95%               77.90% (38643/49605) 82.19% (1758/2139)   89.49%               88.71% (495/558)     n/a                  n/a                  
|--u_ibex_top                            94.57%               68.29% (1251/1832)   n/a                  65.15%               53.85% (84/156/71)   n/a                  55.03%               62.27% (9402/15098)  38.75% (515/1329)    79.91%               86.67% (52/60)       n/a                  n/a                  
|--u_dift_obi_ctrl                       n/a                  n/a                  n/a                  n/a                  n/a                  n/a                  77.17%               62.90% (317/504)     57.08% (246/431)     n/a                  n/a                  n/a                  n/a                  
|--g_secure_boot                         88.44%               94.04% (647/688)     n/a                  79.43%               89.43% (110/123)     n/a                  56.49%               93.35% (18331/19637) n/a                  95.94%               96.35% (185/192)     n/a                  n/a                  
|--u_soc_addr_decode                     88.89%               96.69% (117/121)     100.00% (97/97)      92.31%               92.31% (12/13)       92.31% (12/13)       67.44%               73.59% (1151/1564)   73.76% (1133/1536)   n/a                  n/a                  n/a                  n/a                  
|--u_soc_recovery                        100.00%              100.00% (23/23)      100.00% (23/23)      100.00%              100.00% (11/11)      100.00% (11/11)      76.60%               76.60% (36/47)       76.60% (36/47)       n/a                  n/a                  n/a                  n/a                  
|--u_dm_obi_top                          86.21%               80.12% (258/322)     100.00% (5/5)        71.07%               77.94% (53/68/2)     66.67% (2/3)         49.39%               41.12% (1304/3171)   61.20% (183/299)     55.00%               41.18% (7/17)        n/a                  n/a                  
|--u_dmi_jtag                            96.28%               88.43% (382/432)     90.12% (73/81)       89.18%               89.09% (49/55)       89.47% (17/19)       96.50%               98.67% (892/904)     99.09% (437/441)     87.96%               75.89% (107/141)     100.00%              100.00% (11/11)      
|--u_soc_ctrl_regs                       100.00%              100.00% (25/25)      100.00% (25/25)      92.31%               92.31% (12/13)       92.31% (12/13)       74.14%               74.14% (86/116)      74.14% (86/116)      n/a                  n/a                  n/a                  n/a                  
```
