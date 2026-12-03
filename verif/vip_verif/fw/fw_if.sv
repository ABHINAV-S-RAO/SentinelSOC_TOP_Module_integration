`ifndef FW_IF_SV
`define FW_IF_SV
// =============================================================================
// fw_if -- core mode (real Ibex running a firmware test) <-> UVM test.
//
// The top drives the mailbox words from the DSRAM model and the chip status
// bits; the test only reads them. `image` is set by the test in build_phase
// and the top loads verif/vip_verif/images/<image>.flash.hex into the flash
// model at #1. The UART decoder prints every firmware line as "[FW-UART] ...".
// Mailbox offsets must match software/tests/g6/lib/g6_start.S.
// =============================================================================
interface fw_if (input logic clk_i, input logic rst_ni, input logic uart_tx);

  localparam logic [31:0] TEST_PASS = 32'hB007_B007;
  localparam int          UART_BIT  = 16;   // BootROM UART_DIV + 1 clocks per bit

  // Firmware image to boot (set by the test)
  string image = "";

  // Mailbox (DSRAM 0x0002_0000 ...)
  logic [31:0] result;       // +0x00  0 running, TEST_PASS, or 0xDEADxxxx
  logic [31:0] checks;       // +0x04
  logic [31:0] fails;        // +0x08
  logic [31:0] fail_id;      // +0x0C
  logic [31:0] fail_got;     // +0x10
  logic [31:0] fail_exp;     // +0x14
  logic [31:0] trap_count;   // +0x1C
  logic [31:0] last_mcause;  // +0x20
  logic [31:0] last_mepc;    // +0x24
  logic [31:0] progress;     // +0x2C

  // Chip status
  logic        boot_done;
  logic        recovery;
  logic        debug_mode;

  // Extra stimulus a test may drive (idle values here). uart_rx_drive is
  // ANDed into the chip's UART RX pin: drive 0 to send a start bit.
  logic        uart_rx_drive = 1'b1;

  // ---------------------------------------------------------------------------
  // UART decoder (8N1) -> transcript + console lines
  // ---------------------------------------------------------------------------
  string transcript = "";
  string line       = "";

  initial begin
    logic [7:0] ch;
    forever begin
      @(negedge uart_tx);
      repeat (UART_BIT / 2) @(posedge clk_i);
      if (uart_tx !== 1'b0) continue;
      for (int b = 0; b < 8; b++) begin
        repeat (UART_BIT) @(posedge clk_i);
        ch[b] = uart_tx;
      end
      repeat (UART_BIT) @(posedge clk_i);
      transcript = {transcript, string'(ch)};
      if (ch == 8'h0A) begin
        $display("[%0t] [FW-UART] %s", $time, line);
        line = "";
      end else if (ch != 8'h0D) begin
        line = {line, string'(ch)};
      end
    end
  end

  function automatic bit uart_has(string s);
    for (int i = 0; i + s.len() <= transcript.len(); i++)
      if (transcript.substr(i, i + s.len() - 1) == s) return 1;
    return 0;
  endfunction

  // Send one byte into the chip's UART RX pin (same 8N1 timing as above)
  task automatic uart_send(logic [7:0] b);
    uart_rx_drive = 1'b0;                          // start bit
    repeat (UART_BIT) @(posedge clk_i);
    for (int i = 0; i < 8; i++) begin
      uart_rx_drive = b[i];
      repeat (UART_BIT) @(posedge clk_i);
    end
    uart_rx_drive = 1'b1;                          // stop bit
    repeat (UART_BIT) @(posedge clk_i);
  endtask

endinterface
`endif
