// =============================================================================
// soc_reg_cov.sv -- register coverage (checklist 6.3, and the "every register
// read and written" part of 6.2).
//
// Listens to the CPU agent's monitor (every bus access the OBI agent makes)
// and samples:
//   cg_access      every register in soc_reg_map x {read, write}
//   cg_uart_*      LCR frame formats (data bits x stop bits x parity x odd/even),
//                  IER enable combinations, FCR clears + trigger level, divisor
//   cg_spi_*       per instance (QSPI, SPI2): interrupt enable x counter enable,
//                  thresholds, command/address/data lengths, clock divider
//   cg_timer_ctrl  per timer: enable x prescaler
//   cg_gpio_*      per pad: direction, output, interrupt enable, input enable,
//                  interrupt type (fall/rise/both/reserved), pad config
//   cg_plic_*      per source: priority 0-3, enable on/off; threshold 0-3
//   cg_clint       software interrupt bit
//   cg_ctrl        CTRL0 lock and CTRL1 boot_done_set written 0 and 1
// Write coverage is sampled from the written value; the register test reads
// every write back, so a passing test means the value really was stored.
//
// No IMC licence: report_phase prints each covergroup's percentage in the log
// and raises a UVM_ERROR if any is below 100 %. Needs xrun -coverage functional
// (Makefile / regress.sh pass it); without it every covergroup reads 0 %.
// =============================================================================

