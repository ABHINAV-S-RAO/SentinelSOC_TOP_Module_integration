// =============================================================================
// soc_basic_files.f
// Compilation filelist for exhaustive basic SoC testing (Clean, no ED25519)
// =============================================================================

// Include directories for Prim IP and Bender checkouts
+incdir+rtl/core/ibex_core/vendor/lowrisc_ip/dv/sv/dv_utils
+incdir+rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl
+incdir+rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl
+incdir+rtl/vendor/common_cells/include
+incdir+rtl/vendor/apb/include
+incdir+rtl/vendor/obi/include
+incdir+rtl/obi_wrapper
+incdir+rtl/peripheral/apb_uart

rtl/vendor/tech_cells_generic/src/rtl/tc_sram.sv
rtl/vendor/tech_cells_generic/src/rtl/tc_sram_impl.sv
rtl/vendor/tech_cells_generic/src/rtl/tc_clk.sv
// rtl/vendor/tech_cells_generic/src/deprecated/cluster_pwr_cells.sv
// rtl/vendor/tech_cells_generic/src/deprecated/generic_memory.sv
// rtl/vendor/tech_cells_generic/src/deprecated/generic_rom.sv
// rtl/vendor/tech_cells_generic/src/deprecated/pad_functional.sv
// rtl/vendor/tech_cells_generic/src/deprecated/pulp_buffer.sv
// rtl/vendor/tech_cells_generic/src/deprecated/pulp_pwr_cells.sv
rtl/vendor/tech_cells_generic/src/tc_pwr.sv
// rtl/vendor/tech_cells_generic/src/deprecated/pulp_clock_gating_async.sv
// rtl/vendor/tech_cells_generic/src/deprecated/cluster_clk_cells.sv
// rtl/vendor/tech_cells_generic/src/deprecated/pulp_clk_cells.sv
rtl/vendor/common_cells/src/binary_to_gray.sv
rtl/vendor/common_cells/src/cb_filter_pkg.sv
rtl/vendor/common_cells/src/cc_onehot.sv
rtl/vendor/common_cells/src/cdc_reset_ctrlr_pkg.sv
rtl/vendor/common_cells/src/cf_math_pkg.sv
rtl/vendor/common_cells/src/clk_int_div.sv
rtl/vendor/common_cells/src/credit_counter.sv
rtl/vendor/common_cells/src/delta_counter.sv
rtl/vendor/common_cells/src/ecc_pkg.sv
rtl/vendor/common_cells/src/edge_propagator_tx.sv
rtl/vendor/common_cells/src/exp_backoff.sv
rtl/vendor/common_cells/src/fifo_v3.sv
rtl/vendor/common_cells/src/gray_to_binary.sv
rtl/vendor/common_cells/src/heaviside.sv
rtl/vendor/common_cells/src/isochronous_4phase_handshake.sv
rtl/vendor/common_cells/src/isochronous_spill_register.sv
rtl/vendor/common_cells/src/lfsr.sv
rtl/vendor/common_cells/src/lfsr_16bit.sv
rtl/vendor/common_cells/src/lfsr_8bit.sv
rtl/vendor/common_cells/src/lossy_valid_to_stream.sv
rtl/vendor/common_cells/src/mv_filter.sv
rtl/vendor/common_cells/src/onehot_to_bin.sv
rtl/vendor/common_cells/src/plru_tree.sv
rtl/vendor/common_cells/src/passthrough_stream_fifo.sv
rtl/vendor/common_cells/src/popcount.sv
rtl/vendor/common_cells/src/ring_buffer.sv
rtl/vendor/common_cells/src/rr_arb_tree.sv
rtl/vendor/common_cells/src/rstgen_bypass.sv
rtl/vendor/common_cells/src/serial_deglitch.sv
rtl/vendor/common_cells/src/shift_reg.sv
rtl/vendor/common_cells/src/shift_reg_gated.sv
rtl/vendor/common_cells/src/spill_register_flushable.sv
rtl/vendor/common_cells/src/stream_demux.sv
rtl/vendor/common_cells/src/stream_filter.sv
rtl/vendor/common_cells/src/stream_fork.sv
rtl/vendor/common_cells/src/stream_join_dynamic.sv
rtl/vendor/common_cells/src/stream_mux.sv
rtl/vendor/common_cells/src/stream_throttle.sv
rtl/vendor/common_cells/src/sub_per_hash.sv
rtl/vendor/common_cells/src/sync.sv
rtl/vendor/common_cells/src/sync_wedge.sv
rtl/vendor/common_cells/src/unread.sv
rtl/vendor/common_cells/src/read.sv
rtl/vendor/common_cells/src/addr_decode_dync.sv
rtl/vendor/common_cells/src/boxcar.sv
rtl/vendor/common_cells/src/cdc_2phase.sv
rtl/vendor/common_cells/src/cdc_4phase.sv
rtl/vendor/common_cells/src/clk_int_div_static.sv
rtl/vendor/common_cells/src/trip_counter.sv
rtl/vendor/common_cells/src/addr_decode.sv
rtl/vendor/common_cells/src/addr_decode_napot.sv
rtl/vendor/common_cells/src/multiaddr_decode.sv
rtl/vendor/common_cells/src/cb_filter.sv
rtl/vendor/common_cells/src/cdc_fifo_2phase.sv
rtl/vendor/common_cells/src/counter.sv
rtl/vendor/common_cells/src/ecc_decode.sv
rtl/vendor/common_cells/src/ecc_encode.sv
rtl/vendor/common_cells/src/edge_detect.sv
rtl/vendor/common_cells/src/lzc.sv
rtl/vendor/common_cells/src/max_counter.sv
rtl/vendor/common_cells/src/rstgen.sv
rtl/vendor/common_cells/src/spill_register.sv
rtl/vendor/common_cells/src/stream_delay.sv
rtl/vendor/common_cells/src/stream_fifo.sv
rtl/vendor/common_cells/src/stream_fork_dynamic.sv
rtl/vendor/common_cells/src/stream_join.sv
rtl/vendor/common_cells/src/cdc_reset_ctrlr.sv
rtl/vendor/common_cells/src/cdc_fifo_gray.sv
rtl/vendor/common_cells/src/fall_through_register.sv
rtl/vendor/common_cells/src/id_queue.sv
rtl/vendor/common_cells/src/stream_to_mem.sv
rtl/vendor/common_cells/src/stream_arbiter_flushable.sv
rtl/vendor/common_cells/src/stream_fifo_optimal_wrap.sv
rtl/vendor/common_cells/src/stream_register.sv
rtl/vendor/common_cells/src/stream_xbar.sv
rtl/vendor/common_cells/src/cdc_fifo_gray_clearable.sv
rtl/vendor/common_cells/src/cdc_2phase_clearable.sv
rtl/vendor/common_cells/src/mem_to_banks_detailed.sv
rtl/vendor/common_cells/src/stream_arbiter.sv
rtl/vendor/common_cells/src/stream_omega_net.sv
rtl/vendor/common_cells/src/mem_to_banks.sv
// rtl/vendor/common_cells/src/deprecated/clock_divider_counter.sv
// rtl/vendor/common_cells/src/deprecated/clk_div.sv
// rtl/vendor/common_cells/src/deprecated/find_first_one.sv
// rtl/vendor/common_cells/src/deprecated/generic_LFSR_8bit.sv
// rtl/vendor/common_cells/src/deprecated/generic_fifo.sv
// rtl/vendor/common_cells/src/deprecated/prioarbiter.sv
// rtl/vendor/common_cells/src/deprecated/pulp_sync.sv
// rtl/vendor/common_cells/src/deprecated/pulp_sync_wedge.sv
// rtl/vendor/common_cells/src/deprecated/rrarbiter.sv
// rtl/vendor/common_cells/src/deprecated/clock_divider.sv
// rtl/vendor/common_cells/src/deprecated/fifo_v2.sv
// rtl/vendor/common_cells/src/deprecated/fifo_v1.sv
rtl/vendor/common_cells/src/edge_propagator_ack.sv
rtl/vendor/common_cells/src/edge_propagator.sv
rtl/vendor/common_cells/src/edge_propagator_rx.sv
rtl/vendor/apb/src/apb_pkg.sv
rtl/vendor/obi/src/obi_pkg.sv
rtl/vendor/obi/src/obi_rready_converter.sv
rtl/vendor/obi/src/apb_to_obi.sv
rtl/obi_wrapper/obi_to_apb.sv

