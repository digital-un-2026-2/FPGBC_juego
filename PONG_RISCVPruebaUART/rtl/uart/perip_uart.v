`timescale 1ns/1ps
// ============================================================================
// perip_uart.v - Periferico UART mapeado en memoria con FIFOs RX (64B) y TX (32B)
//
// Mapa de registros (Base 0x0040_0000):
//   +0x00 UART_DATA   :
//       - Escritura: encola d_in[7:0] en TX FIFO (si no esta lleno).
//       - Lectura:   desencola 1 byte de RX FIFO; devuelve:
//                    {23'b0, rx_valid, rx_byte[7:0]} (bit 8=1 si habia dato, 0 si vacio).
//   +0x04 UART_STATUS :
//       - bit 0     : RX_AVAIL (!rx_empty)
//       - bit 1     : TX_FULL
//       - bit 2     : TX_BUSY  (transmisor activo o TX FIFO no vacio)
//       - bit 3     : RX_OVF   (desbordamiento RX sticky)
//       - bit 4     : RX_ERR   (error de bit de parada sticky)
//       - bits 14:8 : RX_COUNT (0..64)
//       - bits 21:16: TX_COUNT (0..32)
//   +0x08 UART_CTRL   :
//       - Escritura bit 0: CLEAR_RX  (vacia RX FIFO y borra RX_OVF / RX_ERR)
//       - Escritura bit 1: CLEAR_ERR (borra RX_OVF / RX_ERR)
// ============================================================================
module perip_uart #(
    parameter integer CLK_HZ      = 40_000_000,
    parameter integer BAUD        = 57_600,
    parameter integer RX_FIFO_AW  = 6,  // 2^6 = 64 bytes
    parameter integer TX_FIFO_AW  = 5   // 2^5 = 32 bytes
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        cs,
    input  wire [4:0]  addr,
    input  wire        rd,
    input  wire        wr,
    input  wire [31:0] d_in,
    output reg  [31:0] d_out,
    input  wire        uart_rx,
    output wire        uart_tx
);
    localparam integer RX_DEPTH = 1 << RX_FIFO_AW;
    localparam integer TX_DEPTH = 1 << TX_FIFO_AW;

    localparam [4:0] A_DATA   = 5'h00,
                     A_STATUS = 5'h04,
                     A_CTRL   = 5'h08;

    // Senales nucleo UART
    wire [7:0] core_rx_data;
    wire       core_rx_valid;
    wire       core_rx_err;
    reg  [7:0] core_tx_data;
    reg        core_tx_start;
    wire       core_tx_busy;

    uart_core #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (BAUD)
    ) u_core (
        .clk        (clk),
        .rst        (rst),
        .uart_rx    (uart_rx),
        .uart_tx    (uart_tx),
        .rx_data_o  (core_rx_data),
        .rx_valid_o (core_rx_valid),
        .rx_err_o   (core_rx_err),
        .tx_data_i  (core_tx_data),
        .tx_start_i (core_tx_start),
        .tx_busy_o  (core_tx_busy)
    );

    // ------------------------------------------------------------------------
    // RX FIFO (64 bytes)
    // ------------------------------------------------------------------------
    reg [7:0]          rx_mem [0:RX_DEPTH-1];
    reg [RX_FIFO_AW-1:0] rx_wr_ptr;
    reg [RX_FIFO_AW-1:0] rx_rd_ptr;
    reg [RX_FIFO_AW:0]   rx_count;
    reg                  rx_ovf;
    reg                  rx_err;

    wire rx_empty    = (rx_count == 0);
    wire rx_full     = (rx_count == RX_DEPTH[RX_FIFO_AW:0]);
    wire rx_clear    = cs && wr && (addr == A_CTRL) && d_in[0];
    wire err_clear   = cs && wr && (addr == A_CTRL) && (d_in[0] || d_in[1]);
    wire rx_pop      = cs && rd && (addr == A_DATA) && !rx_empty && !rx_clear;
    wire rx_push_req = core_rx_valid && !rx_clear;
    wire rx_do_push  = rx_push_req && (!rx_full || rx_pop);

    // ------------------------------------------------------------------------
    // TX FIFO (32 bytes)
    // ------------------------------------------------------------------------
    reg [7:0]          tx_mem [0:TX_DEPTH-1];
    reg [TX_FIFO_AW-1:0] tx_wr_ptr;
    reg [TX_FIFO_AW-1:0] tx_rd_ptr;
    reg [TX_FIFO_AW:0]   tx_count;
    reg                  tx_launching;

    wire tx_empty   = (tx_count == 0);
    wire tx_full    = (tx_count == TX_DEPTH[TX_FIFO_AW:0]);
    wire tx_pop     = !core_tx_busy && !core_tx_start && !tx_launching && !tx_empty;
    wire tx_push_rq = cs && wr && (addr == A_DATA);
    wire tx_do_push = tx_push_rq && (!tx_full || tx_pop);
    wire tx_busy    = core_tx_busy || core_tx_start || tx_launching || !tx_empty;

    always @(posedge clk) begin
        if (rst) begin
            rx_wr_ptr <= {RX_FIFO_AW{1'b0}};
            rx_rd_ptr <= {RX_FIFO_AW{1'b0}};
            rx_count  <= {(RX_FIFO_AW+1){1'b0}};
            rx_ovf    <= 1'b0;
            rx_err    <= 1'b0;
        end else begin
            if (rx_clear) begin
                rx_wr_ptr <= {RX_FIFO_AW{1'b0}};
                rx_rd_ptr <= {RX_FIFO_AW{1'b0}};
                rx_count  <= {(RX_FIFO_AW+1){1'b0}};
                rx_ovf    <= 1'b0;
                rx_err    <= 1'b0;
            end else begin
                if (rx_do_push) begin
                    rx_mem[rx_wr_ptr] <= core_rx_data;
                    rx_wr_ptr         <= rx_wr_ptr + 1'b1;
                end
                if (rx_pop) begin
                    rx_rd_ptr <= rx_rd_ptr + 1'b1;
                end
                case ({rx_do_push, rx_pop})
                    2'b10: rx_count <= rx_count + 1'b1;
                    2'b01: rx_count <= rx_count - 1'b1;
                    default: rx_count <= rx_count;
                endcase

                if (err_clear) begin
                    rx_ovf <= 1'b0;
                    rx_err <= 1'b0;
                end else begin
                    if (rx_push_req && rx_full && !rx_pop)
                        rx_ovf <= 1'b1;
                    if (core_rx_err)
                        rx_err <= 1'b1;
                end
            end
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            tx_wr_ptr     <= {TX_FIFO_AW{1'b0}};
            tx_rd_ptr     <= {TX_FIFO_AW{1'b0}};
            tx_count      <= {(TX_FIFO_AW+1){1'b0}};
            core_tx_data  <= 8'd0;
            core_tx_start <= 1'b0;
            tx_launching  <= 1'b0;
        end else begin
            core_tx_start <= 1'b0;

            if (tx_do_push) begin
                tx_mem[tx_wr_ptr] <= d_in[7:0];
                tx_wr_ptr         <= tx_wr_ptr + 1'b1;
            end

            if (tx_pop) begin
                core_tx_data  <= tx_mem[tx_rd_ptr];
                core_tx_start <= 1'b1;
                tx_launching  <= 1'b1;
                tx_rd_ptr     <= tx_rd_ptr + 1'b1;
            end else if (core_tx_busy) begin
                tx_launching <= 1'b0;
            end

            case ({tx_do_push, tx_pop})
                2'b10: tx_count <= tx_count + 1'b1;
                2'b01: tx_count <= tx_count - 1'b1;
                default: tx_count <= tx_count;
            endcase
        end
    end

    // Lectura registrada (latencia 1 ciclo alineada con FemtoRV32)
    wire [7:0] rx_count_ext = {{(8-(RX_FIFO_AW+1)){1'b0}}, rx_count};
    wire [7:0] tx_count_ext = {{(8-(TX_FIFO_AW+1)){1'b0}}, tx_count};

    always @(posedge clk) begin
        if (rst) begin
            d_out <= 32'd0;
        end else if (cs && rd) begin
            case (addr)
                A_DATA: begin
                    if (!rx_empty && !rx_clear)
                        d_out <= {23'b0, 1'b1, rx_mem[rx_rd_ptr]};
                    else
                        d_out <= 32'd0;
                end
                A_STATUS: begin
                    d_out <= {
                        2'b00, tx_count_ext[5:0],
                        1'b0,  rx_count_ext[6:0],
                        3'b000,
                        rx_err,
                        rx_ovf,
                        tx_busy,
                        tx_full,
                        !rx_empty
                    };
                end
                default: d_out <= 32'd0;
            endcase
        end
    end

endmodule
