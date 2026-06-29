// Generic SPI mode-0 slave (oversampled on the 27 MHz clock). Exposes a byte
// stream: pulses rx_valid for one clk when a byte arrives (in rx_byte), and shifts
// out tx_byte on MISO during the NEXT byte (1-byte pipeline).
`default_nettype none
module spi_slave(
    input  wire       clk,
    input  wire       spi_sclk,
    input  wire       spi_mosi,
    input  wire       spi_cs_n,
    output wire       spi_miso,
    output reg  [7:0] rx_byte,
    output reg        rx_valid,
    input  wire [7:0] tx_byte
);
    reg [1:0] sclk_q, mosi_q, cs_q;
    always @(posedge clk) begin
        sclk_q <= {sclk_q[0], spi_sclk};
        mosi_q <= {mosi_q[0], spi_mosi};
        cs_q   <= {cs_q[0],   spi_cs_n};
    end
    wire sclk = sclk_q[1], mosi = mosi_q[1], cs = cs_q[1];
    reg sclk_d;
    always @(posedge clk) sclk_d <= sclk;
    wire rise = ~sclk_d &  sclk;
    wire fall =  sclk_d & ~sclk;

    reg [2:0] bitcnt = 0;
    reg [7:0] rxsh = 0, txsh = 0;
    always @(posedge clk) begin
        rx_valid <= 1'b0;
        if (cs) begin
            bitcnt <= 3'd0;
            txsh   <= tx_byte;
        end else begin
            if (rise) begin
                rxsh   <= {rxsh[6:0], mosi};
                bitcnt <= (bitcnt == 3'd7) ? 3'd0 : bitcnt + 3'd1;
                if (bitcnt == 3'd7) begin
                    rx_byte  <= {rxsh[6:0], mosi};
                    rx_valid <= 1'b1;
                end
            end
            if (fall) begin
                if (bitcnt == 3'd0) txsh <= tx_byte;          // byte boundary: load latest result
                else                txsh <= {txsh[6:0], 1'b0};
            end
        end
    end
    assign spi_miso = txsh[7];
endmodule
