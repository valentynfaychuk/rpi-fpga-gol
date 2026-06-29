//  Conway's Game of Life - Tang Nano 20K (GW2AR-18C) + Raspberry Pi 5 over SPI
//
//  - 320x180 grid, full hardware streaming Life engine
//  - 1280x720@60 HDMI directly from FPGA (~45 gen/s)
//  - 4x4 shaded blue-white cells (single color family for clean look)
//  - Pi injects small droplets constantly + big "EQTYLAB" text every ~60s
//
//  Tested hardware:
//    - Raspberry Pi 5 (aarch64, Void Linux)
//    - Sipeed Tang Nano 20K
//    - 5 dupont wires (SPI) + USB for power/programming
//
//  Build with: -D INV_BTN=1 -D IS_ELVDS=0
//  See README.md for full wiring + build instructions.
`default_nettype none
module life_top
(
    input  wire        clk,            // 27 MHz crystal; also the engine clock
    input  wire        key_i,
    output wire        tmds_clk_n, tmds_clk_p,
    output wire [2:0]  tmds_d_n,  tmds_d_p,
    input  wire        spi_sclk,
    input  wire        spi_mosi,
    input  wire        spi_cs_n,
    output wire        spi_miso,
    output wire        led
);
localparam integer GW = 320, GH = 180;
localparam integer N  = GW * GH;   // 57600 - used to gate injections

wire key = key_i ^ `INV_BTN;
wire clk_pixel, clk_pixel_x5, pll_lock, reset;
reg sys_resetn = 0; reg [3:0] reset_cnt = 15;
always @(posedge clk) begin
    reset_cnt <= reset_cnt == 0 ? 0 : reset_cnt - 1;
    if (reset_cnt == 0) sys_resetn <= key;
end
assign reset = ~sys_resetn;
PLL720 pll_dvi (.clkin(clk), .clkout(clk_pixel_x5), .lock(pll_lock));        // 27 -> 371.25 MHz
CLKDIV #(.DIV_MODE("5")) clk_div (.CLKOUT(clk_pixel), .HCLKIN(clk_pixel_x5), .RESETN(pll_lock)); // -> 74.25 MHz

// ================= PIXEL DOMAIN (clk_pixel, 1280x720@60) =================
localparam [10:0] FRAME_WIDTH=1650, SCREEN_WIDTH=1280, HSYNC_PULSE_START=110, HSYNC_PULSE_SIZE=40;
localparam [10:0] FRAME_HEIGHT=750, SCREEN_HEIGHT=720, VSYNC_PULSE_START=5,  VSYNC_PULSE_SIZE=5;
localparam INVERT=0;                                  // 720p uses positive sync
logic hsync, vsync;
logic [10:0] cx = 0, cy = 0;
always_comb begin
    hsync <= INVERT ^ (cx >= SCREEN_WIDTH + HSYNC_PULSE_START && cx < SCREEN_WIDTH + HSYNC_PULSE_START + HSYNC_PULSE_SIZE);
    if (cy == SCREEN_HEIGHT + VSYNC_PULSE_START)
        vsync <= INVERT ^ (cx >= SCREEN_WIDTH + HSYNC_PULSE_START);
    else if (cy == SCREEN_HEIGHT + VSYNC_PULSE_START + VSYNC_PULSE_SIZE)
        vsync <= INVERT ^ (cx < SCREEN_WIDTH + HSYNC_PULSE_START);
    else
        vsync <= INVERT ^ (cy >= SCREEN_HEIGHT + VSYNC_PULSE_START && cy < SCREEN_HEIGHT + VSYNC_PULSE_START + VSYNC_PULSE_SIZE);
end
always_ff @(posedge clk_pixel) begin
    if (reset) begin cx <= 0; cy <= 0; end
    else begin
        cx <= cx == FRAME_WIDTH-1'b1 ? 11'(0) : cx + 1'b1;
        cy <= cx == FRAME_WIDTH-1'b1 ? cy == FRAME_HEIGHT-1'b1 ? 11'(0) : cy + 1'b1 : cy;
    end
end
wire de_c = (cx < SCREEN_WIDTH && cy < SCREEN_HEIGHT);
reg [1:0] hs_d, vs_d, de_d;
always_ff @(posedge clk_pixel) begin
    hs_d <= {hs_d[0], hsync}; vs_d <= {vs_d[0], vsync}; de_d <= {de_d[0], de_c};
end

wire [7:0]  fy = cy[9:2];                         // cy/4 (0..179)
wire [8:0]  fx = cx[10:2];                        // cx/4 (0..319)
wire [16:0] raddr17 = fy*17'd320 + fx;
wire        cell;
reg         cell_prev_h;  // previous cell in scan (cheap horizontal neighbor for activity)
always @(posedge clk_pixel) if (de_c) cell_prev_h <= cell;

