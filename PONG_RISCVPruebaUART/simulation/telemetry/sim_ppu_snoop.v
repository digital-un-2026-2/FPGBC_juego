`timescale 1ns/1ps
// ============================================================================
// sim_ppu_snoop.v - Monitor pasivo SOLO DE SIMULACION sobre el bus MMIO PPU
//
// Observa exclusivamente las escrituras reales del FemtoRV32 hacia perip_ppu
// (TILE_RAM 0x000..0x3FF, BG_MAP 0x400..0x7FF, OAM 0x800..0x83F) sin alterar
// perip_ppu, pong_soc ni el firmware Pong, y expone tanto los sprites/estado
// como el contenido real de TILE_RAM y BG_MAP con banderas dirty por fila/tile.
// ============================================================================
module sim_ppu_snoop (
    input  wire        clk,
    input  wire        rst,
    input  wire        ppu_cs,
    input  wire [11:0] ppu_addr,
    input  wire        ppu_wr,
    input  wire [31:0] ppu_wdata,
    input  wire [3:0]  ppu_wmask,
    input  wire [31:0] status_out,

    // Control de sincronizacion VRAM hacia telemetria
    input  wire        force_bg_sync_i,
    input  wire        force_tile_sync_i,
    input  wire        bg_ack_valid_i,
    input  wire [4:0]  bg_ack_row_i,
    input  wire        tile_ack_valid_i,
    input  wire [5:0]  tile_ack_idx_i,

    // Puertos de lectura de TILE_RAM y BG_MAP para sim_uart_telemetry
    input  wire [4:0]  bg_rd_row_i,
    input  wire [4:0]  bg_rd_col_i,
    output wire [7:0]  bg_rd_data_o,
    output wire        bg_row_empty_o,
    input  wire [5:0]  tile_rd_idx_i,
    input  wire [3:0]  tile_rd_byte_i,
    output wire [7:0]  tile_rd_data_o,
    output reg  [17:0] bg_dirty_o,
    output reg  [63:0] tile_dirty_o,

    // Datos estructurados extraidos directamente de OAM y BG_MAP reales
    output wire        p1_vis,
    output wire [7:0]  p1_x,
    output wire [7:0]  p1_y,
    output wire        p2_vis,
    output wire [7:0]  p2_x,
    output wire [7:0]  p2_y,
    output wire        ball_vis,
    output wire [7:0]  ball_x_b32,
    output wire [7:0]  ball_y_b32,
    output reg  [3:0]  score1,
    output reg  [3:0]  score2,
    output wire [2:0]  game_state,
    output wire [1:0]  role_out,
    output wire [2:0]  over_result,
    output wire [15:0] frame_seq,
    output reg         frame_pulse
);
    // Constantes de tiles de pongv1.9 (firmware/common/tiles.h)
    localparam [7:0] TILE_WALL   = 8'd2;
    localparam [7:0] TILE_DIGIT0 = 8'd5;
    localparam [7:0] TILE_A      = 8'd15;
    localparam [7:0] TILE_C      = 8'd17;
    localparam [7:0] TILE_E      = 8'd19;
    localparam [7:0] TILE_G      = 8'd21;
    localparam [7:0] TILE_I      = 8'd23;
    localparam [7:0] TILE_J      = 8'd24;
    localparam [7:0] TILE_O      = 8'd29;
    localparam [7:0] TILE_P      = 8'd30;
    localparam [7:0] TILE_S      = 8'd33;
    localparam [7:0] TILE_T      = 8'd34;
    localparam [7:0] TILE_U      = 8'd35;

    wire sel_tile = (ppu_addr[11:10] == 2'b00);      // 0x000..0x3FF
    wire sel_bg   = (ppu_addr[11:10] == 2'b01);      // 0x400..0x7FF
    wire sel_oam  = (ppu_addr[11:6]  == 6'b1000_00); // 0x800..0x83F

    reg [7:0] wr_byte;
    always @(*) begin
        case (ppu_addr[1:0])
            2'd0: wr_byte = ppu_wdata[ 7: 0];
            2'd1: wr_byte = ppu_wdata[15: 8];
            2'd2: wr_byte = ppu_wdata[23:16];
            2'd3: wr_byte = ppu_wdata[31:24];
        endcase
    end

    reg [7:0]  tile_ram [0:1023];
    reg [7:0]  bg_map   [0:1023];
    reg [31:0] oam      [0:15];

    reg [63:0] tile_written;
    reg [63:0] tile_dirty_accum;
    reg [17:0] bg_dirty_accum;

    wire [3:0] oam_idx = ppu_addr[5:2];
    reg [15:0] prev_frame_seq;
    reg [7:0]  prev_ball_x_b32;
    reg [7:0]  prev_ball_y_b32;
    reg        ball_static;

    // Lectura combinacional de TILE_RAM y BG_MAP para empaquetado de telemetria
    assign bg_rd_data_o   = bg_map[{bg_rd_row_i, bg_rd_col_i}];
    assign tile_rd_data_o = tile_ram[{tile_rd_idx_i, tile_rd_byte_i}];

    // Detecta si la fila consultada (20 columnas visibles) esta completamente vacia
    assign bg_row_empty_o = (bg_map[{bg_rd_row_i, 5'd0}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd1}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd2}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd3}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd4}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd5}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd6}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd7}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd8}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd9}]  == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd10}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd11}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd12}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd13}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd14}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd15}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd16}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd17}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd18}] == 8'd0) &&
                            (bg_map[{bg_rd_row_i, 5'd19}] == 8'd0);

    // Extraccion directa de sprites desde OAM (SPR_P1=0, SPR_P2=4, SPR_BALL=8)
    assign p1_vis     = oam[0][31];
    assign p1_y       = oam[0][7:0]  - 8'd16;
    assign p1_x       = oam[0][15:8] - 8'd8;

    assign p2_vis     = oam[4][31];
    assign p2_y       = oam[4][7:0]  - 8'd16;
    assign p2_x       = oam[4][15:8] - 8'd8;

    assign ball_vis   = oam[8][31];
    assign ball_y_b32 = oam[8][7:0]  + 8'd16;
    assign ball_x_b32 = oam[8][15:8] + 8'd24;

    assign frame_seq  = status_out[15:0];

    // Decodificacion de estado, rol y resultado directamente desde BG_MAP
    wire [7:0] bg_s1 = bg_map[1 * 32 + 6];
    wire [7:0] bg_s2 = bg_map[1 * 32 + 13];

    wire is_title     = (bg_map[2 * 32 + 6] == TILE_P) && (bg_map[2 * 32 + 8] == TILE_O);
    wire is_link_wait = (bg_map[6 * 32 + 5] == TILE_C) && (bg_map[6 * 32 + 6] == TILE_O);
    wire is_lost      = (bg_map[6 * 32 + 4] == TILE_S) && (bg_map[6 * 32 + 5] == TILE_I);
    wire is_pause     = (bg_map[8 * 32 + 8] == TILE_P) && (bg_map[8 * 32 + 9] == TILE_A);

    wire is_over_win  = (bg_map[6 * 32 + 6] == TILE_G) && (bg_map[6 * 32 + 10] == TILE_S);
    wire is_over_lose = (bg_map[6 * 32 + 6] == TILE_P) && (bg_map[6 * 32 + 7] == TILE_E);
    wire is_over_j1   = (bg_map[6 * 32 + 6] == TILE_G) && (bg_map[6 * 32 + 12] == (TILE_DIGIT0 + 8'd1));
    wire is_over_j2   = (bg_map[6 * 32 + 6] == TILE_G) && (bg_map[6 * 32 + 12] == (TILE_DIGIT0 + 8'd2));
    wire is_over      = is_over_win | is_over_lose | is_over_j1 | is_over_j2;
    wire has_field    = (bg_map[2 * 32 + 0] == TILE_WALL);

    wire is_master    = (bg_map[0 * 32 + 6]  == TILE_T) && (bg_map[0 * 32 + 7]  == TILE_U);
    wire is_slave     = (bg_map[0 * 32 + 13] == TILE_T) && (bg_map[0 * 32 + 14] == TILE_U);
    wire is_local     = (bg_map[0 * 32 + 5]  == TILE_J) && (bg_map[0 * 32 + 6]  == (TILE_DIGIT0 + 8'd1));

    assign role_out = is_master ? 2'd2 :
                      is_slave  ? 2'd3 :
                      is_local  ? 2'd1 : 2'd0;

    assign over_result = is_over_win  ? 3'd1 :
                         is_over_lose ? 3'd2 :
                         is_over_j1   ? 3'd3 :
                         is_over_j2   ? 3'd4 : 3'd0;

    assign game_state = is_title     ? 3'd0 :
                        is_link_wait ? 3'd5 :
                        is_lost      ? 3'd6 :
                        is_pause     ? 3'd3 :
                        is_over      ? 3'd4 :
                        (has_field && ball_static && ball_x_b32 == 8'd108 && ball_y_b32 == 8'd108) ? 3'd1 :
                        has_field    ? 3'd2 : 3'd0;

    wire [17:0] bg_ack_mask   = (bg_ack_valid_i && bg_ack_row_i < 5'd18) ? (18'd1 << bg_ack_row_i) : 18'd0;
    wire [63:0] tile_ack_mask = tile_ack_valid_i ? (64'd1 << tile_ack_idx_i) : 64'd0;

    integer i;
    always @(posedge clk) begin
        if (rst) begin
            for (i = 0; i < 16; i = i + 1)
                oam[i] <= 32'd0;
            for (i = 0; i < 1024; i = i + 1) begin
                bg_map[i]   <= 8'd0;
                tile_ram[i] <= 8'd0;
            end
            tile_written     <= 64'd0;
            tile_dirty_accum <= 64'd0;
            bg_dirty_accum   <= 18'd0;
            tile_dirty_o     <= 64'd0;
            bg_dirty_o       <= 18'd0;
            prev_frame_seq   <= 16'd0;
            frame_pulse      <= 1'b0;
            score1           <= 4'd0;
            score2           <= 4'd0;
            prev_ball_x_b32  <= 8'd0;
            prev_ball_y_b32  <= 8'd0;
            ball_static      <= 1'b1;
        end else begin
            frame_pulse <= 1'b0;

            // Limpiar bits reconocidos por el transmisor de telemetria
            bg_dirty_o   <= (bg_dirty_o   & ~bg_ack_mask)   | (force_bg_sync_i   ? 18'h3FFFF    : 18'd0);
            tile_dirty_o <= (tile_dirty_o & ~tile_ack_mask) | (force_tile_sync_i ? tile_written : 64'd0);

            // Espejo de escrituras TILE_RAM (0x000..0x3FF)
            if (ppu_cs && sel_tile && ppu_wr) begin
                if (tile_ram[ppu_addr[9:0]] != wr_byte || !tile_written[ppu_addr[9:4]])
                    tile_dirty_accum[ppu_addr[9:4]] <= 1'b1;
                tile_written[ppu_addr[9:4]] <= 1'b1;
                tile_ram[ppu_addr[9:0]]     <= wr_byte;
            end

            // Espejo de escrituras BG_MAP (0x400..0x7FF)
            if (ppu_cs && sel_bg && ppu_wr) begin
                if (ppu_addr[9:5] < 5'd18 && ppu_addr[4:0] < 5'd20 &&
                    bg_map[ppu_addr[9:0]] != wr_byte)
                    bg_dirty_accum[ppu_addr[9:5]] <= 1'b1;
                bg_map[ppu_addr[9:0]] <= wr_byte;
            end

            // Espejo de escrituras OAM (0x800..0x83F)
            if (ppu_cs && sel_oam && ppu_wr) begin
                if (ppu_wmask[0]) oam[oam_idx][ 7: 0] <= ppu_wdata[ 7: 0];
                if (ppu_wmask[1]) oam[oam_idx][15: 8] <= ppu_wdata[15: 8];
                if (ppu_wmask[2]) oam[oam_idx][23:16] <= ppu_wdata[23:16];
                if (ppu_wmask[3]) oam[oam_idx][31:24] <= ppu_wdata[31:24];
            end

            // Fin de cuadro real desde hal_frame() (SYS_STATUS = 0x5047xxxx)
            if (status_out[31:16] == 16'h5047 && status_out[15:0] != prev_frame_seq) begin
                prev_frame_seq   <= status_out[15:0];
                frame_pulse      <= 1'b1;
                ball_static      <= (ball_x_b32 == prev_ball_x_b32) &&
                                    (ball_y_b32 == prev_ball_y_b32);
                prev_ball_x_b32  <= ball_x_b32;
                prev_ball_y_b32  <= ball_y_b32;

                // Publicar deltas atomicos de VRAM al cerrar el cuadro
                bg_dirty_o       <= ((bg_dirty_o   & ~bg_ack_mask)   | bg_dirty_accum)   | (force_bg_sync_i   ? 18'h3FFFF    : 18'd0);
                tile_dirty_o     <= ((tile_dirty_o & ~tile_ack_mask) | tile_dirty_accum) | (force_tile_sync_i ? tile_written : 64'd0);
                bg_dirty_accum   <= 18'd0;
                tile_dirty_accum <= 64'd0;

                if (is_title || is_link_wait) begin
                    score1 <= 4'd0;
                    score2 <= 4'd0;
                end else begin
                    if (bg_s1 >= TILE_DIGIT0 && bg_s1 <= (TILE_DIGIT0 + 8'd9))
                        score1 <= bg_s1[3:0] - 4'd5;
                    if (bg_s2 >= TILE_DIGIT0 && bg_s2 <= (TILE_DIGIT0 + 8'd9))
                        score2 <= bg_s2[3:0] - 4'd5;
                end
            end
        end
    end

endmodule
