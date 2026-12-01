`timescale 1ns/1ps
// ============================================================================
// perip_timer_sys.v - Temporizador de cuadro, reloj de ciclos y registros de sistema
//
// Mapa de registros (Base 0x0043_0000):
//   +0x00 SYS_STATUS       (R/W 32b): registro de firma/diagnostico de software
//   +0x04 SYS_CYCLES       (R   32b): contador libre a clk (40 MHz)
//   +0x08 SYS_TIMER_PERIOD (R/W 32b): periodo del timer (default 666_666 = 60 Hz @ 40 MHz)
//   +0x0C SYS_TIMER_STATUS (R/W 32b): bit 0 = TICK_FLAG (escribir 1 borra; gana tick nuevo)
//   +0x10 SYS_INFO         (R   32b): {16'h5047 ("PG"), 8'h01, 7'b0, mipi_init_done_sync}
// ============================================================================
module perip_timer_sys #(
    parameter integer TIMER_INIT_PERIOD = 666_666
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        cs,
    input  wire [4:0]  addr,
    input  wire        rd,
    input  wire        wr,
    input  wire [31:0] d_in,
    input  wire [3:0]  wmask,
    output reg  [31:0] d_out,
    input  wire        mipi_init_done_i,
    output reg  [31:0] status_o
);
    localparam [4:0] A_STATUS       = 5'h00,
                     A_CYCLES       = 5'h04,
                     A_TIMER_PERIOD = 5'h08,
                     A_TIMER_STATUS = 5'h0C,
                     A_INFO         = 5'h10;

    reg [31:0] cycles;
    reg [31:0] timer_period;
    reg [31:0] timer_cnt;
    reg        tick_flag;

    // Sincronizador 2-FF para mipi_init_done_i (proviene de 55 MHz)
    reg init_done_sync1;
    reg init_done_sync2;
    always @(posedge clk) begin
        if (rst) begin
            init_done_sync1 <= 1'b0;
            init_done_sync2 <= 1'b0;
        end else begin
            init_done_sync1 <= mipi_init_done_i;
            init_done_sync2 <= init_done_sync1;
        end
    end

    wire wr_period   = cs && wr && (addr == A_TIMER_PERIOD);
    wire clear_tick  = cs && wr && (addr == A_TIMER_STATUS) && wmask[0] && d_in[0];
    wire tick_enable = (timer_period != 32'd0);
    wire tick_hit    = tick_enable && !wr_period && (timer_cnt >= (timer_period - 32'd1));

    always @(posedge clk) begin
        if (rst) begin
            status_o     <= 32'd0;
            cycles       <= 32'd0;
            timer_period <= TIMER_INIT_PERIOD;
            timer_cnt    <= 32'd0;
            tick_flag    <= 1'b0;
        end else begin
            cycles <= cycles + 32'd1;

            if (cs && wr && (addr == A_STATUS)) begin
                if (wmask[0]) status_o[ 7: 0] <= d_in[ 7: 0];
                if (wmask[1]) status_o[15: 8] <= d_in[15: 8];
                if (wmask[2]) status_o[23:16] <= d_in[23:16];
                if (wmask[3]) status_o[31:24] <= d_in[31:24];
            end

            if (wr_period) begin
                timer_period <= d_in;
                timer_cnt    <= 32'd0;
            end else if (!tick_enable || tick_hit) begin
                timer_cnt <= 32'd0;
            end else begin
                timer_cnt <= timer_cnt + 32'd1;
            end

            if (tick_hit)
                tick_flag <= 1'b1;
            else if (clear_tick)
                tick_flag <= 1'b0;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            d_out <= 32'd0;
        end else if (cs && rd) begin
            case (addr)
                A_STATUS:       d_out <= status_o;
                A_CYCLES:       d_out <= cycles;
                A_TIMER_PERIOD: d_out <= timer_period;
                A_TIMER_STATUS: d_out <= {31'b0, tick_flag};
                A_INFO:         d_out <= {16'h5047, 8'h01, 7'b0, init_done_sync2};
                default:        d_out <= 32'd0;
            endcase
        end
    end

endmodule