class soc_reg_cov extends uvm_subscriber #(obi_seq_item);
  `uvm_component_utils(soc_reg_cov)

  soc_reg_map map;
  bit         dlab;          // UART LCR[7], tracked from writes
  int         n_regs;
  int         n_seen;        // bus accesses received from the monitor
  int         n_hit;         // ... of which hit a register in the map

  covergroup cg_access (int n) with function sample(int id, bit we);
    cp_reg: coverpoint id { bins r[] = {[0:n-1]}; }
    cp_dir: coverpoint we { bins rd = {0}; bins wr = {1}; }
    x_reg_dir: cross cp_reg, cp_dir;
  endgroup

  // ------------------------------------------------------------------- UART
  covergroup cg_uart_lcr with function sample(bit [7:0] v);
    cp_wls:  coverpoint v[1:0];   // 5 / 6 / 7 / 8 data bits
    cp_stb:  coverpoint v[2];     // 1 / 2 stop bits
    cp_pen:  coverpoint v[3];     // parity off / on
    cp_eps:  coverpoint v[4];     // odd / even parity
    cp_sp:   coverpoint v[5];     // stick parity
    cp_brk:  coverpoint v[6];     // break
    cp_dlab: coverpoint v[7];     // divisor latch access
    x_frame: cross cp_wls, cp_stb, cp_pen, cp_eps;
  endgroup

  covergroup cg_uart_ier with function sample(bit [3:0] v);
    cp_ier: coverpoint v { bins combo[] = {[0:15]}; }   // RDA, THRE, RLS, MS enables
  endgroup

  covergroup cg_uart_fcr with function sample(bit [7:0] v);
    cp_rxclr: coverpoint v[1];
    cp_txclr: coverpoint v[2];
    cp_trig:  coverpoint v[7:6];  // 1 / 4 / 8 / 14 byte trigger
    x_fcr: cross cp_rxclr, cp_txclr, cp_trig;
  endgroup

  covergroup cg_uart_div with function sample(bit is_dlm, bit [7:0] v);
    cp_which: coverpoint is_dlm { bins dll = {0}; bins dlm = {1}; }
    cp_val:   coverpoint v { bins zero = {0}; bins low = {[1:15]}; bins high = {[16:255]}; }
    x_div: cross cp_which, cp_val;
  endgroup

  // ------------------------------------------------------------------- SPI
  covergroup cg_spi_intcfg with function sample(int inst, bit [31:0] v);
    cp_inst:  coverpoint inst { bins qspi = {0}; bins spi2 = {1}; }
    cp_en:    coverpoint v[31];
    cp_cnten: coverpoint v[30];
    cp_thtx:  coverpoint v[4:0]   { bins zero = {0}; bins set = {[1:31]}; }
    cp_thrx:  coverpoint v[12:8]  { bins zero = {0}; bins set = {[1:31]}; }
    x_mode: cross cp_inst, cp_en, cp_cnten;
    x_th:   cross cp_inst, cp_thtx, cp_thrx;
  endgroup

  covergroup cg_spi_len with function sample(int inst, bit [31:0] v);
    cp_inst: coverpoint inst { bins qspi = {0}; bins spi2 = {1}; }
    cp_cmd:  coverpoint v[5:0]   { bins zero = {0}; bins set = {[1:63]}; }
    cp_addr: coverpoint v[13:8]  { bins zero = {0}; bins set = {[1:63]}; }
    cp_data: coverpoint v[31:16] { bins zero = {0}; bins set = {[1:65535]}; }
    x_len: cross cp_inst, cp_cmd, cp_addr, cp_data;
  endgroup

  covergroup cg_spi_clkdiv with function sample(int inst, bit [7:0] v);
    cp_inst: coverpoint inst { bins qspi = {0}; bins spi2 = {1}; }
    cp_div:  coverpoint v { bins zero = {0}; bins low = {[1:15]}; bins high = {[16:255]}; }
    x_div: cross cp_inst, cp_div;
  endgroup

  // ------------------------------------------------------------------- TIMER
  covergroup cg_timer_ctrl with function sample(int t, bit [31:0] v);
    cp_t:   coverpoint t { bins t0 = {0}; bins t1 = {1}; }
    cp_en:  coverpoint v[0];
    cp_pre: coverpoint v[5:3] { bins pre[] = {[0:7]}; }
    x_mode: cross cp_t, cp_en, cp_pre;
  endgroup

  // ------------------------------------------------------------------- GPIO
  covergroup cg_gpio_bits with function sample(int field, int pin, bit val);
    cp_field: coverpoint field { bins dir = {0}; bins out = {1}; bins inten = {2}; bins inen = {3}; }
    cp_pin:   coverpoint pin   { bins p[] = {[0:31]}; }
    cp_val:   coverpoint val;
    x_bit: cross cp_field, cp_pin, cp_val;
  endgroup

  covergroup cg_gpio_type with function sample(int pin, bit [1:0] t);
    cp_pin:  coverpoint pin { bins p[] = {[0:31]}; }
    cp_type: coverpoint t   { bins fall = {0}; bins rise = {1}; bins both = {2}; bins rsvd = {3}; }
    x_type: cross cp_pin, cp_type;
  endgroup

  covergroup cg_gpio_padcfg with function sample(int pin, bit [3:0] c);
    cp_pin: coverpoint pin { bins p[] = {[0:31]}; }
    cp_cfg: coverpoint c   { bins zero = {0}; bins all = {15}; bins other = {[1:14]}; }
    x_cfg: cross cp_pin, cp_cfg;
  endgroup

  // ------------------------------------------------------------------- PLIC / CLINT / CTRL
  covergroup cg_plic_prio with function sample(int src, bit [1:0] p);
    cp_src:  coverpoint src { bins s[] = {[1:12]}; }
    cp_prio: coverpoint p   { bins lvl[] = {[0:3]}; }
    x_prio: cross cp_src, cp_prio;
  endgroup

  covergroup cg_plic_en with function sample(int src, bit en);
    cp_src: coverpoint src { bins s[] = {[1:12]}; }
    cp_en:  coverpoint en;
    x_en: cross cp_src, cp_en;
  endgroup

  covergroup cg_plic_thr with function sample(bit [1:0] t);
    cp_thr: coverpoint t { bins lvl[] = {[0:3]}; }
  endgroup

  covergroup cg_clint with function sample(bit msip);
    cp_msip: coverpoint msip;
  endgroup

  covergroup cg_ctrl with function sample(int which, bit v);
    cp_which: coverpoint which { bins lock = {0}; bins boot_done_set = {1}; }
    cp_val:   coverpoint v;
    x_ctrl: cross cp_which, cp_val;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    map    = soc_reg_map::type_id::create("map");
    n_regs = map.size();
    cg_access      = new(n_regs);
    cg_uart_lcr    = new();
    cg_uart_ier    = new();
    cg_uart_fcr    = new();
    cg_uart_div    = new();
    cg_spi_intcfg  = new();
    cg_spi_len     = new();
    cg_spi_clkdiv  = new();
    cg_timer_ctrl  = new();
    cg_gpio_bits   = new();
    cg_gpio_type   = new();
    cg_gpio_padcfg = new();
    cg_plic_prio   = new();
    cg_plic_en     = new();
    cg_plic_thr    = new();
    cg_clint       = new();
    cg_ctrl        = new();
  endfunction

  function void write(obi_seq_item t);
    int         id;
    soc_reg_def r;
    bit [31:0]  v;
    int         inst;

    n_seen++;
    id = map.id_of(t.addr, dlab);
    if (id < 0) return;
    n_hit++;
    cg_access.sample(id, t.we);
    if (!t.we) return;

    r = map.regs[id];
    v = t.data;
    inst = (r.block == "SPI2") ? 1 : 0;

    case (r.block)
      "UART": begin
        if (r.rname == "LCR") begin
          cg_uart_lcr.sample(v[7:0]);
          dlab = v[7];
        end
        else if (r.rname == "IER")     cg_uart_ier.sample(v[3:0]);
        else if (r.rname == "IIR_FCR") cg_uart_fcr.sample(v[7:0]);
        else if (r.rname == "DLL")     cg_uart_div.sample(1'b0, v[7:0]);
        else if (r.rname == "DLM")     cg_uart_div.sample(1'b1, v[7:0]);
      end
      "QSPI", "SPI2": begin
        if      (r.rname == "INTCFG") cg_spi_intcfg.sample(inst, v);
        else if (r.rname == "SPILEN") cg_spi_len.sample(inst, v);
        else if (r.rname == "CLKDIV") cg_spi_clkdiv.sample(inst, v[7:0]);
      end
      "TIMER": begin
        if (r.rname == "T0_CTRL") cg_timer_ctrl.sample(0, v);
        if (r.rname == "T1_CTRL") cg_timer_ctrl.sample(1, v);
      end
      "GPIO": begin
        if (r.rname == "PADDIR") for (int p = 0; p < 32; p++) cg_gpio_bits.sample(0, p, v[p]);
        if (r.rname == "PADOUT") for (int p = 0; p < 32; p++) cg_gpio_bits.sample(1, p, v[p]);
        if (r.rname == "INTEN")  for (int p = 0; p < 32; p++) cg_gpio_bits.sample(2, p, v[p]);
        if (r.rname == "GPIOEN") for (int p = 0; p < 32; p++) cg_gpio_bits.sample(3, p, v[p]);
        if (r.rname == "INTTYPE0") for (int p = 0; p < 16; p++) cg_gpio_type.sample(p,      v[2*p +: 2]);
        if (r.rname == "INTTYPE1") for (int p = 0; p < 16; p++) cg_gpio_type.sample(p + 16, v[2*p +: 2]);
        for (int k = 0; k < 4; k++)
          if (r.rname == $sformatf("PADCFG%0d", k))
            for (int p = 0; p < 8; p++) cg_gpio_padcfg.sample(8 * k + p, v[4*p +: 4]);
      end
      "PLIC": begin
        if (r.rname == "ENABLE")    for (int s = 1; s <= 12; s++) cg_plic_en.sample(s, v[s]);
        else if (r.rname == "THRESHOLD") cg_plic_thr.sample(v[1:0]);
        else for (int s = 1; s <= 12; s++)
          if (r.rname == $sformatf("PRIO%0d", s)) cg_plic_prio.sample(s, v[1:0]);
      end
      "CLINT": if (r.rname == "MSIP") cg_clint.sample(v[0]);
      "CTRL": begin
        if (r.rname == "CTRL0") cg_ctrl.sample(0, v[0]);
        if (r.rname == "CTRL1") cg_ctrl.sample(1, v[0]);
      end
      default: ;
    endcase
  endfunction

  function void report_phase(uvm_phase phase);
    real   pct[string];
    real   sum;
    int    n_low;
    pct["registers read+written (6.2)"] = cg_access.get_coverage();
    pct["UART LCR frame formats"]       = cg_uart_lcr.get_coverage();
    pct["UART IER enables"]             = cg_uart_ier.get_coverage();
    pct["UART FCR"]                     = cg_uart_fcr.get_coverage();
    pct["UART divisor"]                 = cg_uart_div.get_coverage();
    pct["SPI INTCFG modes"]             = cg_spi_intcfg.get_coverage();
    pct["SPI lengths"]                  = cg_spi_len.get_coverage();
    pct["SPI clock divider"]            = cg_spi_clkdiv.get_coverage();
    pct["TIMER enable x prescaler"]     = cg_timer_ctrl.get_coverage();
    pct["GPIO dir/out/inten/inen"]      = cg_gpio_bits.get_coverage();
    pct["GPIO interrupt types"]         = cg_gpio_type.get_coverage();
    pct["GPIO pad config"]              = cg_gpio_padcfg.get_coverage();
    pct["PLIC priorities"]              = cg_plic_prio.get_coverage();
    pct["PLIC enables"]                 = cg_plic_en.get_coverage();
    pct["PLIC threshold"]               = cg_plic_thr.get_coverage();
    pct["CLINT msip"]                   = cg_clint.get_coverage();
    pct["CTRL lock / boot_done_set"]    = cg_ctrl.get_coverage();

    `uvm_info("REG_COV", "------------------ register coverage (6.2 / 6.3) ------------------", UVM_NONE)
    `uvm_info("REG_COV", $sformatf("  sampled %0d bus accesses, %0d of them to mapped registers", n_seen, n_hit), UVM_NONE)
    if (n_hit == 0)
      `uvm_error("REG_COV", "no register accesses reached the collector (monitor not connected?)")
    sum = 0;
    n_low = 0;
    foreach (pct[k]) begin
      `uvm_info("REG_COV", $sformatf("  %-32s %6.2f %%", k, pct[k]), UVM_NONE)
      sum += pct[k];
      if (pct[k] < 100.0) n_low++;
    end
    `uvm_info("REG_COV", $sformatf("  %-32s %6.2f %%  (%0d registers in the map)",
                                   "AVERAGE", sum / pct.num(), n_regs), UVM_NONE)
    if (n_low != 0)
      `uvm_error("REG_COV", $sformatf("%0d covergroup(s) below 100 %%", n_low))
  endfunction
endclass
