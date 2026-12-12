`timescale 1ns / 1ps
// SYNTHESIS/GLS OVERRIDE of rtl/crypto/otp.sv.
// Models a production-fused OTP: the public key is a hardware constant, so it
// survives synthesis (the real otp.sv leaves otp_mem unwritten on-chip, so it
// optimises to 0). FUSED_PUBKEY here is the TEST-ONLY key that app.flash.hex is
// signed with (software/tools/sign_image.py TEST_SEED), so a correctly signed
// image verifies at gate level. NOT for the production GDS.
module otp #(
    parameter RD_ADDRW     = 3,
    parameter PUB_KEY_BITS = 256,
    parameter PROG_ADDRW   = $clog2(PUB_KEY_BITS) + 1
)(
    input  logic clk,
    input  logic rst,
    input  logic boot_active,
    input  logic rd_en,
    input  logic [RD_ADDRW-1:0] rd_addr,
    output logic [31:0] rd_data,
    input  logic prog_en,
    input  logic [PROG_ADDRW-1:0] prog_addr,
    input  logic prog_data,
    input  logic test_mode,
    output logic otp_lock
);
    localparam logic [PUB_KEY_BITS-1:0] FUSED_PUBKEY =
        256'h01e7a9a0_55a2d6ed_911f5a9b_66c99261_f5b88156_97a992c9_6f19a1b3_4deafd99;

    wire [PUB_KEY_BITS-1:0] otp_mem = FUSED_PUBKEY;

    always_comb begin
        if (boot_active && rd_en) rd_data = otp_mem[rd_addr*32 +: 32];
        else                      rd_data = 32'h0;
    end

    assign otp_lock = 1'b0;

    logic unused;
    assign unused = prog_en & prog_data & test_mode & clk & rst & (|prog_addr);
endmodule