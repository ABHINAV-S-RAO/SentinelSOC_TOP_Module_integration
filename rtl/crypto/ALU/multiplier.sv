// -----------------------------------------------------------------------------
// Module: mult
// Description: 256x256 unsigned multiplier optimized for area (64x32 array).
// Architecture: Iterative 64x32 product scanning (column by column, 32-bit columns).
// Latency: 34 cycles fixed (1 cycle setup + 32 multiply cycles + 1 flush cycle)
//
// Protocol (unchanged):
// - Assert 'start' to begin.
// - 'done' will assert when calculation is complete and hold HIGH.
// - Output 'p' is fully registered and valid while 'done' is HIGH.
// - Asserting 'start' at any time (even mid-calculation) will abort and restart.
// - Holding 'start' high for multiple cycles will continuously re-initiate
//   the operation; computation begins on the first cycle 'start' is low.
//
// How it works:
//   a is split into 4 words of 64 bits (index i), b into 8 digits of 32 bits (index j).
//   The 32 products a_i*b_j (64x32 -> 96 bits, weight 2^(64i+32j)) are formed in column
//   order (k = 2i+j = 0..13). Each cycle: operands of the NEXT product are selected into
//   op_a/op_b (registered), the current product is multiplied into prod_r (registered),
//   and the previous product is added to a column accumulator. When a column is complete,
//   its low 32 bits are one finished word of p; the accumulator shifts right by 32.
// -----------------------------------------------------------------------------

