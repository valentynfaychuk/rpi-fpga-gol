// Simple dual-port RAM (1 write port + 1 read port, independent clocks) -- the
// pattern yosys maps to a Gowin BSRAM (SDPB). One bit per cell.
`default_nettype none
module sdpram #(parameter integer N = 76800)(
    input  wire        wclk,
    input  wire [16:0] waddr,
    input  wire        we,
    input  wire        din,
    input  wire        rclk,
    input  wire [16:0] raddr,
    output reg         dout
);
    (* ram_style = "block" *) reg mem [0:N-1];
    always @(posedge wclk) if (we) mem[waddr] <= din;
    always @(posedge rclk) dout <= mem[raddr];
endmodule
