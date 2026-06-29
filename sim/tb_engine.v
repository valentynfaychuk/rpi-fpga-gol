`timescale 1ns/1ps
// Seed a glider, run 4 generations through the full engine (grid + updater + gen
// controller), read the grid back through the display port, and check the glider
// glided to (3,3). Validates the controller's read/write pipeline & double buffer.
//   iverilog -g2012 -o /tmp/te sim/tb_engine.v rtl/life_engine.v rtl/life_core.v rtl/dpram.v && vvp /tmp/te
module tb;
  localparam W=16, H=16, N=W*H;
  reg clk=0; always #5 clk=~clk;
  reg rst=1, tick=0; reg [16:0] raddr; wire rcell;
  life_engine #(.W(W),.H(H),.SIM_SEED(1)) eng(
    .clk(clk),.rst(rst),.tick(tick),.rclk(clk),.raddr(raddr),.rcell(rcell));

  reg [0:0] g [0:N-1];
  integer i,gen,x,y;
  task readgrid;
    integer a;
    begin
      for (a=0;a<N;a=a+1) begin raddr=a; @(posedge clk); @(posedge clk); g[a]=rcell; end
    end
  endtask
  initial begin
    raddr=0;
    repeat(5) @(posedge clk); rst=0;
    repeat(2*N+50) @(posedge clk);            // wait for seed phase
    for (gen=0; gen<4; gen=gen+1) begin
      @(negedge clk); tick=1; @(negedge clk); tick=0;
      repeat(2*N+W+80) @(posedge clk);        // let the generation finish
      $display("after gen %0d: st=%0d gw=%0d", gen, eng.st, eng.gw);
      readgrid;
      $write("   "); for (x=1;x<8;x=x+1) $write("%0s", g[2*W+x]?"#":".");
      $write(" / "); for (x=1;x<8;x=x+1) $write("%0s", g[3*W+x]?"#":".");
      $write(" / "); for (x=1;x<8;x=x+1) $write("%0s", g[4*W+x]?"#":"."); $write("\n");
    end
    readgrid;
    $display("=== grid after 4 gens (glider should be at +1,+1 = around (3..5,3..5)) ===");
    for (y=1;y<8;y=y+1) begin
      $write("  ");
      for (x=1;x<8;x=x+1) $write("%0s", g[y*W+x]?"#":".");
      $write("\n");
    end
    // glider after 4 gens: (3,4),(4,5),(5,3),(5,4),(5,5)
    if (g[3*W+4] && g[4*W+5] && g[5*W+3] && g[5*W+4] && g[5*W+5])
      $display("RESULT: PASS (glider glided correctly through the full engine)");
    else $display("RESULT: FAIL");
    $finish;
  end
endmodule
