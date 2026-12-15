# JasperGold UNR script for SentinelSOC ibex_core (RV32Zca + DIFT)
# Uses exact JASPER2022 check_unr + database -export_unicov commands.

set REPO $::env(REPO_ROOT)
set PRJ_DIR "$REPO/rtl/core/ibex_core"
set LOWRISC_IP_DIR "$PRJ_DIR/vendor/lowrisc_ip"
set DIFT_DIR "$REPO/rtl/core/dift"
set COV_MODEL $::env(COV_MODEL_DIR)
set CCF_FILE $::env(CCF_FILE)

check_unr -init -coverage {block expr} -covdb $COV_MODEL

analyze -sv12 \
  +define+RVFI \
  +define+DIFT \
  +incdir+$LOWRISC_IP_DIR/ip/prim/rtl \
  +incdir+$LOWRISC_IP_DIR/dv/sv/dv_utils \
  +incdir+$PRJ_DIR/rtl \
  $LOWRISC_IP_DIR/ip/prim_generic/rtl/prim_pkg.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_assert.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_util_pkg.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_count_pkg.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_count.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_pkg.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_mubi_pkg.sv \
  $LOWRISC_IP_DIR/ip/prim_generic/rtl/prim_ram_1p_pkg.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_ram_1p_adv.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_ram_1p_scr.sv \
  $LOWRISC_IP_DIR/ip/prim_generic/rtl/prim_ram_1p.sv \
  $LOWRISC_IP_DIR/ip/prim_generic/rtl/prim_clock_gating.sv \
  $LOWRISC_IP_DIR/ip/prim_generic/rtl/prim_buf.sv \
  $LOWRISC_IP_DIR/ip/prim_generic/rtl/prim_clock_mux2.sv \
  $LOWRISC_IP_DIR/ip/prim_generic/rtl/prim_flop.sv \
  $LOWRISC_IP_DIR/ip/prim_generic/rtl/prim_and2.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_cipher_pkg.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_lfsr.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_prince.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_subst_perm.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_28_22_enc.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_28_22_dec.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_39_32_enc.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_39_32_dec.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_72_64_enc.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_72_64_dec.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_inv_28_22_enc.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_inv_28_22_dec.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_inv_39_32_enc.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_inv_39_32_dec.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_inv_72_64_enc.sv \
  $LOWRISC_IP_DIR/ip/prim/rtl/prim_secded_inv_72_64_dec.sv \
  $PRJ_DIR/rtl/ibex_pkg.sv \
  $PRJ_DIR/rtl/ibex_alu.sv \
  $PRJ_DIR/rtl/ibex_branch_predict.sv \
  $PRJ_DIR/rtl/ibex_compressed_decoder.sv \
  $PRJ_DIR/rtl/ibex_controller.sv \
  $PRJ_DIR/rtl/ibex_csr.sv \
  $PRJ_DIR/rtl/ibex_cs_registers.sv \
  $PRJ_DIR/rtl/ibex_counter.sv \
  $PRJ_DIR/rtl/ibex_decoder.sv \
  $PRJ_DIR/rtl/ibex_dummy_instr.sv \
  $PRJ_DIR/rtl/ibex_ex_block.sv \
  $PRJ_DIR/rtl/ibex_wb_stage.sv \
  $PRJ_DIR/rtl/ibex_id_stage.sv \
  $PRJ_DIR/rtl/ibex_icache.sv \
  $PRJ_DIR/rtl/ibex_if_stage.sv \
  $PRJ_DIR/rtl/ibex_load_store_unit.sv \
  $PRJ_DIR/rtl/ibex_multdiv_slow.sv \
  $PRJ_DIR/rtl/ibex_multdiv_fast.sv \
  $PRJ_DIR/rtl/ibex_prefetch_buffer.sv \
  $PRJ_DIR/rtl/ibex_fetch_fifo.sv \
  $PRJ_DIR/rtl/ibex_register_file_ff.sv \
  $PRJ_DIR/rtl/ibex_pmp.sv \
  $PRJ_DIR/rtl/ibex_core.sv \
  $DIFT_DIR/ibex_dift_logic.sv \
  $DIFT_DIR/ibex_dift_tmu.sv \
  $DIFT_DIR/ibex_register_file_latch_tag.sv

elaborate -top ibex_core \
  -parameter PMPEnable 0 \
  -parameter PMPGranularity 0 \
  -parameter PMPNumRegions 4 \
  -parameter MHPMCounterNum 0 \
  -parameter MHPMCounterWidth 40 \
  -parameter RV32E 0 \
  -parameter RV32M 2 \
  -parameter RV32B 0 \
  -parameter RV32ZC 0 \
  -parameter BranchTargetALU 0 \
  -parameter WritebackStage 1 \
  -parameter ICache 0 \
  -parameter ICacheECC 0 \
  -parameter BranchPredictor 0 \
  -parameter DbgTriggerEn 0 \
  -parameter ResetAll 0 \
  -parameter SecureIbex 0 \
  -parameter DummyInstructions 0 \
  -parameter RegFileECC 0 \
  -parameter MemECC 0

clock clk_i
reset ~rst_ni

check_unr -setup
set_prove_time_limit 5m
check_unr -prove -all

catch {
  set unr_list [check_unr -list -type unreachable]
  set fh [open "[pwd]/unr_unreachable.txt" w]
  puts $fh $unr_list
  close $fh
}

database -init_unicov -app {unr} -coverage {b e} -work_dir [pwd]/cov_unr -scope coverage -test unr_proven -overwrite -clean_work_dir -covfile $CCF_FILE
database -export_unicov
exit
