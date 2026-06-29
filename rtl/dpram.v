// True dual-port 1-bit RAM (one cell per bit). Port A is the display read (pixel
// clock); port B is the engine read/write (compute clock). Two of these form the
// double-buffered Life grid. Infers dual-port BSRAM.
`default_nettype none
module dpram #(parameter integer N = 76800)(
    input  wire        aclk,
    input  wire [16:0] aaddr,
    output reg         adout,
    input  wire        bclk,
    input  wire [16:0] baddr,
    input  wire        bwe,
    input  wire        bdin,
    output reg         bdout
);
    (* ram_style = "block" *) reg mem [0:N-1];
    always @(posedge aclk) adout <= mem[aaddr];
    always @(posedge bclk) begin
        if (bwe) mem[baddr] <= bdin;
        bdout <= mem[baddr];
    end
endmodule
