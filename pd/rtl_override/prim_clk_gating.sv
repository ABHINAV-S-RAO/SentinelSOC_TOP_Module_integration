// SYNTHESIS-ONLY override of lowRISC prim_generic prim_clock_gating.sv
// Maps the behavioural latch+AND ICG to the Nangate45 integrated clock gate.
module prim_clock_gating #(
  parameter bit NoFpgaGate    = 1'b0,
  parameter bit FpgaBufGlobal = 1'b1
) (
  input        clk_i,
  input        en_i,
  input        test_en_i,
  output logic clk_o
);
  CLKGATETST_X1 u_icg (
    .CK  ( clk_i     ),
    .E   ( en_i      ),
    .SE  ( test_en_i ),
    .GCK ( clk_o     )
  );
endmodule