// 1. Local Bender Files (All base dependencies, corrected to relative paths)

// 2. Ibex Packages and Primitives
rtl/core/ibex_core/rtl/ibex_pkg.sv
rtl/core/ibex_core/rtl/ibex_tracer_pkg.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl/prim_pkg.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_assert.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_util_pkg.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_count_pkg.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_count.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_pkg.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_22_16_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_22_16_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_64_57_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_64_57_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_hamming_22_16_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_hamming_22_16_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_hamming_39_32_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_hamming_39_32_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_hamming_72_64_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_hamming_72_64_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_mubi_pkg.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl/prim_ram_1p_pkg.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_ram_1p_adv.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_ram_1p_scr.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl/prim_ram_1p.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl/prim_clock_gating.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl/prim_buf.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl/prim_clock_mux2.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl/prim_flop.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim_generic/rtl/prim_and2.sv

// Shared lowRISC code
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_cipher_pkg.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_lfsr.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_inv_28_22_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_inv_28_22_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_inv_39_32_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_inv_39_32_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_inv_72_64_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_inv_72_64_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_prince.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_subst_perm.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_28_22_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_28_22_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_39_32_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_39_32_dec.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_72_64_enc.sv
rtl/core/ibex_core/vendor/lowrisc_ip/ip/prim/rtl/prim_secded_72_64_dec.sv

