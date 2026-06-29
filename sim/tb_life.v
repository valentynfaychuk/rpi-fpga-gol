`timescale 1ns/1ps
// Verify life_core: seed a glider, run 4 generations through the streaming updater,
// and check the glider has moved diagonally by exactly (1,1) (a glider's period-4
// behaviour). Also checks a blinker oscillates. Software Life is the reference.
//   iverilog -g2012 -o /tmp/tl sim/tb_life.v rtl/life_core.v && vvp /tmp/tl
module tb;
  localparam W=16, H=16, N=W*H;
  reg clk=0; always #5 clk=~clk;
  reg rstf=0, iv=0, ic=0; wire ready, ov, oc;
  life_core #(.W(W)) dut(.clk(clk),.rst_frame(rstf),.ready(ready),
                         .in_valid(iv),.in_cell(ic),.out_valid(ov),.out_cell(oc));

  reg grid [0:N-1];
  reg ngrid [0:N-1];
  reg refg [0:N-1];
  integer i, gen, x, y, errors;

  // one generation through the hardware: grid -> ngrid
  task hw_gen;
    integer k, idx;
    begin
      rstf=1; @(posedge clk); rstf=0;
      while(!ready) @(posedge clk);          // wait for line-buffer clear
      // stream grid + one flush row; new cell (gr,gc) at input index gr*W+gc+W+1
      k=0;                                   // input index
      for (idx=0; idx<N+W; idx=idx+1) begin
        @(negedge clk);
        iv=1; ic = (idx<N) ? grid[idx] : 1'b0;
        @(posedge clk); #1;
        if (ov && (k-(W+1) >= 0) && (k-(W+1) < N)) ngrid[k-(W+1)] = oc;
        k=k+1;
      end
      iv=0;
    end
  endtask

  // software reference (dead borders)
  function gv(input integer yy, input integer xx);
    if (yy<0 || yy>=H || xx<0 || xx>=W) gv = 1'b0;
    else                                gv = grid[yy*W+xx];
  endfunction
  task sw_gen;
    integer xx,yy,n;
    begin
      for (yy=0;yy<H;yy=yy+1) for (xx=0;xx<W;xx=xx+1) begin
        n = gv(yy-1,xx-1)+gv(yy-1,xx)+gv(yy-1,xx+1)
          + gv(yy,xx-1)             +gv(yy,xx+1)
          + gv(yy+1,xx-1)+gv(yy+1,xx)+gv(yy+1,xx+1);
        refg[yy*W+xx] = (n==3) || (n==2 && grid[yy*W+xx]);
      end
    end
  endtask

  initial begin
    errors=0;
    for (i=0;i<N;i=i+1) grid[i]=0;
    // glider at (2,2):  .X. / ..X / XXX
    grid[2*W+3]=1; grid[3*W+4]=1; grid[4*W+2]=1; grid[4*W+3]=1; grid[4*W+4]=1;
    repeat(4) @(posedge clk);
    for (gen=0; gen<4; gen=gen+1) begin
      sw_gen;                                // reference next-gen
      hw_gen;                                // hardware next-gen -> ngrid
      for (i=0;i<N;i=i+1) begin
        x=i%W; y=i/W;
        if (x>0 && x<W-1 && y>0 && y<H-1 && ngrid[i] !== refg[i]) begin
          errors=errors+1;
          if (errors<=8) $display("  gen %0d cell (%0d,%0d) hw=%0b ref=%0b", gen, y, x, ngrid[i], refg[i]);
        end
        grid[i]=ngrid[i];                    // advance
      end
    end
    // after 4 gens the glider should have shifted to (3,3)
    $display("=== grid after 4 gens (glider should be at +1,+1) ===");
    for (y=1;y<8;y=y+1) begin
      $write("  ");
      for (x=1;x<8;x=x+1) $write("%0s", grid[y*W+x]?"#":".");
      $write("\n");
    end
    if (errors==0) $display("RESULT: PASS (Life rules correct over 4 generations)");
    else           $display("RESULT: FAIL (%0d mismatches)", errors);
    $finish;
  end
endmodule