// nicer rendering: 4x4 cells with bright centers (dots not blocks) + subtle dark checker + slow shimmer
// Single color family: cool blue-white shades for alive cells (clean, not multicolored mess).
// Shades give depth to the boxes. Shimmer adds very subtle life without looking glitchy.
wire [1:0] sx = cx[1:0];
wire [1:0] sy = cy[1:0];
wire center = ((sx == 2'd1) || (sx == 2'd2)) && ((sy == 2'd1) || (sy == 2'd2));
reg [25:0] shimmer = 0;
always @(posedge clk_pixel) shimmer <= shimmer + 1'b1;
wire sh = shimmer[22] ^ fx[3] ^ fy[2];  // slower shimmer for calmer look

// Alive: shades of blue-white. Center + shimmer = brighter "highlight" pixels.
// This keeps the nice boxy shaded look you liked, but unified cool tones.
wire [23:0] alive_c = center ? (sh ? 24'hD8F4FF : 24'h88C8F0) : 24'h3070A8;
wire [23:0] dead_c  = (fx[0] ^ fy[0]) ? 24'h0A1828 : 24'h041020;  // dark blue-black
wire [23:0] rgb = cell ? alive_c : dead_c;

logic [2:0]  mode = 3'd1;
logic [23:0] video_data = 24'd0;
logic [5:0]  control_data = 6'd0;
logic [2:0]  tmds;
always_ff @(posedge clk_pixel) begin
    if (reset) begin mode<=3'd0; video_data<=24'd0; control_data<=6'd0; end
    else begin
        mode <= de_d[1] ? 3'd1 : 3'd0;
        video_data <= rgb;
        control_data <= {4'b0000, {vs_d[1], hs_d[1]}};
    end
end
localparam int NUM_CHANNELS = 3;
logic [9:0] tmds_internal [NUM_CHANNELS-1:0];
genvar i;
generate
    for (i=0;i<NUM_CHANNELS;i++) begin: tmds_gen
        tmds_channel #(.CN(i)) tmds_channel (
            .clk_pixel(clk_pixel), .video_data(video_data[i*8+7:i*8]),
            .data_island_data(0), .control_data(control_data[i*2+1:i*2]),
            .mode(mode), .tmds(tmds_internal[i]));
    end
