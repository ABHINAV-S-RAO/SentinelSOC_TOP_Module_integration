`ifndef QSPI_FLASH_BFM_SV
`define QSPI_FLASH_BFM_SV

// Behavioral QSPI NOR-flash slave model for NoCore VIP tests.
// - Samples spi_sdo0-3 on posedge spi_clk, drives spi_sdi0-3 on negedge spi_clk (SPI Mode 0).
// - Standard mode (spi_mode == 2'b00): MOSI on spi_sdo0, MISO on spi_sdi1 (matches apb_spi_master).
// - Quad mode (spi_mode != 2'b00): 4-lane MSB-first nibble {sdo3..sdo0} / {sdi3..sdi0}.
// - Preloads flash_mem[0..4095] with deterministic non-zero pattern (8'hA0 ^ addr[7:0])
//   for self-checking RX tests, and captures CMD / ADDR / TX payload words for TX checks.

module qspi_flash_bfm #(
    parameter int FLASH_SIZE = 1 << 20  // 1 MB behavioral flash
) (
    input  logic       spi_clk,
    input  logic       spi_csn0,
    input  logic [1:0] spi_mode,
    input  logic       spi_sdo0,
    input  logic       spi_sdo1,
    input  logic       spi_sdo2,
    input  logic       spi_sdo3,
    output logic       spi_sdi0,
    output logic       spi_sdi1,
    output logic       spi_sdi2,
    output logic       spi_sdi3
);

  localparam logic [1:0] STD      = 2'b00;
  localparam logic [1:0] QUAD_TX  = 2'b01;
  localparam logic [1:0] QUAD_RX  = 2'b10;

  typedef enum int {PH_IDLE, PH_CMD, PH_ADDR, PH_DUMMY, PH_DATA} phase_e;
  phase_e phase;

  byte unsigned flash_mem[FLASH_SIZE];

  // Per-transaction state
  logic [7:0]  cmd_byte;
  logic [31:0] addr_reg;
  int unsigned bit_cnt;
  int unsigned addr_bits_needed = 16;   // 16-bit address used by soc_spi_qspi_cov_seq
  int unsigned dummy_target;
  int unsigned dummy_cycles_seen;
  int unsigned data_byte_idx;
  byte unsigned cur_out_byte;

  // Captured TX stream (readable by testbench via uvm_hdl_read after transfer)
  logic [7:0]  cap_cmd;
  logic [31:0] cap_addr;
  logic [31:0] cap_tx_word0;
  logic [31:0] cap_tx_word1;
  int unsigned cap_tx_bits;

  function automatic int unsigned lane_width(logic [1:0] mode);
    return (mode == STD) ? 1 : 4;
  endfunction

  function automatic int unsigned cmd_dummy_cycles(logic [7:0] cmd);
    case (cmd)
      8'h0B, 8'h6B, 8'h32: return 4; // Fast Read, Quad Read, Quad Write (4 dummy cycles)
      default:             return 0; // Standard Read (0x03), Standard Write (0x02), etc.
    endcase
  endfunction

  task automatic reset_txn();
    phase             = PH_IDLE;
    bit_cnt           = 0;
    cmd_byte          = '0;
    addr_reg          = '0;
    dummy_target      = 0;
    dummy_cycles_seen = 0;
    data_byte_idx     = 0;
    cur_out_byte      = '0;
  endtask

  initial begin
    for (int i = 0; i < 4096; i++) begin
      flash_mem[i] = 8'hA0 ^ i[7:0];
    end
    cap_cmd      = '0;
    cap_addr     = '0;
    cap_tx_word0 = '0;
    cap_tx_word1 = '0;
    cap_tx_bits  = 0;
    spi_sdi0     = 1'b0;
    spi_sdi1     = 1'b0;
    spi_sdi2     = 1'b0;
    spi_sdi3     = 1'b0;
    reset_txn();
  end

  // CS asserted -> start fresh transaction directly in PH_CMD so bit 0 is not lost
  always @(negedge spi_csn0) begin
    phase             = PH_CMD;
    bit_cnt           = 0;
    cmd_byte          = '0;
    addr_reg          = '0;
    dummy_target      = 0;
    dummy_cycles_seen = 0;
    data_byte_idx     = 0;
    cur_out_byte      = '0;
    cap_cmd           = '0;
    cap_addr          = '0;
    cap_tx_word0      = '0;
    cap_tx_word1      = '0;
    cap_tx_bits       = 0;
  end

  // CS deasserted -> transaction over, go idle
  always @(posedge spi_csn0) reset_txn();

  // Sample MOSI-side lines on rising edge while selected
  always @(posedge spi_clk) begin
    if (!spi_csn0) begin
      case (phase)
        PH_CMD: begin
          if (lane_width(spi_mode) == 1) begin
            cmd_byte = {cmd_byte[6:0], spi_sdo0};
            bit_cnt++;
          end else begin
            cmd_byte = {cmd_byte[3:0], spi_sdo3, spi_sdo2, spi_sdo1, spi_sdo0};
            bit_cnt += 4;
          end
          if (bit_cnt >= 8) begin
            cap_cmd      = cmd_byte;
            dummy_target = cmd_dummy_cycles(cmd_byte);
            phase        = PH_ADDR;
            bit_cnt      = 0;
          end
        end

        PH_ADDR: begin
          if (lane_width(spi_mode) == 1) begin
            addr_reg = {addr_reg[30:0], spi_sdo0};
            bit_cnt++;
          end else begin
            addr_reg = {addr_reg[27:0], spi_sdo3, spi_sdo2, spi_sdo1, spi_sdo0};
            bit_cnt += 4;
          end
          if (bit_cnt >= addr_bits_needed) begin
            cap_addr          = addr_reg;
            bit_cnt           = 0;
            dummy_cycles_seen = 0;
            data_byte_idx     = 0;
            cur_out_byte      = flash_mem[addr_reg[$clog2(FLASH_SIZE)-1:0]];
            phase             = (dummy_target > 0) ? PH_DUMMY : PH_DATA;
          end
        end

        PH_DUMMY: begin
          dummy_cycles_seen++;
          if (dummy_cycles_seen >= dummy_target) begin
            bit_cnt      = 0;
            cur_out_byte = flash_mem[addr_reg[$clog2(FLASH_SIZE)-1:0]];
            phase        = PH_DATA;
          end
        end

        PH_DATA: begin
          // Capture TX bits on sdo0 (STD) or sdo3..0 (QUAD_TX) into first two 32-bit words
          if (lane_width(spi_mode) == 1) begin
            if (cap_tx_bits < 32)
              cap_tx_word0 = {cap_tx_word0[30:0], spi_sdo0};
            else if (cap_tx_bits < 64)
              cap_tx_word1 = {cap_tx_word1[30:0], spi_sdo0};
            cap_tx_bits++;
            bit_cnt++;
          end else begin
            if (cap_tx_bits < 32)
              cap_tx_word0 = {cap_tx_word0[27:0], spi_sdo3, spi_sdo2, spi_sdo1, spi_sdo0};
            else if (cap_tx_bits < 64)
              cap_tx_word1 = {cap_tx_word1[27:0], spi_sdo3, spi_sdo2, spi_sdo1, spi_sdo0};
            cap_tx_bits += 4;
            bit_cnt     += 4;
          end

          if (bit_cnt >= 8) begin
            bit_cnt = 0;
            data_byte_idx++;
            addr_reg     = addr_reg + 1;
            cur_out_byte = flash_mem[addr_reg[$clog2(FLASH_SIZE)-1:0]];
          end
        end

        default: ;
      endcase
    end
  end

  // Drive MISO-side lines on falling edge, half a cycle ahead of posedge sample
  always @(negedge spi_clk) begin
    if (!spi_csn0 && phase == PH_DATA) begin
      if (lane_width(spi_mode) == 1) begin
        // apb_spi_master samples spi_sdi1 (IO1) in standard 1-lane mode
        spi_sdi0 <= 1'b0;
        spi_sdi1 <= cur_out_byte[7 - bit_cnt];
        spi_sdi2 <= 1'b0;
        spi_sdi3 <= 1'b0;
      end else begin
        spi_sdi3 <= cur_out_byte[7 - bit_cnt];
        spi_sdi2 <= cur_out_byte[6 - bit_cnt];
        spi_sdi1 <= cur_out_byte[5 - bit_cnt];
        spi_sdi0 <= cur_out_byte[4 - bit_cnt];
      end
    end else begin
      spi_sdi0 <= 1'b0;
      spi_sdi1 <= 1'b0;
      spi_sdi2 <= 1'b0;
      spi_sdi3 <= 1'b0;
    end
  end

  // Load a word-addressed .hex image into byte-addressed flash_mem
  task automatic load_flash_image(string hex_path, int unsigned base = 0);
    logic [31:0] word_mem[0:(FLASH_SIZE/4)-1];
    int unsigned i;
    $readmemh(hex_path, word_mem);
    for (i = 0; i < FLASH_SIZE/4; i++) begin
      flash_mem[base + i*4 + 0] = word_mem[i][7:0];
      flash_mem[base + i*4 + 1] = word_mem[i][15:8];
      flash_mem[base + i*4 + 2] = word_mem[i][23:16];
      flash_mem[base + i*4 + 3] = word_mem[i][31:24];
    end
  endtask

  function automatic byte unsigned peek_byte(int unsigned addr);
    return flash_mem[addr[$clog2(FLASH_SIZE)-1:0]];
  endfunction

endmodule

`endif
