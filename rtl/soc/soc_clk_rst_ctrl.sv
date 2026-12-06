// SentinelSoC Clock & Reset Controller (CCU + Reset Sequencer)
// APB Base: 0x1050_4000 (4 KB window)
//   0x000: CLK_EN     (RW) [0]=clk_crypto_en, [1]=clk_qspi_en (reset = 2'b11)
//                      [0] reads the EFFECTIVE crypto enable (0 once locked off)
//   0x004: RST_STATUS (RO) [0]=last_rst_was_ndm, [5:1]=stage reset states
//
// Bring-up phases:
//   Phase 1 (STAGGERED_RST = 0): clock gating only. The reset outputs simply
//     follow sys_rst_ni (the SoC's existing rst_ni & ~ndmreset) and the CLK_EN
//     register / crypto divider are reset by sys_rst_ni, so reset behaviour of
//     the SoC is unchanged.
//   Phase 2 (STAGGERED_RST = 1): the staggered reset sequencer drives the
//     reset outputs and the register/divider resets.
//
// Crypto clock: pulse-style divide (one clk_i pulse every CRYPTO_CLK_DIV
// cycles, any N >= 1) through an ICG -> fully synchronous to clk_i, no CDC.
// crypto_ce_o is the same enable that feeds the ICG: a consumer that talks to
// the crypto domain may present an access only in a cycle where crypto_ce_o=1;
// the engine then sees a clock edge at the very next clk_i edge.
//
// LOCK_CRYPTO_ON_BOOT = 1: once boot_done_i is set the crypto clock is forced
// OFF and software cannot re-enable it (verified firmware must not run the
// verifier again). POR / ndmreset clear boot_done and re-enable the clock.

// Module Accountability: Vibhu
// Verified on Xcelium (unit TB + full-chip / secure-boot / DIFT / VIP regressions)