endgenerate
OSER10 gwSer0 (.Q(tmds[0]), .D0(tmds_internal[0][0]),.D1(tmds_internal[0][1]),.D2(tmds_internal[0][2]),.D3(tmds_internal[0][3]),.D4(tmds_internal[0][4]),.D5(tmds_internal[0][5]),.D6(tmds_internal[0][6]),.D7(tmds_internal[0][7]),.D8(tmds_internal[0][8]),.D9(tmds_internal[0][9]),.PCLK(clk_pixel),.FCLK(clk_pixel_x5),.RESET(reset));
OSER10 gwSer1 (.Q(tmds[1]), .D0(tmds_internal[1][0]),.D1(tmds_internal[1][1]),.D2(tmds_internal[1][2]),.D3(tmds_internal[1][3]),.D4(tmds_internal[1][4]),.D5(tmds_internal[1][5]),.D6(tmds_internal[1][6]),.D7(tmds_internal[1][7]),.D8(tmds_internal[1][8]),.D9(tmds_internal[1][9]),.PCLK(clk_pixel),.FCLK(clk_pixel_x5),.RESET(reset));
OSER10 gwSer2 (.Q(tmds[2]), .D0(tmds_internal[2][0]),.D1(tmds_internal[2][1]),.D2(tmds_internal[2][2]),.D3(tmds_internal[2][3]),.D4(tmds_internal[2][4]),.D5(tmds_internal[2][5]),.D6(tmds_internal[2][6]),.D7(tmds_internal[2][7]),.D8(tmds_internal[2][8]),.D9(tmds_internal[2][9]),.PCLK(clk_pixel),.FCLK(clk_pixel_x5),.RESET(reset));
generate
    if (`IS_ELVDS) ELVDS_OBUF tmds_bufds [3:0] (.I({clk_pixel,tmds}), .O({tmds_clk_p,tmds_d_p}), .OB({tmds_clk_n,tmds_d_n}));
    else           TLVDS_OBUF tmds_bufds [3:0] (.I({clk_pixel,tmds}), .O({tmds_clk_p,tmds_d_p}), .OB({tmds_clk_n,tmds_d_n}));
endgenerate

// ================= SPI + Pi director (clk 27 MHz) =================
wire [7:0] rx_byte; wire rx_valid;
reg  [7:0] last_rx  = 8'h00;
reg  [7:0] tx_byte  = 8'hA5;   // now echoes last received byte for simple link debug (Pi can observe)
spi_slave u_spi (
    .clk(clk), .spi_sclk(spi_sclk), .spi_mosi(spi_mosi), .spi_cs_n(spi_cs_n),
    .spi_miso(spi_miso), .rx_byte(rx_byte), .rx_valid(rx_valid), .tx_byte(tx_byte)
);

// command parser + pattern injector
// protocol (bytes over SPI, any CS framing ok):
//   0x00                 -> force reseed now
//   0x10 pid x y         -> drop pattern pid at (x,y)   [pid:0=glider,1=rpent,2=lwss,3=toad,4=beacon]
//   0x20 al ah v         -> raw set cell at addr=(ah<<8|al) to (v!=0)
//   0x42                 -> special diagnostic: paint a big obvious cross in the center (thick + sign).
//                          Use this from the Pi to prove the SPI->injection path is working.
reg [2:0]  cst = 0;
reg [7:0]  cop, cp0, cp1, cp2;
reg        force_reseed = 0;
reg        inj_we_r = 0; reg [16:0] inj_a_r = 0; reg inj_d_r = 0;

// pattern emitter (expand pid -> multiple inj writes over following cycles)
reg [3:0]  pemit = 0;
reg [7:0]  ptyp, pxx, pyy;
reg [16:0] pbase;
reg [16:0] inj_addr;
reg        inj_bit;
reg        inj_we;

// diagnostic cross painter (triggered by 0x42). Paints a thick cross so it is impossible to miss on screen.
reg        paint_bomb = 0;
reg [14:0] bomb_step = 0;   // plenty for a big central area (~16k cells)
reg [16:0] bomb_base;
reg [16:0] bomb_off;
reg [7:0]  bomb_p;

always @(posedge clk) begin
    inj_we <= 1'b0; force_reseed <= 1'b0;
    inj_addr <= inj_a_r; inj_bit <= inj_d_r;
    if (inj_we_r && (inj_a_r < N) && inj_safe) begin
        inj_we <= 1'b1;
    end
    inj_we_r <= 1'b0;
    tx_byte <= last_rx;   // echo last command byte on MISO for debug visibility

    if (rx_valid) begin
        last_rx <= rx_byte;
        case (cst)
            0: begin
                cop <= rx_byte;
                if (rx_byte == 8'h00) force_reseed <= 1'b1;
                else if (rx_byte == 8'h10) cst <= 1; // pid,x,y
                else if (rx_byte == 8'h20) cst <= 4; // al,ah,v
                else if (rx_byte == 8'h42) begin 
                    paint_bomb <= 1; 
                    bomb_step <= 0; 
                end
                else cst <= 0;
            end
            1: begin cp0 <= rx_byte; cst <= 2; end // pid
            2: begin cp1 <= rx_byte; cst <= 3; end // x
            3: begin
                cp2 <= rx_byte; cst <= 0;
                ptyp <= cp0; pxx <= cp1; pyy <= rx_byte;
                pbase <= (rx_byte * 17'd320) + cp1;
                if (pbase < N) pemit <= 4'd1; else pemit <= 4'd0;
            end
            4: begin cp0 <= rx_byte; cst <= 5; end // al
            5: begin cp1 <= rx_byte; cst <= 6; end // ah
            6: begin
                cst <= 0;
                inj_a_r <= {cp1, cp0};
                inj_d_r <= |rx_byte;
                inj_we_r <= 1'b1;
            end
            default: cst <= 0;
        endcase
    end

    // pattern expander (emits 1 cell per cycle, clean advance)
    if (pemit != 0) begin
        reg [16:0] off; reg val; reg [3:0] next_emit;
        off = 17'd0; val = 1'b0; next_emit = pemit + 4'd1;
        case (ptyp)
            8'd0: begin // glider
                case (pemit)
                    4'd1: off = 17'd1;
                    4'd2: off = 17'd320 + 17'd2;
                    4'd3: off = 17'd640;
                    4'd4: off = 17'd641;
                    4'd5: begin off = 17'd642; next_emit = 4'd0; end
                    default: next_emit = 4'd0;
                endcase
            end
            8'd1: begin // R-pentomino
                case (pemit)
                    4'd1: off = 17'd1;
                    4'd2: off = 17'd320;
                    4'd3: off = 17'd321;
                    4'd4: off = 17'd640 + 17'd1;
                    4'd5: begin off = 17'd640 + 17'd2; next_emit = 4'd0; end
                    default: next_emit = 4'd0;
                endcase
            end
            8'd2: begin // LWSS
                case (pemit)
                    4'd1: off = 17'd1;   4'd2: off = 17'd3;
                    4'd3: off = 17'd320; 4'd4: off = 17'd321;
                    4'd5: off = 17'd322; 4'd6: off = 17'd323;
                    4'd7: off = 17'd640; 4'd8: begin off = 17'd640 + 17'd3; next_emit = 4'd0; end
                    default: next_emit = 4'd0;
                endcase
            end
            8'd3: begin // toad
                case (pemit)
                    4'd1: off = 17'd1; 4'd2: off = 17'd2;
                    4'd3: off = 17'd320; 4'd4: begin off = 17'd321; next_emit = 4'd0; end
                    default: next_emit = 4'd0;
                endcase
            end
            8'd4: begin // beacon
                case (pemit)
                    4'd1: off=0; 4'd2: off=1; 4'd3: off=320; 4'd4: off=321;
                    4'd5: off=640+2; 4'd6: off=640+3; 4'd7: off=960+2; 4'd8: begin off=960+3; next_emit=4'd0; end
                    default: next_emit = 4'd0;
                endcase
            end
            default: next_emit = 4'd0;
        endcase
        reg [16:0] final_addr;
        final_addr = pbase + off;
        inj_addr <= final_addr;
        inj_bit  <= val;
        if ((final_addr < N) && inj_safe) inj_we <= 1'b1;
        pemit    <= next_emit;
    end

    // 0x42 diagnostic "droplet shower": drops several small good seeds (L-shapes and such)
    // in the center. These are the shapes that create nice sustained local disturbances
    // without instant overpopulation death or full resets.
    if (paint_bomb) begin
        inj_we <= 1'b0;
        if (bomb_step < 15'd200) begin
            // cycle through center positions, paint small L / pair shapes
            bomb_p = bomb_step[7:0] % 20;
            if (bomb_p < 5)       bomb_base = 17'd25640; // 80*320+140
            else if (bomb_p < 10) bomb_base = 17'd27275; // 85*320+155
            else if (bomb_p < 15) bomb_base = 17'd30485; // 95*320+165
            else                  bomb_base = 17'd33715; // 105*320+175

            bomb_off = 17'd0;
            if ((bomb_step % 6) == 0) bomb_off = 17'd0;
            else if ((bomb_step % 6) == 1) bomb_off = 17'd1;
            else if ((bomb_step % 6) == 2) bomb_off = 17'd320;
            else if ((bomb_step % 6) == 3) bomb_off = 17'd321;

            if ((bomb_step % 3) != 0) begin
                inj_addr <= bomb_base + bomb_off;
                inj_bit  <= 1'b1;
                inj_we   <= 1'b1;
            end
        end else begin
            paint_bomb <= 1'b0;
        end
        bomb_step <= bomb_step + 1'b1;
    end
end

// ================= ENGINE (clk, 27 MHz) =================
reg [20:0] tickcnt = 0; reg tick = 0;          // ~45 generations/sec (FPGA shines here)
// No more periodic auto-reseed. The Pi conductor over SPI is responsible for
// keeping the world alive with sporadic external events (pattern drops + raw paints).
reg reseed = 0;
always @(posedge clk) begin
    tick <= 1'b0;
    reseed <= force_reseed;   // only Pi-triggered reseeds (via 0x00)
    if (tickcnt == 21'd600_000) begin tickcnt <= 0; tick <= 1'b1; end
    else tickcnt <= tickcnt + 1'b1;
end

wire eng_reseed = reseed;
wire [2:0] eng_state;
wire inj_safe = (eng_state == 0) || (eng_state == 1) || (eng_state == 2); // SEED, COPY, IDLE -- safe for direct cell writes
life_engine #(.W(GW), .H(GH), .SIM_SEED(0)) eng(
    .clk(clk), .rst(reset), .tick(tick), .reseed(eng_reseed),
    .inj_we(inj_we), .inj_waddr(inj_addr), .inj_wdata(inj_bit),
    .rclk(clk_pixel), .raddr(raddr17), .rcell(cell),
    .eng_state(eng_state));

reg [24:0] hb = 0;
reg [7:0] inj_pulse = 0;
always @(posedge clk) begin
    hb <= hb + 1'b1;
    if (inj_we) inj_pulse <= 8'd200;         // much longer stretch for debug visibility on LED
    else if (inj_pulse != 0) inj_pulse <= inj_pulse - 1'b1;
end
assign led = hb[24] | (inj_pulse != 0);
endmodule
