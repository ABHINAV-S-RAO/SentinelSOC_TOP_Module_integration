// SYNTHESIS-ONLY override of rtl/soc/soc_clk_gate.sv
// Maps the behavioural latch+AND ICG to the Nangate45 integrated clock gate.
module soc_clk_gate (
  input  logic clk_i,
  input  logic en_i,
  input  logic test_en_i,
  output logic clk_o
);
  CLKGATETST_X1 u_icg (
    .CK  ( clk_i     ),
    .E   ( en_i      ),
    .SE  ( test_en_i ),
    .GCK ( clk_o     )
  );
endmodule