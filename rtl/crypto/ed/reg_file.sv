/* =============================================================================       
 DISCIPLINED REGISTER MAP:

 --- Persistent Storage Zone (24-31) ---
   REG[24]    = Constant 0
   REG[25]    = Constant 1
   REG[26]    = Constant d
   REG[27]    = Constant 2d
   REG[28]    = constant root i
   REG[29:31] = removed: never read or written (G is loaded into REG[4:7] by top_most)


 --- Active Execution Zone (0-23) ---

    STAGE 1 (Barrett Reduction)

   REG[0:3]   = Accumulator (X, Y, Z, T)   -> Actively mutating during loops
   REG[4:7]   = Operand (X, Y, Z, T)       -> Actively read during Additions
   REG[8]     = Hash_low    //Can be overwritten once used
   REG[9]     = Hash_hi     //Can be overwritten once used
   REG[10]    = mu_hi       //Can be overwritten once used
   REG[11]    = q           //Can be overwritten once used
   REG[12]    = mu_lo       //Can be overwritten once used
   REG[13:15] = Free for calc
   REG[16]    = Datascalar h   
   REG[17-19] = P1 storage (s * G)
   REG[20]    = R compressed
   REG[21]    = pubKey compressed
   REG[22]    = Empty for now
   REG[23]    = s

   NOTE (area): REG[6] (Z of the base point) and REG[22] (Z of saved R) always hold 1:
   they are only loaded with G_Z = 1 or copied from REG[2] right after a point
   decompression (REG[2] = CONST_ONE), or from each other. They are therefore not stored:
   reads of 6 and 22 return 1 and writes to them are dropped (see module body).

   Final thing ends with h in REG[16], REG[8:15] can be overwritten


   STAGE 2 (P1 = s*G)

   REG[0:3]   = Accumulator (X, Y, Z, T)   -> Actively mutating during loops
   REG[4:7]   = Operand (X, Y, Z, T)       -> Actively read during Additions
   REG[8:15]  = ALU Scratchpads (A-H)      -> Violently overwritten every cycle
   REG[16]    = Datascalar h   
   REG[17:19] = P1 storage (s * G)
   REG[20]    = R compressed
   REG[21]    = pubKey compressed
   REG[22]    = Empty for now
   REG[23]    = s

   Ends with P1 in REG[17:19], REG[4:7] and REG[23] can be used for other purposes

   STAGE 3a (h*pubKey)

   REG[0:3]   = Accumulator (X, Y, Z, T)   -> Actively mutating during loops
   REG[4:7]   = Decompressed pubKey
   REG[8:15]  = ALU Scratchpads (A-H)      -> Violently overwritten every cycle
   REG[16]    = Datascalar h   
   REG[17:19] = P1 storage (s * G)
   REG[20]    = R compressed
   REG[21]    = pubKey compressed
   REG[22]    = Empty for now
   REG[23]    = s

   Decompress pubkey from the previous step to REG[4:7], 
   Once the math is done, store h*pubKey in REG[4:7] itself or in the REG[8:15] Scratchpads

   STAGE 3b (R + stage 3a)

   REG[0:3]   = Accumulator (X, Y, Z, T)   -> Actively mutating during loops
   REG[4:7]   = h*pubKey
   REG[8:15]  = ALU Scratchpads (A-H)      -> Violently overwritten every cycle
   REG[16]    = Datascalar h   
   REG[17:19] = P1 storage (s * G)
   REG[20]    = R compressed
   REG[21]    = pubKey compressed
   REG[22]    = Empty for now
   REG[23]    = s

   Decompress R to [20:23], do the final math.

 We can always change the register mapping. 
 ============================================================================= */

module reg_file #(
    parameter WIDTH = 256,
    parameter DEPTH = 29,   // REG[0:28]; indices 29-31 are never addressed (see map above)
    parameter ADDR_W = $clog2(DEPTH)
)(
    input logic clk,  
    
    //Write
    input logic wr_enable,
    input logic [ADDR_W-1:0] wr_addr,
    input logic [WIDTH-1:0] data_in,
    
    //Read port A
    input logic [ADDR_W-1:0] A_select,
    output logic [WIDTH-1:0] A_out,
    
    //Read port B
    input logic [ADDR_W-1:0] B_select,
    output logic [WIDTH-1:0] B_out  
    );
    
    // REG[6] and REG[22] always hold the constant 1 (see the note above): no storage.
    localparam logic [ADDR_W-1:0] Z_ONE_A = 6;
    localparam logic [ADDR_W-1:0] Z_ONE_B = 22;

    //storage 
    logic [WIDTH-1:0] mem[0:DEPTH-1];
      
    always_ff @(posedge clk) begin
        if (wr_enable && wr_addr != Z_ONE_A && wr_addr != Z_ONE_B)
            mem[wr_addr] <= data_in;
    end    

    assign A_out = (A_select == Z_ONE_A || A_select == Z_ONE_B) ? WIDTH'(1) : mem[A_select];
    assign B_out = (B_select == Z_ONE_A || B_select == Z_ONE_B) ? WIDTH'(1) : mem[B_select];

`ifndef SYNTHESIS
    // Simulation only: the constant-1 assumption must hold for every write.
    always @(posedge clk) begin
        if (wr_enable && (wr_addr == Z_ONE_A || wr_addr == Z_ONE_B) && data_in !== WIDTH'(1))
            $error("reg_file: REG[%0d] written with a value other than 1", wr_addr);
    end
`endif
    
       
endmodule
