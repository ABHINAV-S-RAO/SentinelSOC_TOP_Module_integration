// Behavioral Integrated Clock Gating (ICG) cell.
// Replace body with 22nm PDK ICG standard cell during synthesis.

// Module Accountability: Vibhu
// Verified on Xcelium via tb_clk_rst_ctrl and full-chip regressions

module soc_clk_gate (
  input  logic clk_i,
  input  logic en_i,
  input  logic test_en_i,
  output logic clk_o
);

  logic en_latched;

  // Transparent-low latch prevents glitches on clk_o when en_i toggles
  always_latch begin
    if (!clk_i) begin
      en_latched = en_i | test_en_i;
    end
  end

  assign clk_o = clk_i & en_latched;

endmodule