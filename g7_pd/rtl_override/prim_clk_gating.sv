// SYNTHESIS-ONLY override of lowRISC prim_generic prim_clock_gating.sv
// Maps the behavioural latch+AND ICG to the Sky130 integrated clock gate.
module prim_clock_gating #(
  parameter bit NoFpgaGate    = 1'b0,
  parameter bit FpgaBufGlobal = 1'b1
) (
  input        clk_i,
  input        en_i,
  input        test_en_i,
  output logic clk_o
);
  sky130_fd_sc_hd__sdlclkp_4 u_icg (
    .CLK  ( clk_i     ),
    .GATE   ( en_i      ),
    .SCE  ( test_en_i ),
    .GCLK ( clk_o     )
  );
endmodule