module soc_clk_rst_ctrl #(
  parameter int unsigned CRYPTO_CLK_DIV      = 1,    // clk_crypto = clk_i / N (pulse-gated, N >= 1)
  parameter int unsigned WAIT_OSC_CYCLES     = 4,    // Override to ~5000 for silicon
  parameter int unsigned RST_STAGE_DELAY     = 4,    // Cycles between reset stages
  parameter bit          LOCK_CRYPTO_ON_BOOT = 1'b1, // 1 = crypto clock forced off after boot_done
  parameter bit          STAGGERED_RST       = 1'b0  // 0 = phase 1 (clock gating only), 1 = phase 2
) (
  // Root Inputs
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic        sys_rst_ni,     // SoC system reset (rst_ni & ~ndmreset); used when STAGGERED_RST=0
  input  logic        ndmreset_i,
  input  logic        boot_done_i,
  input  logic        test_en_i,

  // APB Slave Interface (0x1050_4000)
  input  logic [11:0] paddr_i,
  input  logic [31:0] pwdata_i,
  input  logic        pwrite_i,
  input  logic        psel_i,
  input  logic        penable_i,
  output logic [31:0] prdata_o,
  output logic        pready_o,
  output logic        pslverr_o,

  // Clock Outputs
  output logic        clk_sys_o,
  output logic        clk_qspi_o,
  output logic        clk_crypto_o,
  output logic        crypto_ce_o,       // crypto clock-edge-next-cycle enable (see header)
  output logic        clk_qspi_en_o,     // effective QSPI enable (APB guard in the SoC top)
  output logic        clk_crypto_en_o,   // effective crypto enable

  // Reset Outputs (Active-Low, Async Assert, Sync Deassert)
  output logic        por_rst_no,
  output logic        rst_interconnect_no,
  output logic        rst_mem_dift_no,
  output logic        rst_crypto_no,
  output logic        rst_periph_no,
  output logic        rst_cpu_no
);

  // ---------------------------------------------------------------------------
  // 1. Cold POR 2-FF Reset Synchronizer
  // ---------------------------------------------------------------------------
  logic [1:0] por_sync_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      por_sync_q <= 2'b00;
    end else begin
      por_sync_q <= {por_sync_q[0], 1'b1};
    end
  end

  assign por_rst_no = test_en_i ? rst_ni : por_sync_q[1];

  // ---------------------------------------------------------------------------
  // 2. Staggered Reset Sequencer FSM
  // ---------------------------------------------------------------------------
  typedef enum logic [2:0] {
    ST_WAIT_OSC         = 3'd0,
    ST_RST_INTERCONNECT = 3'd1,
    ST_RST_MEM_DIFT     = 3'd2,
    ST_RST_CRYPTO       = 3'd3,
    ST_RST_PERIPH       = 3'd4,
    ST_RST_CPU          = 3'd5,
    ST_RUN              = 3'd6
  } rst_state_e;

  rst_state_e  rst_state_q;
  logic [15:0] delay_cnt_q;
  logic        last_rst_was_ndm_q;

  logic rst_interconnect_q;
  logic rst_mem_dift_q;
  logic rst_crypto_q;
  logic rst_periph_q;
  logic rst_cpu_q;

  always_ff @(posedge clk_i or negedge por_rst_no) begin
    if (!por_rst_no) begin
      rst_state_q        <= ST_WAIT_OSC;
      delay_cnt_q        <= 16'd0;
      last_rst_was_ndm_q <= 1'b0;
      rst_interconnect_q <= 1'b0;
      rst_mem_dift_q     <= 1'b0;
      rst_crypto_q       <= 1'b0;
      rst_periph_q       <= 1'b0;
      rst_cpu_q          <= 1'b0;
    end else if (ndmreset_i) begin
      // Debugger warm reset: re-assert all 5 system resets, skip osc wait
      rst_state_q        <= ST_RST_INTERCONNECT;
      delay_cnt_q        <= 16'd0;
      last_rst_was_ndm_q <= 1'b1;
      rst_interconnect_q <= 1'b0;
      rst_mem_dift_q     <= 1'b0;
      rst_crypto_q       <= 1'b0;
      rst_periph_q       <= 1'b0;
      rst_cpu_q          <= 1'b0;
    end else begin
      case (rst_state_q)
        ST_WAIT_OSC: begin
          if (WAIT_OSC_CYCLES <= 1 || delay_cnt_q >= 16'(WAIT_OSC_CYCLES - 1)) begin
            delay_cnt_q <= 16'd0;
            rst_state_q <= ST_RST_INTERCONNECT;
          end else begin
            delay_cnt_q <= delay_cnt_q + 16'd1;
          end
        end

        ST_RST_INTERCONNECT: begin
          rst_interconnect_q <= 1'b1;
          if (RST_STAGE_DELAY <= 1 || delay_cnt_q >= 16'(RST_STAGE_DELAY - 1)) begin
            delay_cnt_q <= 16'd0;
            rst_state_q <= ST_RST_MEM_DIFT;
          end else begin
            delay_cnt_q <= delay_cnt_q + 16'd1;
          end
        end

        ST_RST_MEM_DIFT: begin
          rst_mem_dift_q <= 1'b1;
          if (RST_STAGE_DELAY <= 1 || delay_cnt_q >= 16'(RST_STAGE_DELAY - 1)) begin
            delay_cnt_q <= 16'd0;
            rst_state_q <= ST_RST_CRYPTO;
          end else begin
            delay_cnt_q <= delay_cnt_q + 16'd1;
          end
        end

        ST_RST_CRYPTO: begin
          rst_crypto_q <= 1'b1;
          if (RST_STAGE_DELAY <= 1 || delay_cnt_q >= 16'(RST_STAGE_DELAY - 1)) begin
            delay_cnt_q <= 16'd0;
            rst_state_q <= ST_RST_PERIPH;
          end else begin
            delay_cnt_q <= delay_cnt_q + 16'd1;
          end
        end

        ST_RST_PERIPH: begin
          rst_periph_q <= 1'b1;
          if (RST_STAGE_DELAY <= 1 || delay_cnt_q >= 16'(RST_STAGE_DELAY - 1)) begin
            delay_cnt_q <= 16'd0;
            rst_state_q <= ST_RST_CPU;
          end else begin
            delay_cnt_q <= delay_cnt_q + 16'd1;
          end
        end

        ST_RST_CPU: begin
          rst_cpu_q   <= 1'b1;
          delay_cnt_q <= 16'd0;
          rst_state_q <= ST_RUN;
        end

        ST_RUN: begin
          // All domains released; stay here until POR or ndmreset_i
        end

        default: begin
          rst_state_q <= ST_WAIT_OSC;
        end
      endcase
    end
  end

  // DFT scan bypass on all reset outputs
  assign rst_interconnect_no = test_en_i ? rst_ni : (STAGGERED_RST ? rst_interconnect_q : sys_rst_ni);
  assign rst_mem_dift_no     = test_en_i ? rst_ni : (STAGGERED_RST ? rst_mem_dift_q     : sys_rst_ni);
  assign rst_crypto_no       = test_en_i ? rst_ni : (STAGGERED_RST ? rst_crypto_q       : sys_rst_ni);
  assign rst_periph_no       = test_en_i ? rst_ni : (STAGGERED_RST ? rst_periph_q       : sys_rst_ni);
  assign rst_cpu_no          = test_en_i ? rst_ni : (STAGGERED_RST ? rst_cpu_q          : sys_rst_ni);

  // Reset used by the CLK_EN register and the crypto divider
  logic rst_clkreg_n, rst_clkdiv_n;
  assign rst_clkreg_n = test_en_i ? rst_ni : (STAGGERED_RST ? rst_interconnect_q : sys_rst_ni);
  assign rst_clkdiv_n = test_en_i ? rst_ni : (STAGGERED_RST ? por_rst_no         : sys_rst_ni);

  // ---------------------------------------------------------------------------
  // 3. APB Slave Registers (0x1050_4000)
  // ---------------------------------------------------------------------------
  localparam logic [11:0] REG_CLK_EN     = 12'h000;
  localparam logic [11:0] REG_RST_STATUS = 12'h004;

  logic clk_crypto_en_q;
  logic clk_qspi_en_q;
  logic apb_wr_fire;

  assign apb_wr_fire = psel_i && penable_i && pwrite_i;

  // Crypto clock is forced off after boot_done when locked
  logic crypto_locked_off;
  assign crypto_locked_off = LOCK_CRYPTO_ON_BOOT && boot_done_i;
  assign clk_crypto_en_o   = clk_crypto_en_q & ~crypto_locked_off;
  assign clk_qspi_en_o     = clk_qspi_en_q;

  // Both POR and ndmreset re-enable all clocks
  always_ff @(posedge clk_i or negedge rst_clkreg_n) begin
    if (!rst_clkreg_n) begin
      clk_crypto_en_q <= 1'b1;
      clk_qspi_en_q   <= 1'b1;
    end else if (apb_wr_fire && (paddr_i == REG_CLK_EN)) begin
      if (!crypto_locked_off) begin
        clk_crypto_en_q <= pwdata_i[0];
      end
      clk_qspi_en_q <= pwdata_i[1];
    end
  end

  // APB Read & Error Logic
  assign pready_o = 1'b1;

  always_comb begin
    prdata_o  = 32'h0;
    pslverr_o = 1'b0;

    if (psel_i) begin
      case (paddr_i)
        REG_CLK_EN: begin
          prdata_o = {30'h0, clk_qspi_en_q, clk_crypto_en_o};
        end

        REG_RST_STATUS: begin
          prdata_o = {26'h0,
                      rst_cpu_no,
                      rst_periph_no,
                      rst_crypto_no,
                      rst_mem_dift_no,
                      rst_interconnect_no,
                      last_rst_was_ndm_q};
          if (pwrite_i) begin
            pslverr_o = 1'b1; // Read-only register
          end
        end

        default: begin
          pslverr_o = 1'b1;   // Unmapped offset
        end
      endcase
    end
  end

  // ---------------------------------------------------------------------------
  // 4. Clock Distribution, Optional Crypto Divider & ICG Cells
  // ---------------------------------------------------------------------------
  assign clk_sys_o = clk_i;

  // QSPI Clock Gate
  soc_clk_gate u_icg_qspi (
    .clk_i     ( clk_i         ),
    .en_i      ( clk_qspi_en_q ),
    .test_en_i ( test_en_i     ),
    .clk_o     ( clk_qspi_o    )
  );

  // Crypto clock: pulse divider (one clk_i pulse every CRYPTO_CLK_DIV cycles)
  // gated by the effective enable. Synchronous to clk_i (no generated clock).
  logic ce_div;

  if (CRYPTO_CLK_DIV <= 1) begin : g_crypto_div1
    assign ce_div = 1'b1;
  end else begin : g_crypto_divn
    logic [$clog2(CRYPTO_CLK_DIV)-1:0] div_cnt_q;
    always_ff @(posedge clk_i or negedge rst_clkdiv_n) begin
      if (!rst_clkdiv_n)                        div_cnt_q <= '0;
      else if (div_cnt_q == CRYPTO_CLK_DIV - 1) div_cnt_q <= '0;
      else                                      div_cnt_q <= div_cnt_q + 1'b1;
    end
    assign ce_div = (div_cnt_q == CRYPTO_CLK_DIV - 1);
  end

  assign crypto_ce_o = ce_div & clk_crypto_en_o;

  soc_clk_gate u_icg_crypto (
    .clk_i     ( clk_i        ),
    .en_i      ( crypto_ce_o  ),
    .test_en_i ( test_en_i    ),
    .clk_o     ( clk_crypto_o )
  );

endmodule
