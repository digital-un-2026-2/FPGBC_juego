`timescale 1ns/1ps
// ============================================================================
// uart_core.v - Nucleo UART 8N1 sincrono parametrizable (40 MHz / 57600 baud)
//
// Caracteristicas:
//   - Divisor entero directo: CLKS_PER_BIT = (CLK_HZ + BAUD/2) / BAUD
//     Para 40 MHz / 57600 baudios: CLKS_PER_BIT = 694 (57636.9 baud, +0.064%).
//   - Sincronizador 2-FF en uart_rx y muestreo en punto medio de cada bit.
//   - Verificacion de bit de inicio (anti-glitch) y bit de parada (rx_err_o).
//   - Logica 100% sincrona con asignaciones no bloqueantes (<=).
// ============================================================================
module uart_core #(
    parameter integer CLK_HZ = 40_000_000,
    parameter integer BAUD   = 57_600
) (
    input  wire       clk,
    input  wire       rst,
    // Lineas fisicas UART
    input  wire       uart_rx,
    output reg        uart_tx,
    // Interfaz RX (pulsos de 1 ciclo)
    output reg  [7:0] rx_data_o,
    output reg        rx_valid_o,
    output reg        rx_err_o,
    // Interfaz TX
    input  wire [7:0] tx_data_i,
    input  wire       tx_start_i,
    output reg        tx_busy_o
);
    localparam integer CLKS_PER_BIT = (CLK_HZ + (BAUD / 2)) / BAUD;
    localparam integer HALF_BIT     = CLKS_PER_BIT / 2;
    localparam integer CNT_W        = (CLKS_PER_BIT > 1) ? $clog2(CLKS_PER_BIT) : 1;

    // ------------------------------------------------------------------------
    // Sincronizador 2-FF para entrada asincrona uart_rx
    // ------------------------------------------------------------------------
    reg rx_sync1;
    reg rx_sync2;
    always @(posedge clk) begin
        if (rst) begin
            rx_sync1 <= 1'b1;
            rx_sync2 <= 1'b1;
        end else begin
            rx_sync1 <= uart_rx;
            rx_sync2 <= rx_sync1;
        end
    end

    // ------------------------------------------------------------------------
    // Receptor UART 8N1
    // ------------------------------------------------------------------------
    localparam [1:0] RX_IDLE  = 2'd0,
                     RX_START = 2'd1,
                     RX_DATA  = 2'd2,
                     RX_STOP  = 2'd3;

    reg [1:0]       rx_state;
    reg [CNT_W-1:0] rx_clk_cnt;
    reg [2:0]       rx_bit_idx;
    reg [7:0]       rx_shift;

    always @(posedge clk) begin
        if (rst) begin
            rx_state   <= RX_IDLE;
            rx_clk_cnt <= {CNT_W{1'b0}};
            rx_bit_idx <= 3'd0;
            rx_shift   <= 8'd0;
            rx_data_o  <= 8'd0;
            rx_valid_o <= 1'b0;
            rx_err_o   <= 1'b0;
        end else begin
            rx_valid_o <= 1'b0;
            rx_err_o   <= 1'b0;

            case (rx_state)
                RX_IDLE: begin
                    rx_clk_cnt <= {CNT_W{1'b0}};
                    rx_bit_idx <= 3'd0;
                    if (!rx_sync2) begin
                        rx_state <= RX_START;
                    end
                end

                RX_START: begin
                    if (rx_clk_cnt == HALF_BIT[CNT_W-1:0]) begin
                        if (!rx_sync2) begin
                            rx_clk_cnt <= {CNT_W{1'b0}};
                            rx_state   <= RX_DATA;
                        end else begin
                            rx_state <= RX_IDLE; // Falso bit de inicio (glitch)
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end

                RX_DATA: begin
                    if (rx_clk_cnt == (CLKS_PER_BIT - 1)) begin
                        rx_clk_cnt <= {CNT_W{1'b0}};
                        rx_shift   <= {rx_sync2, rx_shift[7:1]};
                        if (rx_bit_idx == 3'd7) begin
                            rx_bit_idx <= 3'd0;
                            rx_state   <= RX_STOP;
                        end else begin
                            rx_bit_idx <= rx_bit_idx + 1'b1;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end

                RX_STOP: begin
                    if (rx_clk_cnt == (CLKS_PER_BIT - 1)) begin
                        rx_clk_cnt <= {CNT_W{1'b0}};
                        rx_state   <= RX_IDLE;
                        if (rx_sync2) begin
                            rx_data_o  <= rx_shift;
                            rx_valid_o <= 1'b1;
                        end else begin
                            rx_err_o <= 1'b1;
                        end
                    end else begin
                        rx_clk_cnt <= rx_clk_cnt + 1'b1;
                    end
                end

                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // Transmisor UART 8N1
    // ------------------------------------------------------------------------
    localparam [1:0] TX_IDLE  = 2'd0,
                     TX_START = 2'd1,
                     TX_DATA  = 2'd2,
                     TX_STOP  = 2'd3;

    reg [1:0]       tx_state;
    reg [CNT_W-1:0] tx_clk_cnt;
    reg [2:0]       tx_bit_idx;
    reg [7:0]       tx_shift;

    always @(posedge clk) begin
        if (rst) begin
            tx_state   <= TX_IDLE;
            tx_clk_cnt <= {CNT_W{1'b0}};
            tx_bit_idx <= 3'd0;
            tx_shift   <= 8'd0;
            uart_tx    <= 1'b1;
            tx_busy_o  <= 1'b0;
        end else begin
            case (tx_state)
                TX_IDLE: begin
                    uart_tx    <= 1'b1;
                    tx_clk_cnt <= {CNT_W{1'b0}};
                    tx_bit_idx <= 3'd0;
                    if (tx_start_i) begin
                        tx_shift  <= tx_data_i;
                        tx_busy_o <= 1'b1;
                        tx_state  <= TX_START;
                        uart_tx   <= 1'b0;
                    end else begin
                        tx_busy_o <= 1'b0;
                    end
                end

                TX_START: begin
                    uart_tx <= 1'b0;
                    if (tx_clk_cnt == (CLKS_PER_BIT - 1)) begin
                        tx_clk_cnt <= {CNT_W{1'b0}};
                        tx_state   <= TX_DATA;
                        uart_tx    <= tx_shift[0];
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 1'b1;
                    end
                end

                TX_DATA: begin
                    uart_tx <= tx_shift[0];
                    if (tx_clk_cnt == (CLKS_PER_BIT - 1)) begin
                        tx_clk_cnt <= {CNT_W{1'b0}};
                        tx_shift   <= {1'b0, tx_shift[7:1]};
                        if (tx_bit_idx == 3'd7) begin
                            tx_bit_idx <= 3'd0;
                            tx_state   <= TX_STOP;
                            uart_tx    <= 1'b1;
                        end else begin
                            tx_bit_idx <= tx_bit_idx + 1'b1;
                            uart_tx    <= tx_shift[1];
                        end
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 1'b1;
                    end
                end

                TX_STOP: begin
                    uart_tx <= 1'b1;
                    if (tx_clk_cnt == (CLKS_PER_BIT - 1)) begin
                        tx_clk_cnt <= {CNT_W{1'b0}};
                        tx_state   <= TX_IDLE;
                        tx_busy_o  <= 1'b0;
                    end else begin
                        tx_clk_cnt <= tx_clk_cnt + 1'b1;
                    end
                end

                default: begin
                    tx_state  <= TX_IDLE;
                    uart_tx   <= 1'b1;
                    tx_busy_o <= 1'b0;
                end
            endcase
        end
    end

endmodule
