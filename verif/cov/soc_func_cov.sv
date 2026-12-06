// =============================================================================
// soc_func_cov.sv -- SoC functional coverage (checklist 6.15)
//
// Bound into final_soc_top (bind at the bottom of this file), so every
// testbench that contains the chip feeds it: the UVM tests (no-core and
// core) and the plain full_soc / debugger benches. With COV=1 regress.sh
// merges all runs; the per-test numbers also print at the end of each log
// ("[FCOV] ...").
//
// Three groups, sampled on the core's own buses (core side of the DIFT
// controller; in no-core mode these are the nets the UVM agent forces):
//   cg_addr   address map: every region read and written, and every kind of
//             defined error response (unmapped, APB hole, BUF, BootROM write,
//             privileged CSR denied, ISRAM write locked, CLINT/PLIC bad
//             offset), plus instruction fetch from BootROM / ISRAM / debug
//             ROM and refused fetches
//   cg_irq    interrupt sources: each source line raised, and each PLIC
//             source ID actually claimed (claim register read)
//   cg_boot   boot modes: strap 0 / 1, normal secure boot, signature
//             accepted / rejected (VERIFY_STATUS read), JTAG recovery by
//             strap, recovery by boot watchdog, firmware started in recovery
// Simulation-only (never in a synthesis filelist).
// =============================================================================
module soc_func_cov (
  input logic        clk_i,
  input logic        rst_ni,
  // core data bus
  input logic        d_req,
  input logic        d_gnt,
  input logic        d_rvalid,
  input logic        d_we,
  input logic [31:0] d_addr,
  input logic [31:0] d_rdata,
  input logic        d_err,
  // core instruction bus
  input logic        i_req,
  input logic        i_gnt,
  input logic        i_rvalid,
  input logic [31:0] i_addr,
  input logic        i_err,
  // [0] uart [1] spi2 [2] qspi [3] gpio [4] timer [5] dift
  // [6] clint timer [7] clint software [8] PLIC -> core external
  input logic [8:0]  irq_i,
  // boot
  input logic        boot_mode_i,
  input logic        recovery_i,
  input logic        recovery_wdt_i,
  input logic        boot_done_i
);

  typedef enum int {
    R_BOOTROM, R_ISRAM, R_DSRAM, R_CTRL, R_BUF, R_VERIFY, R_CLINT, R_PLIC,
    R_QSPI, R_TIMER, R_SPI2, R_UART, R_GPIO, R_DBG, R_APB_HOLE, R_UNMAPPED
  } region_e;

  function automatic region_e region(logic [31:0] a);
    if      (a[31:12] == 20'h0_0000)  return R_BOOTROM;   // 4 KB
    else if (a[31:13] == 19'h0_0008)  return R_ISRAM;     // 8 KB at 0x0001_0000
    else if (a[31:12] == 20'h0_0020)  return R_DSRAM;
    else if (a[31:12] == 20'h0_0030)  return R_CTRL;
    else if (a[31:12] == 20'h0_0040)  return R_BUF;
    else if (a[31:12] == 20'h0_0050)  return R_VERIFY;
    else if (a[31:16] == 16'h0200)    return R_CLINT;
    else if (a[31:22] == 10'h030)     return R_PLIC;      // 0x0C00_0000, 4 MB
    else if (a[31:12] == 20'h1_0500)  return R_QSPI;
    else if (a[31:12] == 20'h1_0501)  return R_TIMER;
    else if (a[31:12] == 20'h1_0502)  return R_SPI2;
    else if (a[31:12] == 20'h1_0503)  return R_UART;
    else if (a[31:12] == 20'h1_0600)  return R_GPIO;
    else if (a[31:16] == 16'h1A11)    return R_DBG;
    else if (a[31:28] == 4'h1)        return R_APB_HOLE;
    else                              return R_UNMAPPED;
  endfunction

  // error-response kinds (6.7 "defined error")
  typedef enum int {
    E_NONE, E_UNMAPPED, E_APB_HOLE, E_BUF, E_BOOTROM_WR, E_PRIV_DENIED,
    E_ISRAM_LOCKED, E_BAD_OFFSET, E_OTHER
  } err_e;

  // ----------------------------------------------------------------- groups
  covergroup cg_addr with function sample(region_e rg, bit is_wr, err_e ek);
    option.per_instance = 1;
    cp_region : coverpoint rg;
    cp_dir    : coverpoint is_wr { bins read = {0}; bins write = {1}; }
    x_region_dir : cross cp_region, cp_dir;
    cp_error  : coverpoint ek {
      bins unmapped      = {E_UNMAPPED};
      bins apb_hole      = {E_APB_HOLE};
      bins buf_unimpl    = {E_BUF};
      bins bootrom_write = {E_BOOTROM_WR};
      bins priv_denied   = {E_PRIV_DENIED};
      bins isram_locked  = {E_ISRAM_LOCKED};
      bins bad_offset    = {E_BAD_OFFSET};
      ignore_bins none   = {E_NONE, E_OTHER};
    }
  endgroup

  typedef enum int { F_BOOTROM, F_ISRAM, F_DBG, F_BOOTROM_DENIED, F_ISRAM_DENIED, F_OTHER } fetch_e;

  covergroup cg_fetch with function sample(fetch_e fk);
    option.per_instance = 1;
    cp_fetch : coverpoint fk {
      bins bootrom        = {F_BOOTROM};
      bins isram          = {F_ISRAM};
      bins debug_rom      = {F_DBG};
      bins bootrom_denied = {F_BOOTROM_DENIED};
      bins isram_denied   = {F_ISRAM_DENIED};
      ignore_bins other   = {F_OTHER};
    }
  endgroup

  covergroup cg_irq with function sample(int line, int claimed);
    option.per_instance = 1;
    cp_raised : coverpoint line {
      bins uart = {0}; bins spi2 = {1}; bins qspi = {2}; bins gpio = {3};
      bins timer = {4}; bins dift = {5}; bins clint_timer = {6};
      bins clint_soft = {7}; bins external = {8};
      ignore_bins none = {-1};
    }
    cp_claimed : coverpoint claimed {
      bins uart = {1}; bins spi2 = {2}; bins qspi = {3}; bins gpio = {4};
      bins timer = {5}; bins dift = {8};
      ignore_bins none = {-1, 0, 6, 7, [9:31]};
    }
  endgroup

  typedef enum int {
    B_STRAP_NORMAL, B_STRAP_RECOVERY, B_NORMAL_BOOT, B_SIG_ACCEPTED,
    B_SIG_REJECTED, B_RECOVERY_STRAP, B_RECOVERY_WDT, B_RECOVERY_FW_RUN
  } boot_e;

  covergroup cg_boot with function sample(boot_e ev);
    option.per_instance = 1;
    cp_boot : coverpoint ev;
  endgroup

  cg_addr  u_cg_addr  = new();
  cg_fetch u_cg_fetch = new();
  cg_irq   u_cg_irq   = new();
  cg_boot  u_cg_boot  = new();

  // ----------------------------------------------------------------- data bus
  typedef struct { region_e rg; bit wr; logic [31:0] addr; } dreq_t;
  dreq_t dq[$];

  // bd = boot_done when the response came: CTRL / VERIFY errors are a denied
  // privileged access only after boot (before it they are a bad offset)
  function automatic err_e err_kind(region_e rg, bit wr, bit bd);
    case (rg)
      R_UNMAPPED:        return E_UNMAPPED;
      R_APB_HOLE:        return E_APB_HOLE;
      R_BUF:             return E_BUF;
      R_BOOTROM:         return wr ? E_BOOTROM_WR : E_OTHER;
      R_CTRL, R_VERIFY:  return bd ? E_PRIV_DENIED : E_BAD_OFFSET;
      R_ISRAM:           return wr ? E_ISRAM_LOCKED : E_OTHER;
      R_CLINT, R_PLIC:   return E_BAD_OFFSET;
      default:           return E_OTHER;
    endcase
  endfunction

  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      dq.delete();
    end else begin
      if (d_rvalid && dq.size() > 0) begin
        dreq_t t;
        t = dq.pop_front();
        u_cg_addr.sample(t.rg, t.wr, d_err ? err_kind(t.rg, t.wr, boot_done_i) : E_NONE);
        // PLIC claim register read: the ID that was claimed
        if (!t.wr && !d_err && t.addr == 32'h0C20_0004)
          u_cg_irq.sample(-1, int'(d_rdata));
        // VERIFY_STATUS read: [1] done [2] signature_valid
        if (!t.wr && !d_err && t.addr == 32'h0005_0004 && d_rdata[1])
          u_cg_boot.sample(d_rdata[2] ? B_SIG_ACCEPTED : B_SIG_REJECTED);
      end
      if (d_req && d_gnt)
        dq.push_back('{rg: region(d_addr), wr: d_we, addr: d_addr});
    end
  end

  // ----------------------------------------------------------------- fetch bus
  region_e fq[$];

  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      fq.delete();
    end else begin
      if (i_rvalid && fq.size() > 0) begin
        region_e rg;
        fetch_e  fk;
        rg = fq.pop_front();
        case (rg)
          R_BOOTROM: fk = i_err ? F_BOOTROM_DENIED : F_BOOTROM;
          R_ISRAM:   fk = i_err ? F_ISRAM_DENIED   : F_ISRAM;
          R_DBG:     fk = i_err ? F_OTHER          : F_DBG;
          default:   fk = F_OTHER;
        endcase
        u_cg_fetch.sample(fk);
      end
      if (i_req && i_gnt)
        fq.push_back(region(i_addr));
    end
  end

  // ----------------------------------------------------------------- interrupts
  logic [8:0] irq_q;
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) irq_q <= '0;
    else begin
      for (int k = 0; k < 9; k++)
        if (irq_i[k] === 1'b1 && irq_q[k] !== 1'b1) u_cg_irq.sample(k, -1);
      irq_q <= irq_i;
    end
  end

  // ----------------------------------------------------------------- boot
  logic strap_seen, rec_q, wdt_q, done_q;
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      strap_seen <= 1'b0;
      rec_q      <= 1'b0;
      wdt_q      <= 1'b0;
      done_q     <= 1'b0;
    end else begin
      if (!strap_seen) begin
        strap_seen <= 1'b1;
        u_cg_boot.sample(boot_mode_i ? B_STRAP_RECOVERY : B_STRAP_NORMAL);
      end
      if (recovery_i && !rec_q && !recovery_wdt_i) u_cg_boot.sample(B_RECOVERY_STRAP);
      if (recovery_wdt_i && !wdt_q)                u_cg_boot.sample(B_RECOVERY_WDT);
      if (boot_done_i && !done_q)
        u_cg_boot.sample(recovery_i ? B_RECOVERY_FW_RUN : B_NORMAL_BOOT);
      rec_q  <= recovery_i;
      wdt_q  <= recovery_wdt_i;
      done_q <= boot_done_i;
    end
  end

  // per-test numbers in the log (the merged number comes from IMC)
  final begin
    $display("[FCOV] 6.15 this run: address map %0.1f %% (fetch %0.1f %%), interrupt sources %0.1f %%, boot modes %0.1f %%",
             u_cg_addr.get_inst_coverage(), u_cg_fetch.get_inst_coverage(),
             u_cg_irq.get_inst_coverage(), u_cg_boot.get_inst_coverage());
  end

endmodule

bind final_soc_top soc_func_cov u_func_cov (
  .clk_i          ( clk_i            ),
  .rst_ni         ( rst_ni           ),
  .d_req          ( core_data_req    ),
  .d_gnt          ( core_data_gnt    ),
  .d_rvalid       ( core_data_rvalid ),
  .d_we           ( core_data_we     ),
  .d_addr         ( core_data_addr   ),
  .d_rdata        ( core_data_rdata  ),
  .d_err          ( core_data_err    ),
  .i_req          ( instr_req_int    ),
  .i_gnt          ( instr_gnt_int    ),
  .i_rvalid       ( instr_rvalid_int ),
  .i_addr         ( instr_addr_int   ),
  .i_err          ( instr_err_int    ),
  .irq_i          ( {irq_external, irq_msoft, irq_mtimer, irq_dift, irq_timer_periph,
                     irq_gpio, irq_qspi, irq_spi2, irq_uart} ),
  .boot_mode_i    ( boot_mode_i      ),
  .recovery_i     ( recovery         ),
  .recovery_wdt_i ( recovery_by_wdt  ),
  .boot_done_i    ( boot_done        )
);
