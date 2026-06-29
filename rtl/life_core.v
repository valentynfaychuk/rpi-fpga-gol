// Streaming Conway's Game of Life updater -- the parallel cellular automaton the
// FPGA is built for. Cells stream in raster order (one bit per in_valid). Two
// W-wide line buffers hold the previous two rows and 2-deep column registers hold
// the previous two columns, forming a full 3x3 neighbourhood every cycle. The 8
// neighbours are summed and the Life rule applied in ONE cycle, producing one new
// cell per input cell (centred at row-1,col-1 -> W+1 cell latency). Out-of-grid
// neighbours are dead (the line buffers are cleared each generation).
//
// Sequence per generation: pulse rst_frame, wait for `ready` (line buffers cleared,
// W cycles), then stream the W*H grid followed by one all-dead row to flush the
// last row's centres. new cell (gr,gc) appears at out when input index = gr*W+gc+W+1.
`default_nettype none
module life_core #(parameter integer W = 64)(
    input  wire clk,
    input  wire rst_frame,
    output reg  ready,
    input  wire in_valid,
    input  wire in_cell,
    output reg  out_valid,
    output reg  out_cell
);
    reg lb0 [0:W-1];
    reg lb1 [0:W-1];
    reg [9:0] col = 0;
    reg t0=0,t1=0, m0=0,m1=0, b0=0,b1=0, nt, nm, nbb;   // dead left border
    reg [3:0] nb;
    reg        clearing = 1'b1;
    reg [9:0]  ccol = 0;

    always @(posedge clk) begin
        out_valid <= 1'b0;
        if (rst_frame) begin
            clearing <= 1'b1; ccol <= 0; col <= 0; ready <= 1'b0;
        end else if (clearing) begin
            lb0[ccol] <= 1'b0; lb1[ccol] <= 1'b0;
            if (ccol == W-1) begin clearing <= 1'b0; ready <= 1'b1; end
            else ccol <= ccol + 10'd1;
        end else if (in_valid) begin
            nt = lb0[col]; nm = lb1[col]; nbb = in_cell;
            nb = t0 + t1 + nt + m0 + nm + b0 + b1 + nbb;     // 8 neighbours of m1
            out_cell  <= (nb == 4'd3) || ((nb == 4'd2) && m1);
            out_valid <= 1'b1;
            if (col == 0) begin t0<=1'b0; t1<=nt; m0<=1'b0; m1<=nm; b0<=1'b0; b1<=nbb; end  // dead left border
            else          begin t0<=t1;   t1<=nt; m0<=m1;   m1<=nm; b0<=b1;   b1<=nbb; end
            lb0[col] <= lb1[col];
            lb1[col] <= in_cell;
            col <= (col == W-1) ? 10'd0 : col + 10'd1;
        end
    end
endmodule
