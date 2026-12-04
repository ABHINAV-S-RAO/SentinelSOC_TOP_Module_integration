// =============================================================================
// soc_reg_map.sv -- every software-visible register of final_soc_top, in one
// table. Shared by the register test (soc_reg_test.sv, checklist 6.2) and the
// register coverage collector (soc_reg_cov.sv, checklist 6.3).
//
// Source of truth: the RTL (reset values and access types were read from it):
//   CTRL    rtl/soc/soc_ctrl_regs.sv            0x0003_0000
//   VERIFY  rtl/soc/soc_secure_boot.sv          0x0005_0000
//   CLINT   rtl/Interrupts/clint.sv             0x0200_0000
//   PLIC    rtl/Interrupts/plic/plic_regmap.sv  0x0C00_0000 (12 sources, 2-bit prio)
//   QSPI    apb_spi_master                      0x1050_0000
//   TIMER   apb_timer (2 timers)                0x1050_1000
//   SPI2    apb_spi_master                      0x1050_2000
//   UART    apb_uart (register n at +4n)        0x1050_3000
//   GPIO    apb_gpio (PAD_NUM = 32)             0x1060_0000
// Not covered here: the debug module (reached through JTAG, see the debugger
// testbenches) and the memories (memmap test).
//
// Kinds (how the generic test treats a register):
//   REG_RW       write patterns, read back (rw_mask = bits that store)
//   REG_RO       write wval, read back: must still read the reset value
//   REG_WO       write wval, read: returns the fixed read value (reset)
//   REG_VOL      read and write once, value not compared (FIFO pop etc.)
//   REG_SPECIAL  directed checks only (banked, counting, sticky, push...)
// The access column is what the register IS (RW, RO, WO, W1S, RC...),
// printed in the test's summary table.
// =============================================================================

typedef enum {REG_RW, REG_RO, REG_WO, REG_VOL, REG_SPECIAL} soc_reg_kind_e;

