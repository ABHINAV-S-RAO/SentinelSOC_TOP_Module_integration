# SentinelSOC Ibex Code Coverage Waivers (Xcelium / IMC)
#
# Configuration source of truth:
#   - rtl/core/ibex_core/ibex_configs.yaml (sentinel)
#   - rtl/soc/sentinel_soc_top.sv (u_ibex_top)
#
# Parameters in sentinel:
#   WritebackStage=1, RV32M=RV32MFast, RV32B=RV32BNone, RV32ZC=RV32Zca,
#   ICache=0, ICacheECC=0, ICacheScramble=0, SecureIbex=0, DummyInstructions=0,
#   PMPEnable=0, BranchTargetALU=0, BranchPredictor=0, DbgTriggerEn=0,
#   RegFileECC=0, MemECC=0, MHPMCounterNum=0

# 1. Verification-only RVFI interface (`ifdef RVFI — not synthesized in silicon).
#    Covers rvfi_ext_mhpmcounters* (MHPMCounterNum=0), rvfi_order, rvfi_ext_*,
#    rvfi_halt, rvfi_ixl, etc.
exclude -type "ibex_core" -toggle "rvfi*" -comment {Verification-only RVFI signals (ifdef RVFI); not present in silicon and MHPMCounterNum=0.}

# 2. Hardwired SoC constants in sentinel_soc_top.sv (HART_ID=0, BOOT_ADDR=0) and TBs.
exclude -type "ibex_core" -toggle "hart_id_i" -comment {Hardwired constant hart ID (32'h0 in sentinel_soc_top.sv and TBs); cannot toggle by design.}
exclude -type "ibex_core" -toggle "boot_addr_i" -comment {Hardwired constant boot address (32'h0 in sentinel_soc_top.sv; fixed base in TBs); cannot toggle by design.}

# 3. Instruction cache ports (ICache=0, ICacheECC=0, ICacheScramble=0).
exclude -type "ibex_core" -toggle "ic_tag_*" -comment {ICache=0 in sentinel config and sentinel_soc_top.sv; ICache tag interface unused and tied off.}
exclude -type "ibex_core" -toggle "ic_data_*" -comment {ICache=0 in sentinel config and sentinel_soc_top.sv; ICache data interface unused and tied off.}
exclude -type "ibex_core" -toggle "ic_scr_key_*" -comment {ICacheScramble=0 in sentinel config and sentinel_soc_top.sv; scrambling key interface unused.}

# 4. Security / dummy-instruction ports (SecureIbex=0, DummyInstructions=0, ECC=0).
exclude -type "ibex_core" -toggle "alert_*" -comment {SecureIbex=0, RegFileECC=0, MemECC=0, ICacheECC=0; alert outputs are structurally tied to 0 in ibex_core.}
exclude -type "ibex_core" -toggle "dummy_instr_*" -comment {SecureIbex=0 / DummyInstructions=0 in sentinel config; dummy_instr_id_o and dummy_instr_wb_o are tied to 0.}

# 5. Architecturally zero bus-alignment and PC bits on ibex_core.
#    - instr_addr_o[1:0] and data_addr_o[1:0] are word-aligned (asserted 2'b00 in RTL).
#    - crash_dump_o.*[0] is PC bit 0 (always 0 in RV32IC).
#    - crash_dump_o.current_pc/next_pc upper bits [30:18] (except bit 28) stay 0 because
#      testbench memories fit within 256 KB and crash_dump_o is unconnected in sentinel_soc_top.sv.
exclude -type "ibex_core" -toggle {instr_addr_o[1:0]} -comment {Word-aligned instruction fetch bus; bits [1:0] are always 2'b00 (IbexInstrAddrUnaligned).}
exclude -type "ibex_core" -toggle {data_addr_o[1:0]} -comment {Word-aligned data bus using data_be_o byte enables; bits [1:0] are always 2'b00 (IbexDataAddrUnaligned).}
exclude -type "ibex_core" -toggle {crash_dump_o.current_pc[0]} -comment {RISC-V PC bit 0 is architecturally 0 (halfword-aligned).}
exclude -type "ibex_core" -toggle {crash_dump_o.next_pc[0]} -comment {RISC-V PC bit 0 is architecturally 0 (halfword-aligned).}
exclude -type "ibex_core" -toggle {crash_dump_o.exception_pc[0]} -comment {RISC-V PC bit 0 is architecturally 0 (halfword-aligned).}
exclude -type "ibex_core" -toggle {crash_dump_o.current_pc[30:29]} -comment {Upper PC bits unused in 256 KB TB / 4 KB SoC memory map; crash_dump_o is unconnected in sentinel_soc_top.sv.}
exclude -type "ibex_core" -toggle {crash_dump_o.current_pc[27:18]} -comment {Upper PC bits unused in 256 KB TB / 4 KB SoC memory map; crash_dump_o is unconnected in sentinel_soc_top.sv.}
exclude -type "ibex_core" -toggle {crash_dump_o.next_pc[30:29]} -comment {Upper PC bits unused in 256 KB TB / 4 KB SoC memory map; crash_dump_o is unconnected in sentinel_soc_top.sv.}
exclude -type "ibex_core" -toggle {crash_dump_o.next_pc[27:18]} -comment {Upper PC bits unused in 256 KB TB / 4 KB SoC memory map; crash_dump_o is unconnected in sentinel_soc_top.sv.}

# 6. Exclude code coverage on DV functional-coverage bind interfaces inside ibex_core
#    while preserving their covergroups for functional coverage (5.8).
catch { exclude -type "core_ibex_fcov_if*" -metrics code:statement:fsm:assertion -comment {DV functional coverage bind interface; only covergroups are measured.} }
catch { exclude -type "core_ibex_pmp_fcov_if*" -metrics code:statement:fsm:assertion -comment {DV PMP functional coverage bind interface; only covergroups are measured.} }
