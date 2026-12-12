// SYNTHESIS-ONLY override of rtl/soc/soc_clk_gate.sv
// Maps the behavioural latch+AND ICG to the Sky130 integrated clock gate.
module soc_clk_gate (
  input  logic clk_i,
  input  logic en_i,
  input  logic test_en_i,
  output logic clk_o
);
  sky130_fd_sc_hd__sdlclkp_4 u_icg (
    .CLK  ( clk_i     ),
    .GATE   ( en_i      ),
    .SCE  ( test_en_i ),
    .GCLK ( clk_o     )
  );
endmodule