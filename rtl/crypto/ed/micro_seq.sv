module micro_sequencer (
    input  logic        clk, rst_n, start_seq, mult_done, cmp_flag,
    input  logic [4:0]  seq_id, 

    output logic [4:0]  a_sel, b_sel, dest_sel,
    output logic        reg_we, seq_done, 
    output logic [2:0]  alu_op,
    output logic        sel_hi,
    output logic        mult_kick,
    output logic        mod_p_en
);
    // --- ALU Opcodes ---
    localparam OP_ADD             = 3'b000;
    localparam OP_SUB_CND         = 3'b001;
    localparam OP_MULT            = 3'b010;
    localparam OP_CMP             = 3'b011;
    localparam OP_PASS            = 3'b100;
    localparam OP_SUB_RAW         = 3'b101;
    localparam OP_LOAD_COMPRESSED = 3'b110; 
    localparam OP_COND_NEGATE     = 3'b111; 

    typedef enum logic [2:0] { S_IDLE, S_START, S_WAIT_DROP, S_EXE, S_WRITE } sub_step_t;
    sub_step_t sub_step;
    logic [5:0] step_counter; 
    logic [2:0] rom_alu_op;
    
    // --- Internal Wires & Registers ---
    logic rom_is_last_step;    
    logic seq_done_reg;    

    // (timing) The ROM is looked up one cycle ahead and its outputs are registered, so the
    // state -> seq_id -> ROM decode is no longer in series with the register-file read and
    // the ALU. The registered values are loaded on the same edge that enters S_START, so
    // they are valid in exactly the cycles the combinational ones were: no cycle changes.
    logic [4:0] rom_a_sel, rom_b_sel, rom_dest_sel;
    logic       rom_sel_hi, rom_mod_p_en;
    logic [2:0] cur_alu_op;     // registered ROM output for the step being executed
    logic       cur_last;       // registered rom_is_last_step of that step
    logic [5:0] rom_step;       // step being looked up (the next one)
    logic       load_step;
    assign rom_step  = (sub_step == S_IDLE) ? 6'd0 : step_counter + 6'd1;
    assign load_step = ((sub_step == S_IDLE) && start_seq) ||
                       ((sub_step == S_WRITE) && !cur_last);
    

    assign seq_done   = seq_done_reg;
    

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            step_counter   <= 0;
            sub_step       <= S_IDLE;
            reg_we         <= 1'b0;
            seq_done_reg   <= 1'b0;
            
        end else begin
            reg_we <= 1'b0; 
            case (sub_step)
                S_IDLE: begin
                    seq_done_reg   <= 1'b0;
                    
                    if (start_seq) begin
                        step_counter <= 0;
                        sub_step     <= S_START;
                    end
                end
                S_START: begin
                    if (cur_alu_op == OP_MULT) sub_step <= S_WAIT_DROP; 
                    else                       sub_step <= S_EXE;       
                end
                S_WAIT_DROP: begin
                    sub_step <= S_EXE; 
                end
                S_EXE: begin
                    if (cur_alu_op != OP_MULT || mult_done) begin
                        sub_step <= S_WRITE;
                        reg_we   <= 1'b1;
                    end
                end
                S_WRITE: begin
                    if (cur_last) begin
                        seq_done_reg   <= 1'b1;                         
                        sub_step       <= S_IDLE;
                    end else begin
                        step_counter <= step_counter + 6'd1;
                        sub_step     <= S_START;
                    end
                end
                default: sub_step <= S_IDLE;
            endcase
        end
    end
    
    
    always_comb begin
        rom_a_sel = '0; rom_b_sel = '0; rom_dest_sel = '0; rom_sel_hi = '0;
        rom_alu_op = OP_PASS; 
        rom_is_last_step = 1'b0;        
        rom_mod_p_en         = 1'b0;        

        case (seq_id)
            5'd0: begin // BARRETT REDUCTION
                case (rom_step)
                    6'd0:  begin rom_a_sel=5'd9;  rom_b_sel=5'd10; rom_alu_op=OP_MULT;    rom_sel_hi=1'b0; rom_dest_sel=5'd15; end
                    6'd1:  begin rom_a_sel=5'd9;  rom_b_sel=5'd12; rom_alu_op=OP_MULT;    rom_sel_hi=1'b1; rom_dest_sel=5'd13; end
                    6'd2:  begin rom_a_sel=5'd15; rom_b_sel=5'd13; rom_alu_op=OP_ADD;     rom_sel_hi=1'b0; rom_dest_sel=5'd15; end
                    6'd3:  begin rom_a_sel=5'd8;  rom_b_sel=5'd10; rom_alu_op=OP_MULT;    rom_sel_hi=1'b1; rom_dest_sel=5'd13; end
                    6'd4:  begin rom_a_sel=5'd15; rom_b_sel=5'd13; rom_alu_op=OP_ADD;     rom_sel_hi=1'b0; rom_dest_sel=5'd9;  end
                    6'd5:  begin rom_a_sel=5'd9;  rom_b_sel=5'd11; rom_alu_op=OP_MULT;    rom_sel_hi=1'b0; rom_dest_sel=5'd15; end
                    6'd6:  begin rom_a_sel=5'd8;  rom_b_sel=5'd15; rom_alu_op=OP_SUB_RAW; rom_sel_hi=1'b0; rom_dest_sel=5'd15; end
                    6'd7:  begin rom_a_sel=5'd15; rom_b_sel=5'd11; rom_alu_op=OP_SUB_CND; rom_sel_hi=1'b0; rom_dest_sel=5'd15; end
                    6'd8:  begin rom_a_sel=5'd15; rom_b_sel=5'd11; rom_alu_op=OP_SUB_CND; rom_sel_hi=1'b0; rom_dest_sel=5'd15; end
                    6'd9:  begin rom_a_sel=5'd15; rom_b_sel=5'd11; rom_alu_op=OP_SUB_CND; rom_sel_hi=1'b0; rom_dest_sel=5'd16; rom_is_last_step=1'b1; end
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd1: begin // POINT DOUBLING
                rom_mod_p_en = 1'b1; 
                case (rom_step)
                    6'd0:  begin rom_a_sel=5'd0;  rom_b_sel=5'd0;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd8;  end 
                    6'd1:  begin rom_a_sel=5'd1;  rom_b_sel=5'd1;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd9;  end 
                    6'd2:  begin rom_a_sel=5'd2;  rom_b_sel=5'd2;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd10; end 
                    6'd3:  begin rom_a_sel=5'd10; rom_b_sel=5'd10; rom_alu_op=OP_ADD;     rom_dest_sel=5'd10; end 
                    6'd4:  begin rom_a_sel=5'd0;  rom_b_sel=5'd1;  rom_alu_op=OP_ADD;     rom_dest_sel=5'd11; end 
                    6'd5:  begin rom_a_sel=5'd11; rom_b_sel=5'd11; rom_alu_op=OP_MULT;    rom_dest_sel=5'd11; end 
                    6'd6:  begin rom_a_sel=5'd8;  rom_b_sel=5'd9;  rom_alu_op=OP_ADD;     rom_dest_sel=5'd12; end 
                    6'd7:  begin rom_a_sel=5'd11; rom_b_sel=5'd12; rom_alu_op=OP_SUB_RAW; rom_dest_sel=5'd11; end 
                    6'd8:  begin rom_a_sel=5'd9;  rom_b_sel=5'd8;  rom_alu_op=OP_SUB_RAW; rom_dest_sel=5'd13; end 
                    6'd9:  begin rom_a_sel=5'd10; rom_b_sel=5'd13; rom_alu_op=OP_SUB_RAW; rom_dest_sel=5'd14; end 
                    6'd10: begin rom_a_sel=5'd11; rom_b_sel=5'd14; rom_alu_op=OP_MULT;    rom_dest_sel=5'd0;  end 
                    6'd11: begin rom_a_sel=5'd13; rom_b_sel=5'd12; rom_alu_op=OP_MULT;    rom_dest_sel=5'd1;  end 
                    6'd12: begin rom_a_sel=5'd11; rom_b_sel=5'd12; rom_alu_op=OP_MULT;    rom_dest_sel=5'd3;  end 
                    6'd13: begin rom_a_sel=5'd14; rom_b_sel=5'd13; rom_alu_op=OP_MULT;    rom_dest_sel=5'd2;  rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd2: begin // POINT ADDITION
                rom_mod_p_en = 1'b1; 
                case (rom_step)
                    6'd0:  begin rom_a_sel=5'd1;  rom_b_sel=5'd0;  rom_alu_op=OP_SUB_RAW; rom_dest_sel=5'd8;  end 
                    6'd1:  begin rom_a_sel=5'd5;  rom_b_sel=5'd4;  rom_alu_op=OP_SUB_RAW; rom_dest_sel=5'd9;  end 
                    6'd2:  begin rom_a_sel=5'd8;  rom_b_sel=5'd9;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd8;  end 
                    6'd3:  begin rom_a_sel=5'd1;  rom_b_sel=5'd0;  rom_alu_op=OP_ADD;     rom_dest_sel=5'd9;  end 
                    6'd4:  begin rom_a_sel=5'd5;  rom_b_sel=5'd4;  rom_alu_op=OP_ADD;     rom_dest_sel=5'd10; end 
                    6'd5:  begin rom_a_sel=5'd9;  rom_b_sel=5'd10; rom_alu_op=OP_MULT;    rom_dest_sel=5'd9;  end 
                    6'd6:  begin rom_a_sel=5'd27; rom_b_sel=5'd7;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd10; end 
                    6'd7:  begin rom_a_sel=5'd3;  rom_b_sel=5'd10; rom_alu_op=OP_MULT;    rom_dest_sel=5'd10; end 
                    6'd8:  begin rom_a_sel=5'd6;  rom_b_sel=5'd6;  rom_alu_op=OP_ADD;     rom_dest_sel=5'd11; end 
                    6'd9:  begin rom_a_sel=5'd2;  rom_b_sel=5'd11; rom_alu_op=OP_MULT;    rom_dest_sel=5'd11; end 
                    6'd10: begin rom_a_sel=5'd9;  rom_b_sel=5'd8;  rom_alu_op=OP_SUB_RAW; rom_dest_sel=5'd12; end 
                    6'd11: begin rom_a_sel=5'd9;  rom_b_sel=5'd8;  rom_alu_op=OP_ADD;     rom_dest_sel=5'd8;  end 
                    6'd12: begin rom_a_sel=5'd11; rom_b_sel=5'd10; rom_alu_op=OP_SUB_RAW; rom_dest_sel=5'd13; end 
                    6'd13: begin rom_a_sel=5'd11; rom_b_sel=5'd10; rom_alu_op=OP_ADD;     rom_dest_sel=5'd14; end 
                    6'd14: begin rom_a_sel=5'd12; rom_b_sel=5'd13; rom_alu_op=OP_MULT;    rom_dest_sel=5'd0;  end 
                    6'd15: begin rom_a_sel=5'd14; rom_b_sel=5'd8;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd1;  end 
                    6'd16: begin rom_a_sel=5'd12; rom_b_sel=5'd8;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd3;  end 
                    6'd17: begin rom_a_sel=5'd13; rom_b_sel=5'd14; rom_alu_op=OP_MULT;    rom_dest_sel=5'd2;  rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd3: begin // INIT NEUTRAL POINT
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd24; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd0; end 
                    6'd1: begin rom_a_sel=5'd25; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd1; end 
                    6'd2: begin rom_a_sel=5'd25; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd2; end 
                    6'd3: begin rom_a_sel=5'd24; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd3; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd4: begin // EXPORT SCALAR S
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd23; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd23; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd5: begin // SAVE P1
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd0; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd17; end
                    6'd1: begin rom_a_sel=5'd1; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd18; end
                    6'd2: begin rom_a_sel=5'd2; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd19; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd6: begin // CALC UV
                rom_mod_p_en = 1'b1;
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd8;  rom_b_sel=5'd8;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd9;  end 
                    6'd1: begin rom_a_sel=5'd9;  rom_b_sel=5'd25; rom_alu_op=OP_SUB_RAW; rom_dest_sel=5'd15; end 
                    6'd2: begin rom_a_sel=5'd26; rom_b_sel=5'd9;  rom_alu_op=OP_MULT;    rom_dest_sel=5'd9;  end 
                    6'd3: begin rom_a_sel=5'd9;  rom_b_sel=5'd25; rom_alu_op=OP_ADD;     rom_dest_sel=5'd10; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd7: begin // INIT EXP ENGINE
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd10; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd12; end 
                    6'd1: begin rom_a_sel=5'd25; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd11; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd8: begin // EXP SQUARE
                rom_mod_p_en = 1'b1;
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd11; rom_b_sel=5'd11; rom_alu_op=OP_MULT; rom_dest_sel=5'd11; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd9: begin // EXP MULT BASE
                rom_mod_p_en = 1'b1;
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd11; rom_b_sel=5'd12; rom_alu_op=OP_MULT; rom_dest_sel=5'd11; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd10: begin // CALC XSQ
                rom_mod_p_en = 1'b1;
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd15; rom_b_sel=5'd11; rom_alu_op=OP_MULT; rom_dest_sel=5'd13; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd11: begin // LOAD PUBKEY TO PORT
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd21; rom_b_sel=5'd0; rom_alu_op=OP_LOAD_COMPRESSED; rom_dest_sel=5'd8; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd12: begin // LOAD R TO PORT
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd20; rom_b_sel=5'd0; rom_alu_op=OP_LOAD_COMPRESSED; rom_dest_sel=5'd8; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd13: begin // INIT EXP ENGINE FOR XSQ
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd13; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd12; end 
                    6'd1: begin rom_a_sel=5'd25; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd11; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd14: begin // FUDGE CHECK
                rom_mod_p_en = 1'b1; // First is mult, second is cmp. Cmp ignores rom_mod_p_en naturally.
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd11; rom_b_sel=5'd11; rom_alu_op=OP_MULT; rom_dest_sel=5'd14; end 
                    6'd1: begin rom_a_sel=5'd14; rom_b_sel=5'd13; rom_alu_op=OP_CMP;  rom_dest_sel=5'd14; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd15: begin // MULT SQRTM1
                rom_mod_p_en = 1'b1;
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd11; rom_b_sel=5'd28; rom_alu_op=OP_MULT; rom_dest_sel=5'd11; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd16: begin // FIX X SIGN
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd11; rom_b_sel=5'd0; rom_alu_op=OP_COND_NEGATE; rom_dest_sel=5'd11; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd17: begin // PACK POINT
                rom_mod_p_en = 1'b1;
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd11; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd0; end 
                    6'd1: begin rom_a_sel=5'd8;  rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd1; end 
                    6'd2: begin rom_a_sel=5'd25; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd2; end 
                    6'd3: begin rom_a_sel=5'd11; rom_b_sel=5'd8; rom_alu_op=OP_MULT; rom_dest_sel=5'd3; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd18: begin // SAVE R
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd0; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd20; end 
                    6'd1: begin rom_a_sel=5'd1; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd21; end 
                    6'd2: begin rom_a_sel=5'd2; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd22; end 
                    6'd3: begin rom_a_sel=5'd3; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd23; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd19: begin // LOAD A TO BASE
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd0; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd4; end 
                    6'd1: begin rom_a_sel=5'd1; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd5; end 
                    6'd2: begin rom_a_sel=5'd2; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd6; end 
                    6'd3: begin rom_a_sel=5'd3; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd7; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd20: begin // LOAD R TO BASE
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd20; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd4; end 
                    6'd1: begin rom_a_sel=5'd21; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd5; end 
                    6'd2: begin rom_a_sel=5'd22; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd6; end 
                    6'd3: begin rom_a_sel=5'd23; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd7; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd21: begin // VERIFY X
                rom_mod_p_en = 1'b1;
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd17; rom_b_sel=5'd2;  rom_alu_op=OP_MULT; rom_dest_sel=5'd14; end 
                    6'd1: begin rom_a_sel=5'd0;  rom_b_sel=5'd19; rom_alu_op=OP_MULT; rom_dest_sel=5'd15; end 
                    6'd2: begin rom_a_sel=5'd14; rom_b_sel=5'd15; rom_alu_op=OP_CMP;  rom_dest_sel=5'd14; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd22: begin // VERIFY Y
                rom_mod_p_en = 1'b1;
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd18; rom_b_sel=5'd2;  rom_alu_op=OP_MULT; rom_dest_sel=5'd14; end 
                    6'd1: begin rom_a_sel=5'd1;  rom_b_sel=5'd19; rom_alu_op=OP_MULT; rom_dest_sel=5'd15; end 
                    6'd2: begin rom_a_sel=5'd14; rom_b_sel=5'd15; rom_alu_op=OP_CMP;  rom_dest_sel=5'd14; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd23: begin // EXPORT H SCALAR
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd16; rom_b_sel=5'd0; rom_alu_op=OP_PASS; rom_dest_sel=5'd16; rom_is_last_step=1'b1; end 
                    default: rom_is_last_step=1'b1;
                endcase
            end

            5'd24: begin // CHECK S < L (cmp_flag = S >= L; result written back unchanged)
                case (rom_step)
                    6'd0: begin rom_a_sel=5'd23; rom_b_sel=5'd11; rom_alu_op=OP_CMP; rom_dest_sel=5'd23; rom_is_last_step=1'b1; end
                    default: rom_is_last_step=1'b1;
                endcase
            end

            default: rom_is_last_step = 1'b1;
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_sel <= '0; b_sel <= '0; dest_sel <= '0;
            sel_hi <= 1'b0; mod_p_en <= 1'b0;
            cur_alu_op <= OP_PASS; cur_last <= 1'b0;
        end else if (load_step) begin
            a_sel <= rom_a_sel; b_sel <= rom_b_sel; dest_sel <= rom_dest_sel;
            sel_hi <= rom_sel_hi; mod_p_en <= rom_mod_p_en;
            cur_alu_op <= rom_alu_op; cur_last <= rom_is_last_step;
        end
    end

    assign alu_op = cur_alu_op;
    assign mult_kick = (sub_step == S_WAIT_DROP);
endmodule