module mult (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         start,
    input  logic [255:0] a,
    input  logic [255:0] b,
    output logic         done,
    output logic [511:0] p
);

    typedef enum logic [1:0] {
        IDLE,
        CALC,
        DONE
    } state_t;

    state_t       state;
    logic [255:0] a_reg, b_reg;
    logic [511:0] p_reg;
    logic [5:0]   count;

    // Operands of the product being multiplied, and its registered product
    logic [63:0]  op_a;
    logic [31:0]  op_b;
    logic [95:0]  prod_r;

    // Column accumulator: a column sums at most 4 products (< 2^98) plus a carry from
    // the previous column (< 2^67), so 104 bits is enough.
    logic [103:0] acc, acc_in, acc_next;
    logic         col_first;    // prod_r is the first product of its column
    logic         col_last;     // prod_r is the last product of its column
    logic [3:0]   col_word;     // column number (= word of p finished when col_last)

    // Next product's (i, j), in column order. 'count' is the product being multiplied
    // now, so this is the entry for count+1.
    logic [1:0] nxt_i;
    logic [2:0] nxt_j;
    always_comb begin
        unique case (count)
            6'd0 :   begin nxt_i = 2'd0; nxt_j = 3'd1; end  // product 1
            6'd1 :   begin nxt_i = 2'd0; nxt_j = 3'd2; end  // product 2
            6'd2 :   begin nxt_i = 2'd1; nxt_j = 3'd0; end  // product 3
            6'd3 :   begin nxt_i = 2'd0; nxt_j = 3'd3; end  // product 4
            6'd4 :   begin nxt_i = 2'd1; nxt_j = 3'd1; end  // product 5
            6'd5 :   begin nxt_i = 2'd0; nxt_j = 3'd4; end  // product 6
            6'd6 :   begin nxt_i = 2'd1; nxt_j = 3'd2; end  // product 7
            6'd7 :   begin nxt_i = 2'd2; nxt_j = 3'd0; end  // product 8
            6'd8 :   begin nxt_i = 2'd0; nxt_j = 3'd5; end  // product 9
            6'd9 :   begin nxt_i = 2'd1; nxt_j = 3'd3; end  // product 10
            6'd10:   begin nxt_i = 2'd2; nxt_j = 3'd1; end  // product 11
            6'd11:   begin nxt_i = 2'd0; nxt_j = 3'd6; end  // product 12
            6'd12:   begin nxt_i = 2'd1; nxt_j = 3'd4; end  // product 13
            6'd13:   begin nxt_i = 2'd2; nxt_j = 3'd2; end  // product 14
            6'd14:   begin nxt_i = 2'd3; nxt_j = 3'd0; end  // product 15
            6'd15:   begin nxt_i = 2'd0; nxt_j = 3'd7; end  // product 16
            6'd16:   begin nxt_i = 2'd1; nxt_j = 3'd5; end  // product 17
            6'd17:   begin nxt_i = 2'd2; nxt_j = 3'd3; end  // product 18
            6'd18:   begin nxt_i = 2'd3; nxt_j = 3'd1; end  // product 19
            6'd19:   begin nxt_i = 2'd1; nxt_j = 3'd6; end  // product 20
            6'd20:   begin nxt_i = 2'd2; nxt_j = 3'd4; end  // product 21
            6'd21:   begin nxt_i = 2'd3; nxt_j = 3'd2; end  // product 22
            6'd22:   begin nxt_i = 2'd1; nxt_j = 3'd7; end  // product 23
            6'd23:   begin nxt_i = 2'd2; nxt_j = 3'd5; end  // product 24
            6'd24:   begin nxt_i = 2'd3; nxt_j = 3'd3; end  // product 25
            6'd25:   begin nxt_i = 2'd2; nxt_j = 3'd6; end  // product 26
            6'd26:   begin nxt_i = 2'd3; nxt_j = 3'd4; end  // product 27
            6'd27:   begin nxt_i = 2'd2; nxt_j = 3'd7; end  // product 28
            6'd28:   begin nxt_i = 2'd3; nxt_j = 3'd5; end  // product 29
            6'd29:   begin nxt_i = 2'd3; nxt_j = 3'd6; end  // product 30
            6'd30:   begin nxt_i = 2'd3; nxt_j = 3'd7; end  // product 31
            default: begin nxt_i = 2'd0; nxt_j = 3'd0; end  // not used
        endcase
    end

    logic [63:0] sel_a;
    logic [31:0] sel_b;
    always_comb begin
        case (nxt_i)
            2'd0:    sel_a = a_reg[63:0];
            2'd1:    sel_a = a_reg[127:64];
            2'd2:    sel_a = a_reg[191:128];
            default: sel_a = a_reg[255:192];
        endcase
        case (nxt_j)
            3'd0:    sel_b = b_reg[31:0];
            3'd1:    sel_b = b_reg[63:32];
            3'd2:    sel_b = b_reg[95:64];
            3'd3:    sel_b = b_reg[127:96];
            3'd4:    sel_b = b_reg[159:128];
            3'd5:    sel_b = b_reg[191:160];
            3'd6:    sel_b = b_reg[223:192];
            default: sel_b = b_reg[255:224];
        endcase
    end

    // Column bookkeeping for the product held in prod_r. At 'count' = n (n >= 1) prod_r
    // holds product n-1.
    always_comb begin
        col_first = 1'b0;
        col_last  = 1'b0;
        col_word  = 4'd0;
        unique case (count)
            6'd1 :   begin col_first = 1'b1; col_last = 1'b1; col_word = 4'd0; end
            6'd2 :   begin col_first = 1'b1; col_last = 1'b1; col_word = 4'd1; end
            6'd3 :   begin col_first = 1'b1;                  col_word = 4'd2; end
            6'd4 :   begin                  col_last = 1'b1; col_word = 4'd2; end
            6'd5 :   begin col_first = 1'b1;                  col_word = 4'd3; end
            6'd6 :   begin                  col_last = 1'b1; col_word = 4'd3; end
            6'd7 :   begin col_first = 1'b1;                  col_word = 4'd4; end
            6'd8 :   begin                                   col_word = 4'd4; end
            6'd9 :   begin                  col_last = 1'b1; col_word = 4'd4; end
            6'd10:   begin col_first = 1'b1;                  col_word = 4'd5; end
            6'd11:   begin                                   col_word = 4'd5; end
            6'd12:   begin                  col_last = 1'b1; col_word = 4'd5; end
            6'd13:   begin col_first = 1'b1;                  col_word = 4'd6; end
            6'd14:   begin                                   col_word = 4'd6; end
            6'd15:   begin                                   col_word = 4'd6; end
            6'd16:   begin                  col_last = 1'b1; col_word = 4'd6; end
            6'd17:   begin col_first = 1'b1;                  col_word = 4'd7; end
            6'd18:   begin                                   col_word = 4'd7; end
            6'd19:   begin                                   col_word = 4'd7; end
            6'd20:   begin                  col_last = 1'b1; col_word = 4'd7; end
            6'd21:   begin col_first = 1'b1;                  col_word = 4'd8; end
            6'd22:   begin                                   col_word = 4'd8; end
            6'd23:   begin                  col_last = 1'b1; col_word = 4'd8; end
            6'd24:   begin col_first = 1'b1;                  col_word = 4'd9; end
            6'd25:   begin                                   col_word = 4'd9; end
            6'd26:   begin                  col_last = 1'b1; col_word = 4'd9; end
            6'd27:   begin col_first = 1'b1;                  col_word = 4'd10; end
            6'd28:   begin                  col_last = 1'b1; col_word = 4'd10; end
            6'd29:   begin col_first = 1'b1;                  col_word = 4'd11; end
            6'd30:   begin                  col_last = 1'b1; col_word = 4'd11; end
            6'd31:   begin col_first = 1'b1; col_last = 1'b1; col_word = 4'd12; end
            6'd32:   begin col_first = 1'b1; col_last = 1'b1; col_word = 4'd13; end
            default: begin end
        endcase
    end

    assign acc_in   = col_first ? {32'd0, acc[103:32]} : acc;
    assign acc_next = acc_in + {8'd0, prod_r};

    // ---------------------------------------------------------
    // Control FSM, operand/product registers, accumulator
    // ---------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            count <= '0;
            p_reg <= '0;
            done  <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        count <= '0;
                        done  <= 1'b0;
                        state <= CALC;
                    end
                end

                CALC: begin
                    if (start) begin
                        // Abort and restart
                        count <= '0;
                        done  <= 1'b0;
                    end else begin
                        count <= count + 6'd1;

                        // Column complete: store its finished word(s) of p.
                        if (count != 6'd0 && col_last) begin
                            case (col_word)
                                4'd0 : p_reg[31:0] <= acc_next[31:0];
                                4'd1 : p_reg[63:32] <= acc_next[31:0];
                                4'd2 : p_reg[95:64] <= acc_next[31:0];
                                4'd3 : p_reg[127:96] <= acc_next[31:0];
                                4'd4 : p_reg[159:128] <= acc_next[31:0];
                                4'd5 : p_reg[191:160] <= acc_next[31:0];
                                4'd6 : p_reg[223:192] <= acc_next[31:0];
                                4'd7 : p_reg[255:224] <= acc_next[31:0];
                                4'd8 : p_reg[287:256] <= acc_next[31:0];
                                4'd9 : p_reg[319:288] <= acc_next[31:0];
                                4'd10: p_reg[351:320] <= acc_next[31:0];
                                4'd11: p_reg[383:352] <= acc_next[31:0];
                                4'd12: p_reg[415:384] <= acc_next[31:0];
                                default: begin
                                    p_reg[447:416] <= acc_next[31:0];
                                    p_reg[511:448] <= acc_next[95:32];
                                end
                            endcase
                        end

                        // Exit on count == 32. Product 31 is added on this exact edge,
                        // and the last three words of p are stored with it.
                        if (count == 6'd32) begin
                            state <= DONE;
                            done  <= 1'b1;
                            count <= '0;
                        end
                    end
                end

                DONE: begin
                    if (start) begin
                        // Immediate restart from DONE state
                        count <= '0;
                        done  <= 1'b0;
                        state <= CALC;
                    end
                    // 'done' remains high until 'start' is asserted
                end

                default: state <= IDLE;
            endcase
        end
    end

    // Datapath registers (no reset needed: loaded before use)
    always_ff @(posedge clk) begin
        if (start) begin
            // Load inputs; product 0 is a_0 * b_0
            a_reg <= a;
            b_reg <= b;
            op_a  <= a[63:0];
            op_b  <= b[31:0];
            acc   <= '0;
        end else if (state == CALC) begin
            op_a   <= sel_a;
            op_b   <= sel_b;
            prod_r <= op_a * op_b;
            if (count != 6'd0) acc <= acc_next;
        end
    end

    // Output assignment (p_reg is a flip-flop output, so p is fully registered)
    assign p = p_reg;

endmodule
