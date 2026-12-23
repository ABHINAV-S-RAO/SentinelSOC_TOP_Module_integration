`timescale 1ns/1ps
// =============================================================================
// tb_ed25519_ref.sv -- self-checking crypto-engine testbench driven by the
// independent software model (rtl/crypto/ref/ed25519_ref.py).
//
// Each vector in vectors.mem is run from a fresh reset: OTP is programmed with
// the public key, R/S/MSG_LEN/CTRL.start are written and the message words are
// fed behind STATUS.ready, exactly like tb_top_most_firmware. signature_valid
// is compared with the model's verdict. Any mismatch, timeout or boot_active
// error fails the run.
//
// Run from the repo root (see rtl/crypto/ref/README or the session notes):
//   +VECFILE=<path>  vector file (default rtl/crypto/ref/vectors.mem)
//   +VEC_START=<n>   first vector index (default 0)
//   +VEC_MAX=<n>     number of vectors   (default all)
//   +VERBOSE         one line per vector
//
// Cycle counts are in engine-clock (clk) cycles, NOT clk_i cycles: in the SoC
// the engine clock is one clk_i pulse every CRYPTO_CLK_DIV (=2) clk_i cycles.
//   cyc_ed    : dut.ed_start -> verify_done (Ed25519 core only)
//   cyc_total : CTRL.start write -> verify_done (includes the TB's message
//               feed pacing, so it is NOT a fixed-condition metric)
// =============================================================================
module tb_ed25519_ref;

    localparam int NCAT        = 20;
    localparam int MAX_MSG_W   = 4096;
    localparam int TIMEOUT_CYC = 5_000_000;

    logic        clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    logic        csr_req_i = 0, csr_we_i = 0;
    logic [ 3:0] csr_be_i  = 4'hF;
    logic [31:0] csr_addr_i = 0, csr_wdata_i = 0;
    logic        csr_gnt_o, csr_rvalid_o, csr_err_o;
    logic [31:0] csr_rdata_o;
    logic        start_verify = 0;
    logic [2:0]  otp_addr;
    logic        otp_rd_en;
    logic [31:0] otp_data;
    logic        boot_active, verify_done, sig_valid;

    localparam logic [11:0] CTRL_OFF   = 12'h000;
    localparam logic [11:0] STATUS_OFF = 12'h004;
    localparam logic [11:0] MSGLEN_OFF = 12'h008;
    localparam logic [11:0] RIN_OFF    = 12'h00C;
    localparam logic [11:0] SIN_OFF    = 12'h010;
    localparam logic [11:0] DATAIN_OFF = 12'h014;
    localparam int ST_READY = 1;

    top_most dut (
        .clk(clk), .rst_n(rst_n),
        .csr_req_i(csr_req_i), .csr_we_i(csr_we_i), .csr_be_i(csr_be_i),
        .csr_addr_i(csr_addr_i), .csr_wdata_i(csr_wdata_i),
        .csr_gnt_o(csr_gnt_o), .csr_rvalid_o(csr_rvalid_o),
        .csr_rdata_o(csr_rdata_o), .csr_err_o(csr_err_o),
        .start_verify_i(start_verify),
        .otp_addr_o(otp_addr), .otp_rd_en_o(otp_rd_en), .otp_data_i(otp_data),
        .boot_active_o(boot_active),
        .verify_done_o(verify_done), .signature_valid_o(sig_valid)
    );

    logic       otp_prog_en = 0, otp_prog_data = 0, otp_test_mode = 0;
    logic [8:0] otp_prog_addr = 0;
    otp #(.RD_ADDRW(3), .PUB_KEY_BITS(256)) u_otp (
        .clk(clk), .rst(~rst_n), .boot_active(boot_active),
        .rd_en(otp_rd_en), .rd_addr(otp_addr), .rd_data(otp_data),
        .prog_en(otp_prog_en), .prog_addr(otp_prog_addr),
        .prog_data(otp_prog_data), .test_mode(otp_test_mode), .otp_lock()
    );

    // ---- cycle counter and Ed25519-core start marker ------------------------
    longint unsigned cyc = 0, cyc_ed_start = 0;
    logic            ed_seen = 0;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (dut.ed_start && !ed_seen) begin
            ed_seen      <= 1;
            cyc_ed_start <= cyc;
        end
    end

`ifdef WHITEBOX
    // ---- white-box probes (engine clock) -------------------------------------
    // mult_kicks : number of 256x256 multiplies started (cost model for multiplier changes)
    // bad_z_wr   : writes to reg 6 or 22 whose value is not exactly 1 (Z of an affine point)
    longint unsigned mult_kicks = 0, bad_z_wr = 0, z_wr = 0, mult_kicks_prev = 0, mk_first = 0, mk_max = 0;
    always @(posedge dut.u_ed.clk) begin
        if (dut.u_ed.mult_kick) mult_kicks <= mult_kicks + 1;
        if (dut.u_ed.final_we && (dut.u_ed.final_dest_sel == 5'd6 || dut.u_ed.final_dest_sel == 5'd22)) begin
            z_wr <= z_wr + 1;
            if (dut.u_ed.reg_write_data !== 256'd1) bad_z_wr <= bad_z_wr + 1;
        end
    end
`endif

`ifdef TRACE
    // ---- write trace (equivalence check against the pre-optimisation engine) --
    // One line per verification: number of register-file writes (regs 6/22 excluded,
    // they are constant 1 in the optimised design) and a 64-bit hash of (dest, data)
    // in write order. Timing is not part of the hash, only the sequence of values.
    longint unsigned tr_n = 0, tr_idx = 0, tr_n_nx;
    logic [63:0]     tr_h = 64'hCBF29CE484222325, tr_h_nx;
    logic            tr_done_q = 0;
    always @(posedge dut.u_ed.clk) begin
        tr_n_nx = tr_n;
        tr_h_nx = tr_h;
        if (dut.u_ed.final_we && dut.u_ed.final_dest_sel != 5'd6 && dut.u_ed.final_dest_sel != 5'd22) begin
            tr_n_nx = tr_n + 1;
            tr_h_nx = (tr_h ^ dut.u_ed.reg_write_data[255:192] ^ dut.u_ed.reg_write_data[191:128]
                            ^ dut.u_ed.reg_write_data[127:64]  ^ dut.u_ed.reg_write_data[63:0]
                            ^ {59'd0, dut.u_ed.final_dest_sel}) * 64'h100000001B3 + 64'd1;
        end
        tr_done_q <= dut.u_ed.verify_done;
        if (dut.u_ed.verify_done && !tr_done_q) begin
            $display("TRACE %0d writes=%0d hash=%016h valid=%0d reject=%0d", tr_idx, tr_n_nx, tr_h_nx,
                     dut.u_ed.signature_valid, dut.u_ed.u_fsm.reject_flag);
            tr_idx <= tr_idx + 1;
            tr_n   <= 0;
            tr_h   <= 64'hCBF29CE484222325;
        end else begin
            tr_n <= tr_n_nx;
            tr_h <= tr_h_nx;
        end
    end
`endif

    // ---- CSR primitives (same timing as tb_top_most_firmware) ---------------
    task automatic csr_write(input logic [11:0] addr, input logic [31:0] data,
                             input logic with_start = 1'b0);
        @(negedge clk);
        csr_req_i = 1; csr_we_i = 1; csr_addr_i = {20'h0, addr}; csr_wdata_i = data;
        start_verify = with_start;       // wrapper pulses start_verify with CTRL.start
        @(negedge clk);
        csr_req_i = 0; csr_we_i = 0; start_verify = 0;
    endtask

    task automatic csr_read(input logic [11:0] addr, output logic [31:0] data);
        @(negedge clk);
        csr_req_i = 1; csr_we_i = 0; csr_addr_i = {20'h0, addr};
        @(negedge clk);
        data = csr_rdata_o;
        csr_req_i = 0;
    endtask

    task automatic do_reset();
        @(negedge clk); rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;                       // release at negedge (otp sync reset)
        repeat (2) @(posedge clk);
        ed_seen = 0;
    endtask

    task automatic program_otp(input logic [31:0] w [0:7]);
        otp_test_mode = 1;
        for (int i = 0; i < 8; i++)
            for (int b = 0; b < 32; b++) begin
                @(negedge clk);
                otp_prog_en = 1; otp_prog_addr = i * 32 + b; otp_prog_data = w[i][b];
            end
        @(negedge clk); otp_prog_en = 0;
        @(negedge clk); otp_prog_en = 1; otp_prog_addr = 9'h1FF; otp_prog_data = 1;  // lock
        @(negedge clk); otp_prog_en = 0; otp_test_mode = 0;
        repeat (3) @(posedge clk);
    endtask

    function automatic string cat_name(input int c);
        case (c)
            0: return "RFC8032";        1: return "EMPTY_ENGINE";
            2: return "VALID_BOUNDARY"; 3: return "VALID_RANDOM";
            4: return "FLIP_R";         5: return "FLIP_S";
            6: return "FLIP_MSG";       7: return "FLIP_A";
            8: return "WRONG_KEY";      9: return "S_GE_L";
            10: return "NONCANON_A";    11: return "NONCANON_R";
            12: return "XZERO_SIGN_A";  13: return "XZERO_SIGN_R";
            14: return "INVALID_PT_A";  15: return "INVALID_PT_R";
            16: return "SMALL_ORDER_A";
            17: return "WYCHEPROOF_VALID";   18: return "WYCHEPROOF_INVALID";
            19: return "WYCHEPROOF_ACCEPT";  default: return "?";
        endcase
    endfunction

    // ---- vector storage and statistics --------------------------------------
    logic [31:0] a_w [0:7], r_w [0:7], s_w [0:7];
    logic [31:0] msg_w [0:MAX_MSG_W-1];

    int cat_n [0:NCAT-1], cat_fail [0:NCAT-1];
    int n_vec = 0, n_pos = 0, n_neg = 0, n_fail = 0, n_timeout = 0, n_boot_err = 0;
    longint unsigned ed_min = 64'hFFFF_FFFF_FFFF_FFFF, ed_max = 0, ed_sum = 0;
    longint unsigned tot_max = 0;   // max clk_i cycles for the whole CSR sequence (start -> verify_done)
    longint unsigned ed_first = 0;

    initial begin
        string       vecfile;
        int          fd, code, start_idx, max_vec, idx;
        logic [31:0] exp_w, cat_w, m_w, status;
        longint unsigned t0, t_done, cyc_ed, cyc_total;
        bit          verbose, timed_out;

        vecfile = "rtl/crypto/ref/vectors.mem";
        void'($value$plusargs("VECFILE=%s", vecfile));
        if (!$value$plusargs("VEC_START=%d", start_idx)) start_idx = 0;
        if (!$value$plusargs("VEC_MAX=%d",   max_vec))   max_vec   = 1 << 30;
        verbose = $test$plusargs("VERBOSE");
        for (int c = 0; c < NCAT; c++) begin cat_n[c] = 0; cat_fail[c] = 0; end

        fd = $fopen(vecfile, "r");
        if (fd == 0) $fatal(1, "Cannot open %s (run from repo root)", vecfile);
        $display("==== tb_ed25519_ref: vectors=%s start=%0d max=%0d ====",
                 vecfile, start_idx, max_vec);

        idx = 0;
        while (!$feof(fd)) begin
            code = $fscanf(fd, "%h\n", exp_w);
            if (code != 1) break;
            code = $fscanf(fd, "%h\n", cat_w);
            code = $fscanf(fd, "%h\n", m_w);
            if (m_w > MAX_MSG_W) $fatal(1, "vector %0d: message too long", idx);
            for (int i = 0; i < 8; i++) code = $fscanf(fd, "%h\n", a_w[i]);
            for (int i = 0; i < 8; i++) code = $fscanf(fd, "%h\n", r_w[i]);
            for (int i = 0; i < 8; i++) code = $fscanf(fd, "%h\n", s_w[i]);
            for (int i = 0; i < m_w; i++) code = $fscanf(fd, "%h\n", msg_w[i]);

            if (idx >= start_idx && n_vec < max_vec) begin
                // ---- run one vector from a fresh reset ----
                do_reset();
                program_otp(a_w);
                for (int i = 0; i < 8; i++) csr_write(RIN_OFF, r_w[i]);
                for (int i = 0; i < 8; i++) csr_write(SIN_OFF, s_w[i]);
                csr_write(MSGLEN_OFF, 16 + m_w);
                t0 = cyc;
                csr_write(CTRL_OFF, 32'h1, 1'b1);
                for (int i = 0; i < m_w; i++) begin
                    csr_read(STATUS_OFF, status);
                    while (!status[ST_READY]) csr_read(STATUS_OFF, status);
                    csr_write(DATAIN_OFF, msg_w[i]);
                end
                timed_out = 0;
                while (!verify_done) begin
                    @(posedge clk);
                    if (cyc - t0 > TIMEOUT_CYC) begin timed_out = 1; break; end
                end
                t_done    = cyc;
                @(posedge clk);
                cyc_total = t_done - t0;
                cyc_ed    = t_done - cyc_ed_start;

                n_vec++;
                cat_n[cat_w]++;
                if (exp_w[0]) n_pos++; else n_neg++;
                if (timed_out) begin
                    n_timeout++; n_fail++; cat_fail[cat_w]++;
                    $display("FAIL idx=%0d %s: TIMEOUT waiting for verify_done", idx, cat_name(cat_w));
                end else begin
                    if (boot_active) begin
                        n_boot_err++; n_fail++; cat_fail[cat_w]++;
                        $display("FAIL idx=%0d %s: boot_active still high after verify_done", idx, cat_name(cat_w));
                    end else if (sig_valid !== exp_w[0]) begin
                        n_fail++; cat_fail[cat_w]++;
                        $display("FAIL idx=%0d %s: expected valid=%0d, RTL valid=%0d",
                                 idx, cat_name(cat_w), exp_w[0], sig_valid);
`ifdef WHITEBOX
                    end else if (cat_w >= 9 && cat_w <= 15 && !dut.u_ed.u_fsm.reject_flag) begin
                        // Categories 9..15 are all rejected by an RFC 8032 input check
                        // (S>=L, non-canonical y, x=0+sign, invalid point): the check itself
                        // must have fired, not just the final equation.
                        n_fail++; cat_fail[cat_w]++;
                        $display("FAIL idx=%0d %s: verdict ok but reject_flag not set (input check missing)",
                                 idx, cat_name(cat_w));
`endif
                    end else if (verbose)
                        $display("ok   idx=%0d %s M=%0d valid=%0d cyc_ed=%0d", idx, cat_name(cat_w), m_w, sig_valid, cyc_ed);
                    if (n_vec == 1) ed_first = cyc_ed;
                    if (cyc_ed < ed_min) ed_min = cyc_ed;
                    if (cyc_ed > ed_max) ed_max = cyc_ed;
                    if (cyc_total > tot_max) tot_max = cyc_total;
                    ed_sum += cyc_ed;
                end
            end
            idx++;
        end
        $fclose(fd);

        $display("---------------------------------------------------------------");
        $display("%-16s %6s %6s", "category", "run", "fail");
        for (int c = 0; c < NCAT; c++)
            if (cat_n[c] != 0) $display("%-16s %6d %6d", cat_name(c), cat_n[c], cat_fail[c]);
        $display("---------------------------------------------------------------");
        $display("vectors run: %0d (expect-accept %0d, expect-reject %0d)", n_vec, n_pos, n_neg);
        $display("failures: %0d (timeouts %0d, boot_active %0d)", n_fail, n_timeout, n_boot_err);
`ifdef WHITEBOX
        if (n_vec != 0)
            $display("whitebox: multiplies per verification avg=%0d (total %0d over %0d vectors); reg6/22 writes=%0d, not-equal-to-1=%0d",
                     mult_kicks / n_vec, mult_kicks, n_vec, z_wr, bad_z_wr);
`endif
        $display("cyc_total max (clk_i cycles, CSR start -> verify_done; boot watchdog = 2,000,000 clk_i): %0d", tot_max);
        if (n_vec != 0 && n_vec != n_timeout)
            $display("cyc_ed (engine-clock cycles, ed_start->verify_done): first=%0d min=%0d max=%0d avg=%0d",
                     ed_first, ed_min, ed_max, ed_sum / (n_vec - n_timeout));
        if (n_vec == 0) begin
            $display("TESTS FAILED: no vectors were run");
            $fatal(1, "no vectors run");
        end else if (n_fail == 0)
            $display("ALL TESTS PASSED");
        else begin
            $display("TESTS FAILED: %0d of %0d vectors disagree with the software model", n_fail, n_vec);
            $fatal(1, "RTL disagrees with reference model");
        end
        $finish;
    end

endmodule
