`timescale 1ns/1ps
// ============================================================================
// sim_uart_telemetry.v - Transmisor UART 8N1 PONG-UART-TLM v2 optimizado (SOLO SIM)
//
// Protocolo binario PONG-UART-TLM v2 (longitud variable segun PKT_ID):
//   Cabecera comun: [0]=0xAA, [1]=0x55, [2]=PKT_ID, [3]=VERSION(0x02), [4]=LEN
//   Cola comun:     CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF, LE) sobre [2..4+LEN]
//
//   Tipos de paquete:
//     - PKT_ID = 0x10 (STATE/OAM, LEN=15, 22B):
//       sprites reales P1/P2/bola, marcador, rol, estado, frame_seq y contadores GB Link.
//     - PKT_ID = 0x11 (TILE_RAM, LEN=17, 24B):
//       [5]=tile_idx (0..63), [6..21]=16 bytes 2bpp reales del tile escrito por firmware.
//     - PKT_ID = 0x12 (BG_ROW):
//       * Fila identica a la ya enviada     ( 0B): omitida (sin trafico redundante).
//       * Fila vacia    (LEN=1,   hdr=0x80|row,  8B): optimizacion filas vacias.
//       * Delta sparse  (LEN=1+2k,hdr=0x40|row, 10..20B): 1..6 pares (col, tile).
//       * Fila completa (LEN=21,  hdr=row,      28B): [6..25]=20 indices reales.
//
// Usa rtl/uart/uart_core.v con baudrate exclusivo de telemetria (TELEM_BAUD),
// completamente independiente del enlace GB Link (57600 8N1).
// ============================================================================
module sim_uart_telemetry #(
    parameter integer CLK_HZ = 40_000_000,
    parameter integer BAUD   = 921_600
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        trigger_i,
    input  wire        invalidate_bg_cache_i,

    // Datos de estado/OAM del nodo seleccionado
    input  wire [7:0]  src_flags_i,
    input  wire [7:0]  game_state_i,
    input  wire [7:0]  vis_flags_i,
    input  wire [7:0]  p1_x_i,
    input  wire [7:0]  p1_y_i,
    input  wire [7:0]  p2_x_i,
    input  wire [7:0]  p2_y_i,
    input  wire [7:0]  ball_x_b32_i,
    input  wire [7:0]  ball_y_b32_i,
    input  wire [7:0]  dims_pack_i,
    input  wire [7:0]  scores_i,
    input  wire [15:0] frame_seq_i,
    input  wire [7:0]  link_rx_cnt_i,
    input  wire [7:0]  link_tx_cnt_i,

    // Interfaz hacia sim_ppu_snoop del nodo seleccionado (TILE_RAM y BG_MAP)
    input  wire [17:0] bg_dirty_i,
    input  wire [63:0] tile_dirty_i,
    output reg  [4:0]  bg_rd_row_o,
    output reg  [4:0]  bg_rd_col_o,
    input  wire [7:0]  bg_rd_data_i,
    output reg  [5:0]  tile_rd_idx_o,
    output reg  [3:0]  tile_rd_byte_o,
    input  wire [7:0]  tile_rd_data_i,
    output reg         bg_ack_valid_o,
    output reg  [4:0]  bg_ack_row_o,
    output reg         tile_ack_valid_o,
    output reg  [5:0]  tile_ack_idx_o,

    // Linea serie real de telemetria hacia el puente PTY
    output wire        telem_uart_tx,
    output wire        telem_busy_o,
    output reg  [31:0] pkts_sent_o
);
    localparam [7:0] SYNC0     = 8'hAA;
    localparam [7:0] SYNC1     = 8'h55;
    localparam [7:0] PKT_STATE = 8'h10;
    localparam [7:0] PKT_TILE  = 8'h11;
    localparam [7:0] PKT_BGROW = 8'h12;
    localparam [7:0] PROTO_VER = 8'h02;

    localparam [2:0] S_IDLE        = 3'd0,
                     S_LOAD_TILE   = 3'd1,
                     S_PREP_BG     = 3'd2,
                     S_PACK_SPARSE = 3'd3,
                     S_SEND        = 3'd4;

    function automatic [15:0] crc16_ccitt_byte(input [15:0] crc, input [7:0] data);
        reg [15:0] c;
        integer b;
        begin
            c = crc ^ {data, 8'h00};
            for (b = 0; b < 8; b = b + 1) begin
                if (c[15]) c = {c[14:0], 1'b0} ^ 16'h1021;
                else       c = {c[14:0], 1'b0};
            end
            crc16_ccitt_byte = c;
        end
    endfunction

    wire has_tile_dirty = |tile_dirty_i;
    wire has_bg_dirty   = |bg_dirty_i;

    reg [2:0]  state;
    reg        frame_pending;
    reg        inv_req;
    reg [5:0]  tile_scan_idx;
    reg [4:0]  bg_scan_row;

    reg [7:0]  last_sent_bg [0:359];
    reg [8:0]  bg_cache_idx;
    reg [4:0]  sparse_col   [0:5];
    reg [7:0]  sparse_val   [0:5];
    reg [4:0]  diff_cnt;
    reg        all_zero;
    reg [2:0]  pack_idx;

    reg [7:0]  pkt_buf [0:27];
    reg [4:0]  pkt_len_total;
    reg [4:0]  byte_idx;
    reg [4:0]  load_idx;
    reg [15:0] crc_reg;
    reg [7:0]  tx_data;
    reg        tx_start;
    wire       tx_busy;

    assign telem_busy_o = (state != S_IDLE);

    uart_core #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (BAUD)
    ) u_telem_uart (
        .clk        (clk),
        .rst        (rst),
        .uart_rx    (1'b1),
        .uart_tx    (telem_uart_tx),
        .rx_data_o  (),
        .rx_valid_o (),
        .rx_err_o   (),
        .tx_data_i  (tx_data),
        .tx_start_i (tx_start),
        .tx_busy_o  (tx_busy)
    );

    reg [7:0] cur_bg_val;
    reg       cur_is_diff;
    reg       all_zero_next;
    reg [4:0] diff_cnt_next;
    reg [7:0] send_byte;
    integer k;

    always @(posedge clk) begin
        if (rst) begin
            state            <= S_IDLE;
            frame_pending    <= 1'b0;
            inv_req          <= 1'b0;
            tile_scan_idx    <= 6'd0;
            bg_scan_row      <= 5'd0;
            bg_cache_idx     <= 9'd0;
            diff_cnt         <= 5'd0;
            all_zero         <= 1'b1;
            pack_idx         <= 3'd0;
            pkt_len_total    <= 5'd0;
            byte_idx         <= 5'd0;
            load_idx         <= 5'd0;
            crc_reg          <= 16'hFFFF;
            tx_data          <= 8'd0;
            tx_start         <= 1'b0;
            pkts_sent_o      <= 32'd0;
            bg_rd_row_o      <= 5'd0;
            bg_rd_col_o      <= 5'd0;
            tile_rd_idx_o    <= 6'd0;
            tile_rd_byte_o   <= 4'd0;
            bg_ack_valid_o   <= 1'b0;
            bg_ack_row_o     <= 5'd0;
            tile_ack_valid_o <= 1'b0;
            tile_ack_idx_o   <= 6'd0;
            for (k = 0; k < 28; k = k + 1)
                pkt_buf[k] <= 8'd0;
            for (k = 0; k < 6; k = k + 1) begin
                sparse_col[k] <= 5'd0;
                sparse_val[k] <= 8'd0;
            end
            for (k = 0; k < 360; k = k + 1)
                last_sent_bg[k] <= 8'hFF;
        end else begin
            tx_start         <= 1'b0;
            bg_ack_valid_o   <= 1'b0;
            tile_ack_valid_o <= 1'b0;

            if (trigger_i)
                frame_pending <= 1'b1;
            if (invalidate_bg_cache_i)
                inv_req <= 1'b1;

            case (state)
                S_IDLE: begin
                    // Invalidar cache sombra si se solicito Sync VRAM explicito
                    if (inv_req) begin
                        inv_req <= 1'b0;
                        for (k = 0; k < 360; k = k + 1)
                            last_sent_bg[k] <= 8'hFF;
                    end else if (has_tile_dirty) begin
                        // Escaneo secuencial de TILE_RAM dirty (0..63 en orden ascendente)
                        if (tile_dirty_i[tile_scan_idx]) begin
                            tile_rd_idx_o    <= tile_scan_idx;
                            tile_rd_byte_o   <= 4'd0;
                            tile_ack_valid_o <= 1'b1;
                            tile_ack_idx_o   <= tile_scan_idx;

                            pkt_buf[0]    <= SYNC0;
                            pkt_buf[1]    <= SYNC1;
                            pkt_buf[2]    <= PKT_TILE;
                            pkt_buf[3]    <= PROTO_VER;
                            pkt_buf[4]    <= 8'd17;
                            pkt_buf[5]    <= {2'b00, tile_scan_idx};
                            pkt_len_total <= 5'd24;
                            load_idx      <= 5'd0;
                            state         <= S_LOAD_TILE;
                        end
                        tile_scan_idx <= tile_scan_idx + 6'd1;
                    end else if (has_bg_dirty) begin
                        // Escaneo secuencial de BG_MAP dirty (filas 0..17)
                        if (bg_dirty_i[bg_scan_row]) begin
                            bg_rd_row_o    <= bg_scan_row;
                            bg_rd_col_o    <= 5'd0;
                            bg_ack_valid_o <= 1'b1;
                            bg_ack_row_o   <= bg_scan_row;
                            load_idx       <= 5'd0;
                            diff_cnt       <= 5'd0;
                            all_zero       <= 1'b1;
                            bg_cache_idx   <= ({4'b0, bg_scan_row} << 4) + ({4'b0, bg_scan_row} << 2);
                            state          <= S_PREP_BG;
                        end
                        bg_scan_row <= (bg_scan_row == 5'd17) ? 5'd0 : (bg_scan_row + 5'd1);
                    end else if (frame_pending || trigger_i) begin
                        frame_pending <= 1'b0;

                        pkt_buf[0]    <= SYNC0;
                        pkt_buf[1]    <= SYNC1;
                        pkt_buf[2]    <= PKT_STATE;
                        pkt_buf[3]    <= PROTO_VER;
                        pkt_buf[4]    <= 8'd15;
                        pkt_buf[5]    <= src_flags_i;
                        pkt_buf[6]    <= game_state_i;
                        pkt_buf[7]    <= vis_flags_i;
                        pkt_buf[8]    <= p1_x_i;
                        pkt_buf[9]    <= p1_y_i;
                        pkt_buf[10]   <= p2_x_i;
                        pkt_buf[11]   <= p2_y_i;
                        pkt_buf[12]   <= ball_x_b32_i;
                        pkt_buf[13]   <= ball_y_b32_i;
                        pkt_buf[14]   <= dims_pack_i;
                        pkt_buf[15]   <= scores_i;
                        pkt_buf[16]   <= frame_seq_i[7:0];
                        pkt_buf[17]   <= frame_seq_i[15:8];
                        pkt_buf[18]   <= link_rx_cnt_i;
                        pkt_buf[19]   <= link_tx_cnt_i;
                        pkt_len_total <= 5'd22;
                        byte_idx      <= 5'd0;
                        state         <= S_SEND;
                    end
                end

                S_LOAD_TILE: begin
                    pkt_buf[6 + load_idx] <= tile_rd_data_i;
                    if (load_idx == 5'd15) begin
                        byte_idx <= 5'd0;
                        state    <= S_SEND;
                    end else begin
                        load_idx       <= load_idx + 5'd1;
                        tile_rd_byte_o <= load_idx[3:0] + 4'd1;
                    end
                end

                S_PREP_BG: begin
                    cur_bg_val                 = bg_rd_data_i;
                    pkt_buf[6 + load_idx]     <= cur_bg_val;
                    cur_is_diff                = (cur_bg_val != last_sent_bg[bg_cache_idx]);
                    last_sent_bg[bg_cache_idx] <= cur_bg_val;
                    bg_cache_idx              <= bg_cache_idx + 9'd1;

                    all_zero_next = all_zero && (cur_bg_val == 8'd0);
                    if (cur_is_diff) begin
                        if (diff_cnt < 5'd6) begin
                            sparse_col[diff_cnt[2:0]] <= load_idx;
                            sparse_val[diff_cnt[2:0]] <= cur_bg_val;
                        end
                        diff_cnt_next = diff_cnt + 5'd1;
                    end else begin
                        diff_cnt_next = diff_cnt;
                    end

                    all_zero <= all_zero_next;
                    diff_cnt <= diff_cnt_next;

                    if (load_idx == 5'd19) begin
                        if (diff_cnt_next == 5'd0) begin
                            // Fila 100% identica a la ultima transmitida: omitir
                            state <= S_IDLE;
                        end else if (all_zero_next) begin
                            // Fila completamente vacia -> paquete compacto de 8 bytes
                            pkt_buf[0]    <= SYNC0;
                            pkt_buf[1]    <= SYNC1;
                            pkt_buf[2]    <= PKT_BGROW;
                            pkt_buf[3]    <= PROTO_VER;
                            pkt_buf[4]    <= 8'd1;
                            pkt_buf[5]    <= {3'b100, bg_rd_row_o};
                            pkt_len_total <= 5'd8;
                            byte_idx      <= 5'd0;
                            state         <= S_SEND;
                        end else if (diff_cnt_next <= 5'd6) begin
                            // 1..6 celdas modificadas -> paquete delta sparse agrupado
                            pkt_buf[0]    <= SYNC0;
                            pkt_buf[1]    <= SYNC1;
                            pkt_buf[2]    <= PKT_BGROW;
                            pkt_buf[3]    <= PROTO_VER;
                            pkt_buf[4]    <= 8'd1 + ({3'b000, diff_cnt_next} << 1);
                            pkt_buf[5]    <= {3'b010, bg_rd_row_o};
                            pkt_len_total <= 5'd8 + (diff_cnt_next << 1);
                            pack_idx      <= 3'd0;
                            state         <= S_PACK_SPARSE;
                        end else begin
                            // >6 celdas modificadas -> fila completa de 28 bytes
                            pkt_buf[0]    <= SYNC0;
                            pkt_buf[1]    <= SYNC1;
                            pkt_buf[2]    <= PKT_BGROW;
                            pkt_buf[3]    <= PROTO_VER;
                            pkt_buf[4]    <= 8'd21;
                            pkt_buf[5]    <= {3'b000, bg_rd_row_o};
                            pkt_len_total <= 5'd28;
                            byte_idx      <= 5'd0;
                            state         <= S_SEND;
                        end
                    end else begin
                        load_idx    <= load_idx + 5'd1;
                        bg_rd_col_o <= load_idx + 5'd1;
                    end
                end

                S_PACK_SPARSE: begin
                    pkt_buf[6 + ({2'b00, pack_idx} << 1)] <= {3'b000, sparse_col[pack_idx]};
                    pkt_buf[7 + ({2'b00, pack_idx} << 1)] <= sparse_val[pack_idx];
                    if ({2'b00, pack_idx} == (diff_cnt - 5'd1)) begin
                        byte_idx <= 5'd0;
                        state    <= S_SEND;
                    end else begin
                        pack_idx <= pack_idx + 3'd1;
                    end
                end

                S_SEND: begin
                    // Calculo de CRC-16 incremental (1 llamada unica por cada byte UART emitido)
                    if (!tx_busy && !tx_start) begin
                        if (byte_idx == 5'd0) begin
                            send_byte = pkt_buf[0];
                            crc_reg  <= 16'hFFFF;
                            byte_idx <= 5'd1;
                        end else if (byte_idx == (pkt_len_total - 5'd2)) begin
                            send_byte = crc_reg[7:0];
                            byte_idx <= byte_idx + 5'd1;
                        end else if (byte_idx == (pkt_len_total - 5'd1)) begin
                            send_byte   = crc_reg[15:8];
                            state       <= S_IDLE;
                            pkts_sent_o <= pkts_sent_o + 32'd1;
                        end else begin
                            send_byte = pkt_buf[byte_idx];
                            if (byte_idx >= 5'd2)
                                crc_reg <= crc16_ccitt_byte(crc_reg, send_byte);
                            byte_idx <= byte_idx + 5'd1;
                        end
                        tx_data  <= send_byte;
                        tx_start <= 1'b1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
