`timescale 1ns/1ps
// ============================================================================
// sim_uart_telemetry.v - Transmisor UART 57600 8N1 PONG-UART-TLM v2 (SOLO SIM)
//
// Protocolo binario PONG-UART-TLM v2 (longitud variable segun PKT_ID, 57600 8N1):
//   Cabecera comun: [0]=0xAA, [1]=0x55, [2]=PKT_ID, [3]=VERSION(0x02), [4]=LEN
//   Cola comun:     CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF, LE) sobre [2..4+LEN]
//
//   Tipos de paquete:
//     - PKT_ID = 0x10 (STATE/OAM, LEN=15, 22B total):
//       sprites reales P1/P2/bola, marcador, rol, estado, frame_seq y contadores GB Link.
//     - PKT_ID = 0x11 (TILE_RAM, LEN=17, 24B total):
//       [5]=tile_idx (0..63), [6..21]=16 bytes 2bpp reales del tile escrito por firmware.
//     - PKT_ID = 0x12 (BG_ROW, LEN=21 o LEN=1):
//       * Fila con datos (28B): [5]=row_idx (0..17), [6..25]=20 indices de tile reales.
//       * Fila vacia    ( 8B): [5]=row_idx | 0x80 (optimizacion sin perdida para filas vacias).
//
// Usa rtl/uart/uart_core.v (40 MHz / 57600 8N1) sin tocar el enlace GB Link.
// ============================================================================
module sim_uart_telemetry #(
    parameter integer CLK_HZ = 40_000_000,
    parameter integer BAUD   = 57_600
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        trigger_i,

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
    input  wire        bg_row_empty_i,
    output reg  [5:0]  tile_rd_idx_o,
    output reg  [3:0]  tile_rd_byte_o,
    input  wire [7:0]  tile_rd_data_i,
    output reg         bg_ack_valid_o,
    output reg  [4:0]  bg_ack_row_o,
    output reg         tile_ack_valid_o,
    output reg  [5:0]  tile_ack_idx_o,

    // Linea serie real 57600 8N1 hacia el puente PTY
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

    localparam [1:0] S_IDLE      = 2'd0,
                     S_LOAD_TILE = 2'd1,
                     S_LOAD_BG   = 2'd2,
                     S_SEND      = 2'd3;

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

    // Prioridad de indice mas bajo para filas BG (0..17) y tiles (0..63)
    reg [4:0] next_bg_row;
    reg       has_bg_dirty;
    integer r_i;
    always @(*) begin
        has_bg_dirty = 1'b0;
        next_bg_row  = 5'd0;
        for (r_i = 17; r_i >= 0; r_i = r_i - 1) begin
            if (bg_dirty_i[r_i]) begin
                has_bg_dirty = 1'b1;
                next_bg_row  = r_i[4:0];
            end
        end
    end

    reg [5:0] next_tile_idx;
    reg       has_tile_dirty;
    integer t_i;
    always @(*) begin
        has_tile_dirty = 1'b0;
        next_tile_idx  = 6'd0;
        for (t_i = 63; t_i >= 0; t_i = t_i - 1) begin
            if (tile_dirty_i[t_i]) begin
                has_tile_dirty = 1'b1;
                next_tile_idx  = t_i[5:0];
            end
        end
    end

    reg [1:0]  state;
    reg        frame_pending;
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

    reg [15:0] crc_tmp;
    integer k;

    always @(posedge clk) begin
        if (rst) begin
            state            <= S_IDLE;
            frame_pending    <= 1'b0;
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
        end else begin
            tx_start         <= 1'b0;
            bg_ack_valid_o   <= 1'b0;
            tile_ack_valid_o <= 1'b0;

            if (trigger_i)
                frame_pending <= 1'b1;

            case (state)
                S_IDLE: begin
                    // Prioridad: 1) TILE_RAM pendiente, 2) filas BG_MAP sucias, 3) paquete de cuadro OAM
                    // Durante ST_PLAY normal no hay tiles ni filas sucias -> 100% fluido (~22 FPS).
                    if (has_tile_dirty) begin
                        tile_rd_idx_o    <= next_tile_idx;
                        tile_rd_byte_o   <= 4'd0;
                        tile_ack_valid_o <= 1'b1;
                        tile_ack_idx_o   <= next_tile_idx;

                        pkt_buf[0] <= SYNC0;
                        pkt_buf[1] <= SYNC1;
                        pkt_buf[2] <= PKT_TILE;
                        pkt_buf[3] <= PROTO_VER;
                        pkt_buf[4] <= 8'd17;
                        pkt_buf[5] <= {2'b00, next_tile_idx};

                        crc_tmp = 16'hFFFF;
                        crc_tmp = crc16_ccitt_byte(crc_tmp, PKT_TILE);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, PROTO_VER);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, 8'd17);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, {2'b00, next_tile_idx});
                        crc_reg  <= crc_tmp;
                        load_idx <= 5'd0;
                        state    <= S_LOAD_TILE;
                    end else if (has_bg_dirty) begin
                        bg_rd_row_o    <= next_bg_row;
                        bg_rd_col_o    <= 5'd0;
                        bg_ack_valid_o <= 1'b1;
                        bg_ack_row_o   <= next_bg_row;
                        load_idx       <= 5'd0;
                        state          <= S_LOAD_BG;
                    end else if (frame_pending || trigger_i) begin
                        frame_pending <= 1'b0;

                        pkt_buf[0]  <= SYNC0;
                        pkt_buf[1]  <= SYNC1;
                        pkt_buf[2]  <= PKT_STATE;
                        pkt_buf[3]  <= PROTO_VER;
                        pkt_buf[4]  <= 8'd15;
                        pkt_buf[5]  <= src_flags_i;
                        pkt_buf[6]  <= game_state_i;
                        pkt_buf[7]  <= vis_flags_i;
                        pkt_buf[8]  <= p1_x_i;
                        pkt_buf[9]  <= p1_y_i;
                        pkt_buf[10] <= p2_x_i;
                        pkt_buf[11] <= p2_y_i;
                        pkt_buf[12] <= ball_x_b32_i;
                        pkt_buf[13] <= ball_y_b32_i;
                        pkt_buf[14] <= dims_pack_i;
                        pkt_buf[15] <= scores_i;
                        pkt_buf[16] <= frame_seq_i[7:0];
                        pkt_buf[17] <= frame_seq_i[15:8];
                        pkt_buf[18] <= link_rx_cnt_i;
                        pkt_buf[19] <= link_tx_cnt_i;

                        crc_tmp = 16'hFFFF;
                        crc_tmp = crc16_ccitt_byte(crc_tmp, PKT_STATE);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, PROTO_VER);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, 8'd15);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, src_flags_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, game_state_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, vis_flags_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, p1_x_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, p1_y_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, p2_x_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, p2_y_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, ball_x_b32_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, ball_y_b32_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, dims_pack_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, scores_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, frame_seq_i[7:0]);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, frame_seq_i[15:8]);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, link_rx_cnt_i);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, link_tx_cnt_i);

                        pkt_buf[20]   <= crc_tmp[7:0];
                        pkt_buf[21]   <= crc_tmp[15:8];
                        pkt_len_total <= 5'd22;
                        byte_idx      <= 5'd0;
                        state         <= S_SEND;
                    end
                end

                S_LOAD_TILE: begin
                    pkt_buf[6 + load_idx] <= tile_rd_data_i;
                    crc_tmp = crc16_ccitt_byte(crc_reg, tile_rd_data_i);
                    crc_reg <= crc_tmp;
                    if (load_idx == 5'd15) begin
                        pkt_buf[22]   <= crc_tmp[7:0];
                        pkt_buf[23]   <= crc_tmp[15:8];
                        pkt_len_total <= 5'd24;
                        byte_idx      <= 5'd0;
                        state         <= S_SEND;
                    end else begin
                        load_idx       <= load_idx + 5'd1;
                        tile_rd_byte_o <= load_idx[3:0] + 4'd1;
                    end
                end

                S_LOAD_BG: begin
                    if (load_idx == 5'd0 && bg_row_empty_i) begin
                        // Fila completamente vacia -> paquete compacto de 8 bytes
                        pkt_buf[0] <= SYNC0;
                        pkt_buf[1] <= SYNC1;
                        pkt_buf[2] <= PKT_BGROW;
                        pkt_buf[3] <= PROTO_VER;
                        pkt_buf[4] <= 8'd1;
                        pkt_buf[5] <= {3'b100, bg_rd_row_o};

                        crc_tmp = 16'hFFFF;
                        crc_tmp = crc16_ccitt_byte(crc_tmp, PKT_BGROW);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, PROTO_VER);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, 8'd1);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, {3'b100, bg_rd_row_o});

                        pkt_buf[6]    <= crc_tmp[7:0];
                        pkt_buf[7]    <= crc_tmp[15:8];
                        pkt_len_total <= 5'd8;
                        byte_idx      <= 5'd0;
                        state         <= S_SEND;
                    end else if (load_idx == 5'd0) begin
                        // Primera columna de fila no vacia (28 bytes totales)
                        pkt_buf[0] <= SYNC0;
                        pkt_buf[1] <= SYNC1;
                        pkt_buf[2] <= PKT_BGROW;
                        pkt_buf[3] <= PROTO_VER;
                        pkt_buf[4] <= 8'd21;
                        pkt_buf[5] <= {3'b000, bg_rd_row_o};
                        pkt_buf[6] <= bg_rd_data_i;

                        crc_tmp = 16'hFFFF;
                        crc_tmp = crc16_ccitt_byte(crc_tmp, PKT_BGROW);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, PROTO_VER);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, 8'd21);
                        crc_tmp = crc16_ccitt_byte(crc_tmp, {3'b000, bg_rd_row_o});
                        crc_tmp = crc16_ccitt_byte(crc_tmp, bg_rd_data_i);
                        crc_reg     <= crc_tmp;
                        load_idx    <= 5'd1;
                        bg_rd_col_o <= 5'd1;
                    end else begin
                        pkt_buf[6 + load_idx] <= bg_rd_data_i;
                        crc_tmp = crc16_ccitt_byte(crc_reg, bg_rd_data_i);
                        crc_reg <= crc_tmp;
                        if (load_idx == 5'd19) begin
                            pkt_buf[26]   <= crc_tmp[7:0];
                            pkt_buf[27]   <= crc_tmp[15:8];
                            pkt_len_total <= 5'd28;
                            byte_idx      <= 5'd0;
                            state         <= S_SEND;
                        end else begin
                            load_idx    <= load_idx + 5'd1;
                            bg_rd_col_o <= load_idx + 5'd1;
                        end
                    end
                end

                S_SEND: begin
                    if (!tx_busy && !tx_start) begin
                        tx_data  <= pkt_buf[byte_idx];
                        tx_start <= 1'b1;
                        if (byte_idx == (pkt_len_total - 5'd1)) begin
                            state       <= S_IDLE;
                            pkts_sent_o <= pkts_sent_o + 32'd1;
                        end else begin
                            byte_idx <= byte_idx + 5'd1;
                        end
                    end
                end
            endcase
        end
    end
endmodule
