`timescale 1ns/1ps
// ============================================================================
// ppu_mipi_adapter.v - Reemplazo directo de video_source.v para mipi_tx
//
// Adapta la salida logica de perip_ppu (160x144, 2 bpp) a la pantalla fisica
// MIPI DSI de 720x720 RGB888 (1080 palabras/linea, 720 lineas activas):
//   - Escalado entero exacto 4x4 -> ventana activa de 640x576 centrada
//     (bordes izq/der = 40 px; bordes sup/inf = 72 px; relacion 10:9 exacta).
//   - Como X_LEFT=40 es multiplo de 4, cada par (P0, P1) pertenece al mismo
//     pixel logico gx, manteniendo empaquetado de 3 fases en negedge CLK_BYTE.
// ============================================================================
module ppu_mipi_adapter (
    input  wire        CLK_BYTE,
    input  wire        RST_BYTE,   // Sincrono activo en 1
    input  wire        INIT_DONE,
    input  wire        VID_RD,

    output wire        VID_REQ,
    output wire        VID_LINE_RDY,
    output reg  [15:0] VID_WORD,

    // Interfaz hacia perip_ppu (dominio CLK_BYTE)
    output reg  [9:0]  line_y,
    output reg         in_vblank,
    output wire [7:0]  req_gx,
    input  wire [1:0]  px_color
);
    localparam [10:0] LAST_ADDR = 11'd1079;
    localparam [9:0]  LAST_LINE = 10'd719;

    // Ventana 640x576 centrada en 720x720 (40..679 en X, 72..647 en Y)
    localparam [9:0] X_PAIR_START = 10'd20;   // pixel 40 / 2
    localparam [9:0] X_PAIR_END   = 10'd340;  // pixel 680 / 2
    localparam [9:0] Y_START      = 10'd72;
    localparam [9:0] Y_END        = 10'd648;

    wire enabled = INIT_DONE && !RST_BYTE;
    wire adv     = enabled && VID_RD;

    reg [10:0] addr;
    reg [1:0]  rgb_phase;
    reg [9:0]  pair_idx;

    assign VID_REQ      = enabled && (addr == 11'd0);
    assign VID_LINE_RDY = VID_REQ;

    // Contadores sincronizados al flanco de bajada requerido por mipi_tx
    always @(negedge CLK_BYTE) begin
        if (RST_BYTE) begin
            addr      <= 11'd0;
            rgb_phase <= 2'd0;
            pair_idx  <= 10'd0;
            line_y    <= 10'd0;
            in_vblank <= 1'b1;
        end else if (adv) begin
            if (line_y == 10'd0 && addr == 11'd0)
                in_vblank <= 1'b0;

            if (addr == LAST_ADDR) begin
                addr      <= 11'd0;
                rgb_phase <= 2'd0;
                pair_idx  <= 10'd0;
                if (line_y == LAST_LINE) begin
                    line_y    <= 10'd0;
                    in_vblank <= 1'b1;
                end else begin
                    line_y <= line_y + 10'd1;
                end
            end else begin
                addr <= addr + 11'd1;
                if (rgb_phase == 2'd2) begin
                    rgb_phase <= 2'd0;
                    pair_idx  <= pair_idx + 10'd1;
                end else begin
                    rgb_phase <= rgb_phase + 2'd1;
                end
            end
        end
    end

    // Coordenada horizontal logica (0..159)
    wire in_x = (pair_idx >= X_PAIR_START) && (pair_idx < X_PAIR_END);
    wire in_y = (line_y   >= Y_START)      && (line_y   < Y_END);
    wire [9:0] x_rel = pair_idx - X_PAIR_START;
    assign req_gx = in_x ? x_rel[8:1] : 8'd0;

    // Paleta RGB888 de 4 tonos + color de marco exterior (azul oscuro elegante)
    reg [7:0] r, g, b;
    always @(*) begin
        if (!(in_x && in_y)) begin
            r = 8'h08; g = 8'h0C; b = 8'h18; // Marco 40px izq/der, 72px sup/inf
        end else begin
            case (px_color)
                2'd0: begin r = 8'h0C; g = 8'h12; b = 8'h20; end // Fondo campo
                2'd1: begin r = 8'h48; g = 8'h70; b = 8'hA0; end // Tono medio
                2'd2: begin r = 8'h70; g = 8'hB0; b = 8'hE0; end // Paredes sup/inf
                2'd3: begin r = 8'hF8; g = 8'hFC; b = 8'hFF; end // Blanco (paletas, bola, texto)
            endcase
        end
    end

    // Empaquetado RGB888 de 2 carriles (P0 == P1 dentro del escalado 4x4)
    always @(*) begin
        case (rgb_phase)
            2'd0:    VID_WORD = {g, r}; // D0=R0, D1=G0
            2'd1:    VID_WORD = {r, b}; // D0=B0, D1=R1
            2'd2:    VID_WORD = {b, g}; // D0=G1, D1=B1
            default: VID_WORD = 16'h0000;
        endcase
    end

endmodule
