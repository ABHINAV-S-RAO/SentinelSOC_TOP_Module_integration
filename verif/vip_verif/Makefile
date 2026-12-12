# -----------------------------------------------------------------------------
# Makefile for the SentinelSoC UVM test suite (G6)
#
# Two modes, one environment (sentinel_soc_vip_uvm_top):
#   no-core : the UVM OBI CPU agent drives the bus      (+define+NO_CORE)
#   core    : the real Ibex boots a signed firmware test (software/tests/g6/)
#
# Generic targets (use these for new tests):
#   make test T=<uvm test class>              no-core test
#   make test T=<uvm test class> CORE=1       core-mode test (SV class extends soc_fw_base_test)
#   make fw   FW=<firmware name>              core mode, generic soc_fw_test, +FW=<name>
#   make images                               build + sign every software/tests/g6/*.S
#   make regress                              run everything in tests.list
# Options: SEED=<n|random>  WAVES=1 (core mode dumps only on request)
#          NOWAVES=1 (no-core)  EXTRA="<more xrun args>"
# Logs: build/sim/logs/<test>.log. Each mode compiles into its own library
# (xcelium_nocore.d / xcelium_core.d), so switching modes does not rebuild all.
# -----------------------------------------------------------------------------

XRUN      = xrun
FILE_LIST = verif/vip_verif/sentinel_soc_vip_files.f
SEED     ?= 1
EXTRA    ?=

XRUN_COMMON = -uvm -access +rw -top sentinel_soc_vip_uvm_top -timescale 1ns/1ps -svseed $(SEED) -coverage functional -covoverwrite
XRUN_NOCORE = $(XRUN_COMMON) +define+NO_CORE -xmlibdirname xcelium_nocore.d
XRUN_CORE   = $(XRUN_COMMON) -xmlibdirname xcelium_core.d

ifdef WAVES
  XRUN_CORE += +WAVES
endif
ifdef NOWAVES
  XRUN_NOCORE += +NOWAVES
endif

# Old targets keep their original options
XRUN_OPTS = -uvm -access +rw +define+NO_CORE -top sentinel_soc_vip_uvm_top -timescale 1ns/1ps -coverage functional -covoverwrite

.PHONY: all clean test fw images regress regress_cov test_regs test_bytes test_reg test_uart test_spi test_qspi test_gpio test_jtag test_timer test_memmap test_irq

all: test_reg

# -----------------------------------------------------------------------------
# Generic targets
# -----------------------------------------------------------------------------
test:
ifndef T
	$(error usage: make test T=<uvm test class> [CORE=1] [SEED=n])
endif
ifdef CORE
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && mkdir -p logs && $(XRUN) -f $(FILE_LIST) $(XRUN_CORE) +UVM_TESTNAME=$(T) $(EXTRA) -l logs/$(T).log
else
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && mkdir -p logs && $(XRUN) -f $(FILE_LIST) $(XRUN_NOCORE) +UVM_TESTNAME=$(T) $(EXTRA) -l logs/$(T).log
endif

fw:
ifndef FW
	$(error usage: make fw FW=<firmware test name, e.g. g6_smoke>)
endif
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && mkdir -p logs && $(XRUN) -f $(FILE_LIST) $(XRUN_CORE) +UVM_TESTNAME=soc_fw_test +FW=$(FW) $(EXTRA) -l logs/fw_$(FW).log

images:
	cd ../.. && bash software/tests/g6/build.sh

regress:
	cd ../.. && bash verif/vip_verif/regress.sh

# Regression + merged code coverage (6.16). Needs IMC 22.09 on PATH.
regress_cov:
	cd ../.. && COV=1 bash verif/vip_verif/regress.sh

# -----------------------------------------------------------------------------
# Original per-test targets (no-core)
# -----------------------------------------------------------------------------

# Basic Address Decoding Test (Proves OBI Agent can route to APB)
test_reg:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_base_test

# UART Traffic Test (Uses UART AVIP)
test_uart:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_uart_test

# SPI Master Test (Uses SPI AVIP)
test_spi:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_spi_test

# QSPI Flash Test (Uses QSPI BFM)
test_qspi:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_qspi_test

# GPIO Toggle Test (Uses GPIO IF)
test_gpio:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_gpio_test

# JTAG Debug Test (Uses JTAG AVIP)
test_jtag:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_jtag_test

# Timer Interrupt Test (Uses Timer IRQ IF)
test_timer:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_timer_test

# Memory-map decode test (checklist 6.7)
test_memmap:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_memmap_test

# Interrupt sources, masking and priority (checklist 6.5 / 6.15)
test_irq:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_irq_test

# Register test + register field coverage (checklist 6.2 / 6.3)
test_regs:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_reg_test

# Byte / halfword accesses (checklist 6.6)
test_bytes:
	cd ../.. && bash verif/sim_dir.sh && cd build/sim && $(XRUN) -f $(FILE_LIST) $(XRUN_OPTS) +UVM_TESTNAME=sentinel_soc_vip_bytes_test

# -----------------------------------------------------------------------------
# Cleanup
# -----------------------------------------------------------------------------
clean:
	cd ../.. && rm -rf build/sim