class soc_reg_def extends uvm_object;
  `uvm_object_utils(soc_reg_def)

  int            id;
  string         block;
  string         rname;
  logic [31:0]   addr;
  soc_reg_kind_e kind;
  string         access;
  logic [31:0]   reset;     // read value after reset
  logic [31:0]   rw_mask;   // REG_RW: bits that keep what is written
  logic [31:0]   chk_mask;  // bits compared on every read (0 = not compared)
  logic [31:0]   wval;      // REG_RO / REG_WO / REG_VOL: value the test writes
  bit            werr;      // a write is expected to return a bus error
  bit            banked;    // shares its address (UART DLL/DLM behind DLAB)
  logic [31:0]   ones = 32'hFFFF_FFFF;  // REG_RW: the "all ones" pattern to use

  function new(string name = "soc_reg_def");
    super.new(name);
  endfunction

  function string full_name();
    return {block, ".", rname};
  endfunction
endclass

class soc_reg_map extends uvm_object;
  `uvm_object_utils(soc_reg_map)

  soc_reg_def regs[$];
  int         by_addr[bit [31:0]];   // non-banked registers
  int         id_dll, id_dlm;        // UART divisor latches (DLAB = 1)

  localparam logic [31:0] UART_BASE = 32'h1050_3000;

  function new(string name = "soc_reg_map");
    super.new(name);
    build();
  endfunction

  function int size();
    return regs.size();
  endfunction

  function soc_reg_def add(string block, string rname, logic [31:0] addr,
                           soc_reg_kind_e kind, string access, logic [31:0] reset,
                           logic [31:0] rw_mask  = 32'h0,
                           logic [31:0] chk_mask = 32'hFFFF_FFFF,
                           logic [31:0] wval     = 32'hFFFF_FFFF,
                           bit werr = 1'b0, bit banked = 1'b0);
    soc_reg_def r;
    r = soc_reg_def::type_id::create({block, "_", rname});
    r.id       = regs.size();
    r.block    = block;
    r.rname    = rname;
    r.addr     = addr;
    r.kind     = kind;
    r.access   = access;
    r.reset    = reset;
    r.rw_mask  = rw_mask;
    r.chk_mask = chk_mask;
    r.wval     = wval;
    r.werr     = werr;
    r.banked   = banked;
    regs.push_back(r);
    if (!banked) by_addr[addr] = r.id;
    return r;
  endfunction

  // Register an access belongs to (-1 = not in the table). dlab = UART LCR[7].
  function int id_of(logic [31:0] addr, bit dlab);
    if (dlab && addr == UART_BASE)        return id_dll;
    if (dlab && addr == UART_BASE + 32'h4) return id_dlm;
    if (by_addr.exists(addr)) return by_addr[addr];
    return -1;
  endfunction

  function soc_reg_def get(string block, string rname);
    foreach (regs[i])
      if (regs[i].block == block && regs[i].rname == rname) return regs[i];
    `uvm_fatal("REG_MAP", {"no register ", block, ".", rname})
    return null;
  endfunction

  local function void add_spi(string blk, logic [31:0] b);
    // STATUS: bits [3:0] of a write START a transfer -- the test only writes 0.
    // Read = {tx elements [28:24], rx elements [20:16], controller state [6:0]}.
    void'(add(blk, "STATUS", b + 32'h00, REG_RO,      "RO (write starts cmd)", 32'h0000_0001, 0, 32'hFFFF_FFFF, 32'h0));
    void'(add(blk, "CLKDIV", b + 32'h04, REG_RW,      "RW",                    32'h0, 32'h0000_00FF));
    void'(add(blk, "SPICMD", b + 32'h08, REG_RW,      "RW",                    32'h0, 32'hFFFF_FFFF));
    void'(add(blk, "SPIADR", b + 32'h0C, REG_RW,      "RW",                    32'h0, 32'hFFFF_FFFF));
    void'(add(blk, "SPILEN", b + 32'h10, REG_RW,      "RW",                    32'h0, 32'hFFFF_3F3F));
    void'(add(blk, "SPIDUM", b + 32'h14, REG_RW,      "RW",                    32'h0, 32'hFFFF_FFFF));
    void'(add(blk, "TXFIFO", b + 32'h18, REG_SPECIAL, "WO (FIFO push)",        32'h0, 0, 32'hFFFF_FFFF));
    void'(add(blk, "RXFIFO", b + 32'h20, REG_VOL,     "RO (FIFO pop)",         32'h0, 0, 32'h0, 32'h0));
    void'(add(blk, "INTCFG", b + 32'h24, REG_RW,      "RW",                    32'h0, 32'hDF1F_1F1F));
    void'(add(blk, "INTSTA", b + 32'h28, REG_RO,      "RO",                    32'h0));
  endfunction

  local function void build();
    soc_reg_def r;
    string      hi_names[14];

    // ---------------------------------------------------------------- CTRL
    void'(add("CTRL", "CTRL0",       32'h0003_0000, REG_SPECIAL, "W1S (sticky ISRAM lock)", 32'h0));
    void'(add("CTRL", "STATUS0",     32'h0003_0004, REG_RO,      "RO",                      32'h0));
    void'(add("CTRL", "BOOT_STATUS", 32'h0003_0008, REG_RO,      "RO",                      32'h0));
    // boot_done_set: with hardware boot_done (SECURE_BOOT) a write must do nothing
    void'(add("CTRL", "CTRL1",       32'h0003_000C, REG_WO,      "WO (ignored, HW boot_done)", 32'h0, 0, 32'hFFFF_FFFF, 32'h1));

    // ---------------------------------------------------------------- VERIFY
    // VERIFY_CTRL[0] starts the one-shot verification: the test never sets it
    void'(add("VERIFY", "VERIFY_CTRL",   32'h0005_0000, REG_WO, "WO (start)", 32'h0, 0, 32'hFFFF_FFFF, 32'h0));
    void'(add("VERIFY", "VERIFY_STATUS", 32'h0005_0004, REG_RO, "RO",         32'h0));
    void'(add("VERIFY", "CODE_WORDS",    32'h0005_0008, REG_RO, "RO",         32'h0));
    void'(add("VERIFY", "ENTRY",         32'h0005_000C, REG_RO, "RO",         32'h0001_0044));

    // ---------------------------------------------------------------- CLINT
    void'(add("CLINT", "MSIP",        32'h0200_0000, REG_RW,      "RW",          32'h0,         32'h0000_0001));
    void'(add("CLINT", "MTIMECMP_LO", 32'h0200_4000, REG_RW,      "RW",          32'hFFFF_FFFF, 32'hFFFF_FFFF));
    void'(add("CLINT", "MTIMECMP_HI", 32'h0200_4004, REG_RW,      "RW",          32'hFFFF_FFFF, 32'hFFFF_FFFF));
    void'(add("CLINT", "MTIME_LO",    32'h0200_BFF8, REG_SPECIAL, "RW (counts)", 32'h0, 32'hFFFF_FFFF, 32'h0));
    void'(add("CLINT", "MTIME_HI",    32'h0200_BFFC, REG_SPECIAL, "RW (counts)", 32'h0, 32'hFFFF_FFFF, 32'h0));

    // ---------------------------------------------------------------- PLIC
    void'(add("PLIC", "PRIO0", 32'h0C00_0000, REG_RO, "RO (source 0 reserved)", 32'h0));
    for (int i = 1; i <= 12; i++)
      void'(add("PLIC", $sformatf("PRIO%0d", i), 32'h0C00_0000 + 4 * i, REG_RW, "RW", 32'h0, 32'h0000_0003));
    // PENDING is read-only in the register map: a write gets a bus error
    void'(add("PLIC", "PENDING",   32'h0C00_1000, REG_RO, "RO (write = bus error)", 32'h0, 0, 32'hFFFF_FFFF, 32'hFFFF_FFFF, 1'b1));
    void'(add("PLIC", "ENABLE",    32'h0C00_2000, REG_RW, "RW (bit n = source n)",   32'h0, 32'h0000_1FFE));
    void'(add("PLIC", "THRESHOLD", 32'h0C20_0000, REG_RW, "RW",                      32'h0, 32'h0000_0003));
    // CLAIM: read = claim (0 = nothing pending), write = complete. Written with 0 only.
    void'(add("PLIC", "CLAIM",     32'h0C20_0004, REG_RO, "RC (claim) / WO (complete)", 32'h0, 0, 32'hFFFF_FFFF, 32'h0));

    // ---------------------------------------------------------------- QSPI / SPI2
    add_spi("QSPI", 32'h1050_0000);
    add_spi("SPI2", 32'h1050_2000);

    // ---------------------------------------------------------------- TIMER (2 timers)
    // VALUE == FFFFFFFF raises the overflow IRQ and clears VALUE on the next
    // clock even with the timer disabled (unmodified PULP apb_timer, timer.sv
    // irq logic is not gated by ENABLE). So the all-ones pattern is FFFFFFFE;
    // the wrap itself is checked in directed().
    for (int t = 0; t < 2; t++) begin
      soc_reg_def tv;
      tv = add("TIMER", $sformatf("T%0d_VALUE", t), 32'h1050_1000 + 16 * t,        REG_RW, "RW (counts when enabled)", 32'h0, 32'hFFFF_FFFF);
      tv.ones = 32'hFFFF_FFFE;
      void'(add("TIMER", $sformatf("T%0d_CTRL",  t), 32'h1050_1000 + 16 * t + 4,   REG_RW, "RW",                        32'h0, 32'hFFFF_FFFF));
      void'(add("TIMER", $sformatf("T%0d_CMP",   t), 32'h1050_1000 + 16 * t + 8,   REG_RW, "RW (write clears VALUE)",   32'h0, 32'hFFFF_FFFF));
    end

    // ---------------------------------------------------------------- UART
    void'(add("UART", "RBR_THR", UART_BASE + 32'h00, REG_SPECIAL, "RO (RBR) / WO (THR)", 32'h0, 0, 32'h0));
    void'(add("UART", "IER",     UART_BASE + 32'h04, REG_RW,      "RW",                  32'h0, 32'h0000_00FF));
    void'(add("UART", "IIR_FCR", UART_BASE + 32'h08, REG_SPECIAL, "RO (IIR) / WO (FCR)", 32'h0000_00C1));
    void'(add("UART", "LCR",     UART_BASE + 32'h0C, REG_RW,      "RW",                  32'h0, 32'h0000_00FF));
    // MCR / MSR / SCR are decoded but not implemented: read 0, writes ignored
    void'(add("UART", "MCR",     UART_BASE + 32'h10, REG_RO,      "RO (not implemented)", 32'h0));
    void'(add("UART", "LSR",     UART_BASE + 32'h14, REG_RO,      "RO",                   32'h0000_0060));
    void'(add("UART", "MSR",     UART_BASE + 32'h18, REG_RO,      "RO (not implemented)", 32'h0));
    void'(add("UART", "SCR",     UART_BASE + 32'h1C, REG_RO,      "RO (not implemented)", 32'h0));
    r = add("UART", "DLL", UART_BASE + 32'h00, REG_SPECIAL, "RW (DLAB=1)", 32'h0, 32'h0000_00FF, 32'hFFFF_FFFF, 32'h0, 1'b0, 1'b1);
    id_dll = r.id;
    r = add("UART", "DLM", UART_BASE + 32'h04, REG_SPECIAL, "RW (DLAB=1)", 32'h0, 32'h0000_00FF, 32'hFFFF_FFFF, 32'h0, 1'b0, 1'b1);
    id_dlm = r.id;

    // ---------------------------------------------------------------- GPIO (32 pads)
    // Order matters: PADIN is checked before GPIOEN ever turns the input
    // synchronisers on (the no-core bench leaves the pins undriven).
    void'(add("GPIO", "PADDIR",    32'h1060_0000, REG_RW,      "RW",              32'h0, 32'hFFFF_FFFF));
    void'(add("GPIO", "PADIN",     32'h1060_0008, REG_RO,      "RO",              32'h0));
    void'(add("GPIO", "PADOUT",    32'h1060_000C, REG_RW,      "RW",              32'h0, 32'hFFFF_FFFF));
    void'(add("GPIO", "PADOUTSET", 32'h1060_0010, REG_SPECIAL, "WO (set bits)",   32'h0));
    void'(add("GPIO", "PADOUTCLR", 32'h1060_0014, REG_SPECIAL, "WO (clear bits)", 32'h0));
    void'(add("GPIO", "INTEN",     32'h1060_0018, REG_RW,      "RW",              32'h0, 32'hFFFF_FFFF));
    void'(add("GPIO", "INTTYPE0",  32'h1060_001C, REG_RW,      "RW",              32'h0, 32'hFFFF_FFFF));
    void'(add("GPIO", "INTTYPE1",  32'h1060_0020, REG_RW,      "RW",              32'h0, 32'hFFFF_FFFF));
    void'(add("GPIO", "INTSTATUS", 32'h1060_0024, REG_RO,      "RC (read clears)", 32'h0));
    for (int i = 0; i < 4; i++)
      void'(add("GPIO", $sformatf("PADCFG%0d", i), 32'h1060_0028 + 4 * i, REG_RW, "RW", 32'h0, 32'hFFFF_FFFF));
    // Pads 32-63 do not exist (PAD_NUM = 32): their registers read 0
    hi_names = '{"PADDIR_HI", "GPIOEN_HI", "PADIN_HI", "PADOUT_HI", "PADOUTSET_HI", "PADOUTCLR_HI",
                 "INTEN_HI", "INTTYPE2", "INTTYPE3", "INTSTATUS_HI",
                 "PADCFG4", "PADCFG5", "PADCFG6", "PADCFG7"};
    foreach (hi_names[i])
      void'(add("GPIO", hi_names[i], 32'h1060_0038 + 4 * i, REG_RO, "RO (pads 32-63 absent)", 32'h0));
    void'(add("GPIO", "GPIOEN",    32'h1060_0004, REG_RW,      "RW",              32'h0, 32'hFFFF_FFFF));
  endfunction
endclass
