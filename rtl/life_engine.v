// Game of Life engine (BSRAM-friendly). Two simple-dual-port banks:
//   bankB = the working grid, updated IN PLACE by the streaming updater (it reads
//           ahead and writes behind by W+1; the updater's line buffers already hold
//           the original rows, so in-place is safe), and
//   bankA = the display copy. After each generation bankB is copied to bankA so the
//           video side reads a settled grid.
// Sequence: SEED bankB (random soup) -> COPY B->A -> IDLE -> on tick: CLR, GEN
// (in place), COPY B->A -> IDLE. Pure FPGA, no external input.
`default_nettype none
module life_engine #(parameter integer W = 320, parameter integer H = 240, parameter integer SIM_SEED = 0)(
    input  wire        clk,
    input  wire        rst,
    input  wire        tick,
    input  wire        reseed,        // pulse: re-fill the grid with a fresh soup
    input  wire        inj_we,        // external injection write (from Pi via SPI)
    input  wire [16:0] inj_waddr,
    input  wire        inj_wdata,
    input  wire        rclk,
    input  wire [16:0] raddr,
    output wire        rcell,
    output wire [2:0]  eng_state   // for safe injection timing
);
    localparam integer N = W*H;

    // bank B (working grid)
    reg  [16:0] bw_addr; reg bw_we, bw_din;
    reg  [16:0] br_addr; wire br_dout;
    sdpram #(.N(N)) bankB(.wclk(clk),.waddr(bw_addr),.we(bw_we),.din(bw_din),
                          .rclk(clk),.raddr(br_addr),.dout(br_dout));
    // bank A (display copy)
    reg  [16:0] aw_addr; reg aw_we, aw_din;
    sdpram #(.N(N)) bankA(.wclk(clk),.waddr(aw_addr),.we(aw_we),.din(aw_din),
                          .rclk(rclk),.raddr(raddr),.dout(rcell));

    // updater
    reg  lc_rstf; wire lc_ready, lc_ov, lc_oc;
    reg  [16:0] rd_idx; reg rd_valid;
    wire lc_iv = rd_valid;
    wire lc_ic = (rd_idx < N) ? br_dout : 1'b0;
    life_core #(.W(W)) lc(.clk(clk),.rst_frame(lc_rstf),.ready(lc_ready),
                          .in_valid(lc_iv),.in_cell(lc_ic),.out_valid(lc_ov),.out_cell(lc_oc));

    localparam SEED=0, COPY=1, IDLE=2, CLR=3, GEN=4;
    reg [2:0]  st = SEED;
    assign eng_state = st;
    reg [16:0] si, ri, gw, idx_out, cj, cw_addr;
    reg        cw_we;
    reg [8:0]  wcol; reg [7:0] wrow;

    reg [31:0] lfsr = 32'hACE12345;
    function sim_glider(input [16:0] idx);
        begin sim_glider = (idx==2*W+3)||(idx==3*W+4)||(idx==4*W+2)||(idx==4*W+3)||(idx==4*W+4); end
    endfunction
    wire seedcell = SIM_SEED ? sim_glider(si) : (lfsr[2:0] < 3'd3);
    wire border   = (wrow==0)||(wrow==H-1)||(wcol==0)||(wcol==W-1);
    wire write_en = (st==GEN) && lc_ov && (idx_out >= (W+1)) && (gw < N);

    // ---- port muxing ----
    always @(*) begin
        bw_addr=0; bw_we=0; bw_din=0; br_addr=0; aw_addr=0; aw_we=0; aw_din=0;
        case (st)
            SEED: begin bw_addr=si; bw_we=1'b1; bw_din=seedcell; end
            GEN:  begin bw_addr=gw; bw_we=write_en; bw_din = border ? 1'b0 : lc_oc; br_addr=ri; end
            COPY: begin br_addr=cj; aw_addr=cw_addr; aw_we=cw_we; aw_din=br_dout; end
            default: ;
        endcase
        if (inj_we && (inj_waddr < N)) begin
            bw_addr = inj_waddr;
            bw_we   = 1'b1;
            bw_din  = inj_wdata;
        end
    end

    always @(posedge clk) begin
        lc_rstf <= 1'b0;
        lfsr <= {lfsr[30:0], lfsr[31]^lfsr[21]^lfsr[1]^lfsr[0]};
        if (rst) begin st<=SEED; si<=0; end
        else case (st)
            SEED: if (si==N-1) begin st<=COPY; cj<=0; cw_we<=0; end else si<=si+1'b1;
            COPY: begin
                cw_addr <= cj; cw_we <= (cj < N); if (cj <= N) cj <= cj + 1'b1;
                if (cw_we && cw_addr==N-1) st<=IDLE;     // last cell copied
            end
            IDLE: if (reseed) begin st<=SEED; si<=0; end          // fresh soup (LFSR has moved on)
                  else if (tick) begin lc_rstf<=1'b1; st<=CLR; end
            CLR:  if (lc_ready) begin
                      ri<=0; gw<=0; wcol<=0; wrow<=0; rd_idx<=0; rd_valid<=0; idx_out<=0; st<=GEN;
                  end
            GEN: begin
                if (ri <= N+W) ri <= ri + 1'b1;
                rd_idx   <= ri;
                rd_valid <= (ri <= N+W);
                idx_out  <= rd_idx;
                if (write_en) begin
                    gw <= gw + 1'b1;
                    if (wcol==W-1) begin wcol<=0; wrow<=wrow+1'b1; end else wcol<=wcol+1'b1;
                    if (gw==N-1) begin st<=COPY; cj<=0; cw_we<=0; end
                end
            end
        endcase
    end
endmodule
