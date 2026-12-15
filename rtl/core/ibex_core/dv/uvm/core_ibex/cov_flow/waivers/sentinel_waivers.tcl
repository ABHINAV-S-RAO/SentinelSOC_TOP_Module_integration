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
foreach b {0 1} {
  exclude -type "ibex_core" -toggle "instr_addr_o\[$b\]" -comment {Word-aligned instruction fetch bus; bits [1:0] are always 2'b00 (IbexInstrAddrUnaligned).}
  exclude -type "ibex_core" -toggle "data_addr_o\[$b\]" -comment {Word-aligned data bus using data_be_o byte enables; bits [1:0] are always 2'b00 (IbexDataAddrUnaligned).}
}
exclude -type "ibex_core" -toggle {crash_dump_o.current_pc[0]} -comment {RISC-V PC bit 0 is architecturally 0 (halfword-aligned).}
exclude -type "ibex_core" -toggle {crash_dump_o.next_pc[0]} -comment {RISC-V PC bit 0 is architecturally 0 (halfword-aligned).}
exclude -type "ibex_core" -toggle {crash_dump_o.exception_pc[0]} -comment {RISC-V PC bit 0 is architecturally 0 (halfword-aligned).}
foreach b {18 19 20 21 22 23 24 25 26 27 29 30} {
  exclude -type "ibex_core" -toggle "crash_dump_o.current_pc\[$b\]" -comment {Upper PC bits unused in 256 KB TB / 4 KB SoC memory map; crash_dump_o is unconnected in sentinel_soc_top.sv.}
  exclude -type "ibex_core" -toggle "crash_dump_o.next_pc\[$b\]" -comment {Upper PC bits unused in 256 KB TB / 4 KB SoC memory map; crash_dump_o is unconnected in sentinel_soc_top.sv.}
}

# 6. Exclude code coverage on DV functional-coverage bind interfaces inside ibex_core
#    while preserving their covergroups for functional coverage (5.8).
catch { exclude -type "core_ibex_fcov_if*" -metrics code:statement:fsm:assertion -comment {DV functional coverage bind interface; only covergroups are measured.} }
catch { exclude -type "core_ibex_pmp_fcov_if*" -metrics code:statement:fsm:assertion -comment {DV PMP functional coverage bind interface; only covergroups are measured.} }

# 7. Compile-time disabled RTL & structurally unreachable branches (SentinelSOC config):
#    WritebackStage=1, RV32M=RV32MFast, RV32B=RV32BNone, RV32ZC=RV32Zca,
#    ICache=0, ICacheECC=0, ICacheScramble=0, SecureIbex=0, DummyInstructions=0,
#    PMPEnable=0, BranchTargetALU=0, BranchPredictor=0, DbgTriggerEn=0,
#    RegFileECC=0, MemECC=0, MHPMCounterNum=0.

# ibex_core
exclude -type "ibex_core" -block 61 -comment {SecureIbex=0; MuBi fetch_enable decode branch is compile-time disabled.}
exclude -type "ibex_core" -block 107 -comment {DummyInstructions=0; dummy_instr_id order hold is compile-time disabled.}
exclude -type "ibex_core" -block 155-157 -comment {RV32ZC=RV32Zca; Zcmp multi-op instruction expansion is compile-time disabled.}

# ibex_id_stage + g_branch_set_flop_F
exclude -type "ibex_id_stage" -block 119 -comment {WritebackStage=1; non-writeback LSU path is compile-time disabled.}
exclude -type "ibex_id_stage" -block 129 -comment {BranchPredictor=0; branch_not_set tracking is compile-time disabled.}
exclude -type "ibex_id_stage" -block 133 -comment {BranchTargetALU=0; single-cycle jump target path is compile-time disabled.}
exclude -type "ibex_id_stage" -block 135 -comment {RV32B=RV32BNone; alu_multicycle_dec is never asserted without RV32B.}
exclude -type "ibex_id_stage" -block 143 -comment {Structurally unreachable default in exhaustive 2-state id_fsm_q enum case.}
exclude -type "ibex_id_stage.g_branch_set_flop_F" -block 5 -comment {BranchTargetALU=0; BTALU branch_set_raw mux arm is compile-time disabled.}

# ibex_if_stage + gen_prefetch_buffer_F
exclude -type "ibex_if_stage" -block 5 -comment {SecureIbex=0 and MemECC=0; internal NMI/ECC exc_cause.irq_int is tied 0.}
exclude -type "ibex_if_stage" -block 14 22-24 32 -comment {BranchPredictor=0; PC_BP mux and predict_branch paths are compile-time disabled.}
exclude -type "ibex_if_stage.gen_prefetch_buffer_F" -block 16-19 -comment {ICache=0; non-synthesis DPI stub functions for icache scramble key/nonce are unused.}

# ibex_controller
exclude -type "ibex_controller" -block 44 -comment {DbgTriggerEn=0; trigger_match_i debug cause arm is compile-time disabled.}
exclude -type "ibex_controller" -block 79 83-85 -comment {BranchPredictor=0; branch misprediction flush paths are compile-time disabled.}
exclude -type "ibex_controller" -block 101-102 -comment {SecureIbex=0 and MemECC=0; irq_nm_int is structurally tied 0.}
exclude -type "ibex_controller" -block 124 -comment {WritebackStage=1; g_no_writeback_mepc_save else arm is compile-time disabled.}

# ibex_load_store_unit
exclude -type "ibex_load_store_unit" -block 13 -comment {Aligned word access (data_offset=2'b00) never enters handle_misaligned_q second phase.}
exclude -type "ibex_load_store_unit" -block 24 31 -comment {Structurally unreachable default in exhaustive 2-bit data_offset unique case.}
exclude -type "ibex_load_store_unit" -block 32-37 109 -comment {Decoder only encodes byte accesses as 2'b10; redundant 2'b11 switch is unreachable.}

# ibex_cs_registers
exclude -type "ibex_cs_registers" -block 1-10 45 48 186 -comment {PMPEnable=0; PMP lock helper and PMP CSR logic are compile-time disabled.}
exclude -type "ibex_cs_registers" -block 215 221-222 227 230 235-237 241-242 247 252 256 261 263 268-269 -comment {MHPMCounterNum=0; MHPMCOUNTER28-31/H hardware counters are unimplemented.}
exclude -type "ibex_cs_registers" -block 280 -comment {Structurally unreachable default in exhaustive one-hot csr_save_if/id/wb unique case.}

# ibex_compressed_decoder (RV32ZC = RV32Zca)
exclude -type "ibex_compressed_decoder" -block 1-83 92-103 137 140-147 173-295 -comment {RV32ZC=RV32Zca; Zcb and Zcmp helper functions and decode/expansion paths are disabled.}
exclude -type "ibex_compressed_decoder" -block 109 149-150 153 301 -comment {Structurally unreachable default branches in exhaustive binary unique case compressed decoder.}

# ibex_decoder
exclude -type "ibex_decoder" -block 14 -comment {RV32B=RV32BNone; use_rs3_q is only set by RV32B ternary instructions.}
exclude -type "ibex_decoder" -block 71 74 76-78 80 82-86 89 91-121 125 135 137-142 144 146-148 150-156 158 164 177-212 214 216-233 235 237-269 271 273-278 -comment {RV32B=RV32BNone; bitmanip instruction legality checks are compile-time disabled.}
exclude -type "ibex_decoder" -block 384-420 423-442 451-464 477-494 496 498-533 535 537-569 571 573-578 -comment {RV32B=RV32BNone; bitmanip ALU/multicycle control decoding is compile-time disabled.}
exclude -type "ibex_decoder" -block 161 -comment {Structurally unreachable default in exhaustive 3-bit funct3 unique case (OPCODE_OP_IMM).}
exclude -type "ibex_decoder" -block 280 283 286 289 292 295 298 301 580 583 586 589 592 595 598 601 -comment {RV32M=RV32MFast; RV32M==RV32MNone fallback arms are compile-time disabled.}
exclude -type "ibex_decoder" -block 339 345 359-361 607 -comment {BranchTargetALU=0; BTALU mux paths are compile-time disabled.}
exclude -type "ibex_decoder" -block 368-369 -comment {SecureIbex=0 and BranchTargetALU=0; non-taken branches stay single-cycle so branch_taken_i=0 in cycle 2 is unreachable.}

# ibex_alu (RV32B = RV32BNone)
exclude -type "ibex_alu" -block 11-23 27-29 43-44 56-57 60-61 67 72 75 80 84 86 89 93-114 117 121 124 130-135 143-154 157 170 172 174 177-179 183-189 198-233 -comment {RV32B=RV32BNone; bitmanip ALU datapath (MIN/MAX/SHADD/SLO/SRO/BFP/SBMODE/ANDN/ORN/XNOR/etc.) is compile-time disabled.}

# 8. Functional coverage (5.8 - core_ibex_fcov_if.uarch_cg): exclude coverpoints/crosses
#    for features compile-time disabled in sentinel config.
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.cp_data_ind_timing -comment {SecureIbex=0; cs_registers.gen_no_dit_F ties data_ind_timing_o=0.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.cp_data_ind_timing_instr -comment {SecureIbex=0; data_ind_timing_o is tied 0.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.cp_dummy_instr* -comment {DummyInstructions=0; dummy instruction logic is disabled.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.dummy_instr_config_cross -comment {DummyInstructions=0; dummy instruction config is disabled.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.debug_req_dummy_instr_* -comment {DummyInstructions=0; dummy instruction pipeline events are disabled.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.irq_pending_dummy_instr_* -comment {DummyInstructions=0; dummy instruction pipeline events are disabled.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.cp_rf_a_ecc_err uarch_cg.cp_rf_b_ecc_err uarch_cg.rf_ecc_err_cross -comment {RegFileECC=0; RF ECC error signals are tied 0.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.cp_icache_ecc_err uarch_cg.cp_icache_enable -comment {ICache=0 and ICacheECC=0; ICache logic is disabled.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.cp_mem_load_ecc_err uarch_cg.cp_mem_store_ecc_err -comment {MemECC=0; memory integrity error signals are tied 0.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.cp_lockstep_err uarch_cg.cp_rf_glitch_err uarch_cg.cp_pc_mismatch_err -comment {SecureIbex=0; lockstep and glitch security error monitors are disabled.}
exclude -type "core_ibex_fcov_if" -coveritem uarch_cg.cp_insn_trigger_enter_debug -comment {DbgTriggerEn=0; debug trigger matching is disabled.}
