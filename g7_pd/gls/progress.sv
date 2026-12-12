`timescale 1ns/1ps
// prints the simulation time every 10k clock cycles so a long run can be watched
module g7_progress;
  initial forever begin
    #200us;
    $display("[progress] t=%0t", $time);
    $fflush;
  end
endmodule