// 3. DIFT Modules
rtl/core/dift/ibex_dift_logic.sv
rtl/core/dift/ibex_dift_mem.sv
rtl/core/dift/ibex_dift_tmu.sv
rtl/core/dift/ibex_register_file_latch_tag.sv
rtl/obi_wrapper/dift_obi/dift_tag_sram_shim.sv
rtl/obi_wrapper/dift_obi/dift_obi_ctrl.sv

// 4. Ibex Core
-f rtl/core/ibex_core/rtl/ibex_core.f
// rtl/core/ibex_core/rtl/ibex_top_tracing.sv // Not used in basic SoC, causes missing tracer error
rtl/core/ibex_core/rtl/ibex_top.sv

// 5. OBI to APB Bridge

// 6. UART Submodule
rtl/peripheral/apb_uart/io_generic_fifo.sv
rtl/peripheral/apb_uart/uart_rx.sv
rtl/peripheral/apb_uart/uart_tx.sv
rtl/peripheral/apb_uart/uart_interrupt.sv
rtl/peripheral/apb_uart/apb_uart.sv

// 7. Basic SoC Top and Testbench
// Crypto Subsystem (SHA-512 & ED25519) -- current rtl/crypto sources (OTP public key).
// The old rtl/crypto/ed25519/ED25519/ copy (fpga_demo_top, key taken from the
// image) must NOT be compiled: same module names, and it is insecure.
rtl/crypto/SHA/sha512_pkg.sv
rtl/crypto/ALU/pseudo_mersenne.sv
rtl/crypto/ALU/multiplier.sv
rtl/crypto/ALU/alu.sv
rtl/crypto/ALU/alu_top.sv
rtl/crypto/SHA/sha512_msg_sched.sv
rtl/crypto/SHA/sha512_padder.sv
rtl/crypto/SHA/sha512_round.sv
rtl/crypto/SHA/sha512_top.sv
rtl/crypto/ed/reg_file.sv
rtl/crypto/ed/micro_seq.sv
rtl/crypto/ed/master_fsm.sv
rtl/crypto/ed/top_ed25519.sv
rtl/crypto/otp.sv
rtl/crypto/top_most.sv
rtl/soc/soc_clk_gate.sv
rtl/soc/soc_clk_rst_ctrl.sv
rtl/soc/soc_secure_boot.sv
rtl/soc/soc_recovery.sv
rtl/obi_wrapper/obi_cut.sv
rtl/soc/final_soc_top.sv
verif/soc_verif/basic_soc_if.sv
verif/soc_verif/basic_soc_uvm_pkg.sv
verif/soc_verif/basic_soc_uvm_top.sv
