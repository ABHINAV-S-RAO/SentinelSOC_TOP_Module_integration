// Black-box gate-level TB for the post-P&R netlist (top pins only).
// OTP key is 0 in the netlist, so a signed image MUST fail secure boot:
// expect the bootROM banner, "image copied", then "signature ... FAILED",
// and never "[APP]". Paths are relative to build/sim (../../ = repo root).
`timescale 1ns/1ps
module gls_soc_tb;
  localparam int UART_BIT = 16;
  logic clk_i = 0, rst_ni = 1;
  initial #1 rst_ni = 0;
  always #5 clk_i = ~clk_i;                       // 100 MHz

  logic bootrom_req,bootrom_gnt,bootrom_rvalid,bootrom_we,bootrom_err;
  logic [3:0] bootrom_be; logic [31:0] bootrom_addr,bootrom_wdata,bootrom_rdata;
  logic isram_req,isram_gnt,isram_rvalid,isram_we,isram_err;
  logic [3:0] isram_be; logic [31:0] isram_addr,isram_wdata,isram_rdata;
  logic data_req,data_gnt,data_rvalid,data_we,data_err;
  logic [3:0] data_be; logic [31:0] data_addr,data_wdata,data_rdata;
  logic uart_tx,qspi_clk; logic [3:0] qspi_csn,qspi_sdo,qspi_sdi; logic [1:0] qspi_mode;
  logic spi2_clk,spi2_sdo; logic [3:0] spi2_csn; logic [31:0] gpio_out,gpio_dir; logic jtag_tdo,flash_miso;
  assign qspi_sdi = {2'b00, flash_miso, 1'b0};

  final_soc_top u_dut(
   .clk_i(clk_i),.rst_ni(rst_ni),.crypto_verified_i(1'b0),.boot_mode_i(1'b0),
   .uart_tx_o(uart_tx),.uart_rx_i(1'b1),
   .bootrom_req_o(bootrom_req),.bootrom_gnt_i(bootrom_gnt),.bootrom_rvalid_i(bootrom_rvalid),.bootrom_addr_o(bootrom_addr),.bootrom_we_o(bootrom_we),.bootrom_be_o(bootrom_be),.bootrom_wdata_o(bootrom_wdata),.bootrom_rdata_i(bootrom_rdata),.bootrom_err_i(bootrom_err),
   .isram_req_o(isram_req),.isram_gnt_i(isram_gnt),.isram_rvalid_i(isram_rvalid),.isram_addr_o(isram_addr),.isram_we_o(isram_we),.isram_be_o(isram_be),.isram_wdata_o(isram_wdata),.isram_rdata_i(isram_rdata),.isram_err_i(isram_err),
   .spi_clk_o(qspi_clk),.spi_csn_o(qspi_csn),.spi_mode_o(qspi_mode),.spi_sdo_o(qspi_sdo),.spi_sdi_i(qspi_sdi),
   .spi2_clk_o(spi2_clk),.spi2_csn_o(spi2_csn),.spi2_sdo_o(spi2_sdo),.spi2_sdi_i(1'b0),
   .gpio_in_i(32'b0),.gpio_out_o(gpio_out),.gpio_dir_o(gpio_dir),
   .data_req_o(data_req),.data_gnt_i(data_gnt),.data_rvalid_i(data_rvalid),.data_addr_o(data_addr),.data_we_o(data_we),.data_be_o(data_be),.data_wdata_o(data_wdata),.data_rdata_i(data_rdata),.data_err_i(data_err),
   .jtag_tck_i(1'b0),.jtag_tms_i(1'b1),.jtag_trst_ni(1'b0),.jtag_tdi_i(1'b0),.jtag_tdo_o(jtag_tdo));

  bootrom_model #(.DEPTH(16384),.HEX_FILE("../../verif/soc/images/bootrom.hex")) u_bootrom(.clk_i(clk_i),.rst_ni(rst_ni),.req_i(bootrom_req),.gnt_o(bootrom_gnt),.rvalid_o(bootrom_rvalid),.addr_i(bootrom_addr),.we_i(bootrom_we),.be_i(bootrom_be),.wdata_i(bootrom_wdata),.rdata_o(bootrom_rdata),.err_o(bootrom_err));
  isram_model  #(.DEPTH(65536),.HEX_FILE("")) u_isram(.clk_i(clk_i),.rst_ni(rst_ni),.req_i(isram_req),.gnt_o(isram_gnt),.rvalid_o(isram_rvalid),.addr_i(isram_addr),.we_i(isram_we),.be_i(isram_be),.wdata_i(isram_wdata),.rdata_o(isram_rdata),.err_o(isram_err));
  dsram_model  #(.DEPTH(16384),.HEX_FILE("")) u_dsram(.clk_i(clk_i),.rst_ni(rst_ni),.req_i(data_req),.gnt_o(data_gnt),.rvalid_o(data_rvalid),.addr_i(data_addr),.we_i(data_we),.be_i(data_be),.wdata_i(data_wdata),.rdata_o(data_rdata),.err_o(data_err));
  spi_flash_model #(.INIT_FILE("../../verif/soc/images/app.flash.hex")) u_flash(.sck(qspi_clk),.csn(qspi_csn[0]),.mosi(qspi_sdo[0]),.miso(flash_miso));

  string transcript = "", line = "";
  bit saw_banner=0, saw_copied=0, saw_verdict=0;
  initial begin
    logic [7:0] ch;
    forever begin
      @(negedge uart_tx); repeat(UART_BIT/2) @(posedge clk_i);
      if (uart_tx !== 1'b0) continue;
      for (int b=0;b<8;b++) begin repeat(UART_BIT) @(posedge clk_i); ch[b]=uart_tx; end
      repeat(UART_BIT) @(posedge clk_i);
      transcript = {transcript, string'(ch)};
      if (ch==8'h0A) begin
        $display("[%0t] UART | %s", $time, line);
        if (!saw_banner  && has("secure boot ROM"))        begin saw_banner=1;  $display(">>> milestone: bootROM banner"); end
        if (!saw_copied  && has("image copied from SPI"))   begin saw_copied=1;  $display(">>> milestone: image copied to ISRAM"); end
        if (!saw_verdict && (has("FAILED")||has("VERIFIED")))begin saw_verdict=1; $display(">>> milestone: verification verdict reached"); end
        line = "";
      end else if (ch!=8'h0D) line = {line, string'(ch)};
    end
  end
  function automatic bit has(string s);
    for (int i=0;i+s.len()<=transcript.len();i++)
      if (transcript.substr(i,i+s.len()-1)==s) return 1;
    return 0;
  endfunction

  longint cyc = 0;
  always @(posedge clk_i) if (rst_ni) begin
    cyc++;
    if (cyc % 100000 == 0) $display("[%0t] heartbeat cyc=%0d uart_tx=%b flash_reads=%0d", $time, cyc, uart_tx, u_flash.reads);
  end

  initial begin
    repeat(20) @(posedge clk_i); rst_ni = 1;
    while (!saw_verdict && cyc < 3000000) @(posedge clk_i);
    repeat(4000) @(posedge clk_i);
    $display("\n================ GLS black-box summary (cyc=%0d) ================", cyc);
    $display("bootROM banner on UART        : %0d", has("secure boot ROM"));
    $display("image copied from SPI flash   : %0d", has("image copied from SPI"));
    $display("flash READ commands served    : %0d", u_flash.reads);
    $display("signature verification FAILED : %0d", has("signature verification FAILED"));
    $display("signature VERIFIED (unexpected): %0d", has("VERIFIED"));
    $display("firmware ran [APP] (unexpected): %0d", has("[APP]"));
    if (has("signature verification FAILED") && !has("[APP]"))
      $display("[gls_soc_tb] PASS -- key=0 netlist correctly rejects the signed image");
    else if (cyc >= 3000000)
      $display("[gls_soc_tb] INCOMPLETE -- cycle cap hit before verdict");
    else
      $display("[gls_soc_tb] UNEXPECTED -- check the transcript above");
    $finish;
  end

  initial begin #200ms; $display("[gls_soc_tb] TIMEOUT. UART so far:\n%s", transcript); $finish; end
endmodule : gls_soc_tb