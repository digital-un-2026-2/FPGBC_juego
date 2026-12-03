`timescale 1ns/1ps
// ============================================================================
// perip_ppu.v - PPU hardware 160x144 (VIDEO.md) con interfaz dual-clock
//               40 MHz (CPU MMIO) <-> 55 MHz (Scanout hacia ppu_mipi_adapter)
//
// Mapa de registros MMIO (Base 0x0050_0000, offsets en addr[11:0]):
//   0x000..0x3FF : TILE_RAM (1024 B: 64 tiles x 16 B, formato planar 2 bpp) -> 1 DPX9B
//   0x400..0x7FF : BG_MAP   (1024 B: 32 x 32 celdas, visibles 20 x 18)     -> 1 DPX9B
//   0x800..0x83F : OAM      (16 sprites x 32 bits: {ATTR, TILE, X+8, Y+16})
//   0xC00        : VID_CTRL   (bit 0 = BG_ON, bit 1 = SPR_ON)
//   0xC04        : VID_STATUS (R: bit 0 = IN_VBLANK, bit 1 = VBLANK_FLAG; W: bit 1 W1C)
//   0xC08        : VID_SCX    ([7:0] scroll X)
//   0xC0C        : VID_SCY    ([7:0] scroll Y)
// ============================================================================
module perip_ppu (
    // Dominio CPU (40 MHz)
    input  wire        clk_cpu,
    input  wire        rst_cpu,
    input  wire        cs,
    input  wire [11:0] addr,
    input  wire        rd,
    input  wire        wr,
    input  wire [31:0] d_in,
    input  wire [3:0]  wmask,
    output reg  [31:0] d_out,

    // Dominio Video (CLK_BYTE = 55 MHz):
    input  wire        clk_byte,
    input  wire        rst_byte,
    input  wire [9:0]  line_y,
    input  wire        in_vblank,
    input  wire [7:0]  req_gx,
    output reg  [1:0]  px_color
);
    // ------------------------------------------------------------------------
    // Decodificacion de regiones internas
    // ------------------------------------------------------------------------
    wire sel_tile   = (addr[11:10] == 2'b00);                   // 0x000..0x3FF
    wire sel_bg     = (addr[11:10] == 2'b01);                   // 0x400..0x7FF
    wire sel_oam    = (addr[11:6]  == 6'b1000_00);              // 0x800..0x83F
    wire sel_ctrl   = (addr == 12'hC00);
    wire sel_status = (addr == 12'hC04);
    wire sel_scx    = (addr == 12'hC08);
    wire sel_scy    = (addr == 12'hC0C);

    // Extrae el byte escrito desde el carril correspondiente de d_in
    reg [7:0] wr_byte;
    always @(*) begin
        case (addr[1:0])
            2'd0: wr_byte = d_in[ 7: 0];
            2'd1: wr_byte = d_in[15: 8];
            2'd2: wr_byte = d_in[23:16];
            2'd3: wr_byte = d_in[31:24];
        endcase
    end

    // ------------------------------------------------------------------------
    // Memorias DPX9B dual-clock: TILE_RAM (1 KiB) y BG_MAP (1 KiB)
    // ------------------------------------------------------------------------
    reg [7:0] tile_ram [0:1023];
    reg [7:0] bg_map   [0:1023];

    wire tile_en_cpu = cs && sel_tile && (rd || wr);
    wire tile_we_cpu = cs && sel_tile && wr;
    reg  [7:0] tile_dout_cpu;
    reg  [9:0] tile_raddr_vid;
    reg  [7:0] tile_dout_vid;

    always @(posedge clk_cpu) begin
        if (tile_en_cpu) begin
            if (tile_we_cpu) tile_ram[addr[9:0]] <= wr_byte;
            tile_dout_cpu <= tile_ram[addr[9:0]];
        end
    end

    always @(posedge clk_byte) begin
        tile_dout_vid <= tile_ram[tile_raddr_vid];
    end

    wire bg_en_cpu = cs && sel_bg && (rd || wr);
    wire bg_we_cpu = cs && sel_bg && wr;
    reg  [7:0] bg_dout_cpu;
    reg  [9:0] bg_raddr_vid;
    reg  [7:0] bg_dout_vid;

    always @(posedge clk_cpu) begin
        if (bg_en_cpu) begin
            if (bg_we_cpu) bg_map[addr[9:0]] <= wr_byte;
            bg_dout_cpu <= bg_map[addr[9:0]];
        end
    end

    always @(posedge clk_byte) begin
        bg_dout_vid <= bg_map[bg_raddr_vid];
    end

    // ------------------------------------------------------------------------
    // Registros OAM y de control (dominio 40 MHz)
    // ------------------------------------------------------------------------
    reg [31:0] oam_cpu [0:15];
    reg [1:0]  vid_ctrl;
    reg [7:0]  vid_scx;
    reg [7:0]  vid_scy;
    reg        vblank_flag;

    // CDC 55 MHz -> 40 MHz para in_vblank y evento VBlank
    reg        vblank_toggle_byte;
    reg [2:0]  vblank_toggle_sync;
    reg [1:0]  in_vblank_sync;
    wire       vblank_event_cpu = vblank_toggle_sync[2] ^ vblank_toggle_sync[1];

    always @(posedge clk_cpu) begin
        if (rst_cpu) begin
            vblank_toggle_sync <= 3'b000;
            in_vblank_sync     <= 2'b11;
        end else begin
            vblank_toggle_sync <= {vblank_toggle_sync[1:0], vblank_toggle_byte};
            in_vblank_sync     <= {in_vblank_sync[0], in_vblank};
        end
    end

    wire [3:0] oam_idx_cpu = addr[5:2];
    reg [31:0] oam_rdata_cpu;
    reg [31:0] reg_rdata_cpu;
    reg        rd_tile_q, rd_bg_q, rd_oam_q;

    integer k;
    always @(posedge clk_cpu) begin
        if (rst_cpu) begin
            for (k = 0; k < 16; k = k + 1)
                oam_cpu[k] <= 32'd0;
            vid_ctrl    <= 2'b00;
            vid_scx     <= 8'd0;
            vid_scy     <= 8'd0;
            vblank_flag <= 1'b0;
            rd_tile_q   <= 1'b0;
            rd_bg_q     <= 1'b0;
            rd_oam_q    <= 1'b0;
            oam_rdata_cpu <= 32'd0;
            reg_rdata_cpu <= 32'd0;
        end else begin
            // Escritura OAM (por palabra o byte-enable)
            if (cs && sel_oam && wr) begin
                if (wmask[0]) oam_cpu[oam_idx_cpu][ 7: 0] <= d_in[ 7: 0];
                if (wmask[1]) oam_cpu[oam_idx_cpu][15: 8] <= d_in[15: 8];
                if (wmask[2]) oam_cpu[oam_idx_cpu][23:16] <= d_in[23:16];
                if (wmask[3]) oam_cpu[oam_idx_cpu][31:24] <= d_in[31:24];
            end

            if (cs && sel_ctrl && wr && wmask[0]) vid_ctrl <= d_in[1:0];
            if (cs && sel_scx  && wr && wmask[0]) vid_scx  <= d_in[7:0];
            if (cs && sel_scy  && wr && wmask[0]) vid_scy  <= d_in[7:0];

            // Bandera VBlank sticky (W1C; si evento coincide con clear, gana evento)
            if (vblank_event_cpu)
                vblank_flag <= 1'b1;
            else if (cs && sel_status && wr && wmask[0] && d_in[1])
                vblank_flag <= 1'b0;

            // Lectura registrada en 1 ciclo
            rd_tile_q <= cs && sel_tile && rd;
            rd_bg_q   <= cs && sel_bg   && rd;
            rd_oam_q  <= cs && sel_oam  && rd;

            if (cs && sel_oam && rd)
                oam_rdata_cpu <= oam_cpu[oam_idx_cpu];

            if (cs && rd) begin
                if (sel_ctrl)        reg_rdata_cpu <= {30'b0, vid_ctrl};
                else if (sel_status) reg_rdata_cpu <= {30'b0, vblank_flag, in_vblank_sync[1]};
                else if (sel_scx)    reg_rdata_cpu <= {24'b0, vid_scx};
                else if (sel_scy)    reg_rdata_cpu <= {24'b0, vid_scy};
                else                 reg_rdata_cpu <= 32'd0;
            end
        end
    end

    always @(*) begin
        if (rd_tile_q)     d_out = {4{tile_dout_cpu}};
        else if (rd_bg_q)  d_out = {4{bg_dout_cpu}};
        else if (rd_oam_q) d_out = oam_rdata_cpu;
        else               d_out = reg_rdata_cpu;
    end

    // ------------------------------------------------------------------------
    // Dominio Video (CLK_BYTE = 55 MHz): Doble buffer de linea (512 x 2 bpp)
    // inferido como 1 bloque BSRAM/SSRAM (escritura y lectura sincronas en ↑)
    // y motor de renderizado de fondo + 16 sprites
    // ------------------------------------------------------------------------
    reg [1:0] lbuf [0:511];
    reg       disp_bank;

    always @(posedge clk_byte) begin
        px_color <= lbuf[{disp_bank, req_gx}];
    end

    // Registros sombra por cuadro en dominio clk_byte
    reg [31:0] oam_shadow [0:15];
    reg [1:0]  ctrl_shadow;
    reg [7:0]  scx_shadow;
    reg [7:0]  scy_shadow;

    // Deteccion de cambio de linea (line_y cambia en negedge CLK_BYTE)
    reg [9:0] line_y_q;
    wire      line_changed = (line_y != line_y_q);
    wire      line_71_start = line_changed && (line_y == 10'd71);
    wire      active_band_start = line_changed &&
                                  (line_y >= 10'd72) && (line_y <= 10'd644) &&
                                  (line_y[1:0] == 2'b00);
    wire [7:0] cur_gy = (line_y - 10'd72) >> 2;

    // FSM de renderizado de una fila logica (render_gy)
    localparam [3:0] R_IDLE        = 4'd0,
                     R_BG_ADDR     = 4'd1,
                     R_BG_WAIT     = 4'd2,
                     R_BG_T0_ADDR  = 4'd3,
                     R_BG_T1_ADDR  = 4'd4,
                     R_BG_T1_WAIT  = 4'd5,
                     R_BG_DRAW     = 4'd6,
                     R_SPR_CHECK   = 4'd7,
                     R_SPR_T0_ADDR = 4'd8,
                     R_SPR_T1_ADDR = 4'd9,
                     R_SPR_T1_WAIT = 4'd10,
                     R_SPR_DRAW    = 4'd11;

    reg [3:0] rstate;
    reg       render_bank;
    reg [7:0] render_gy;
    reg [4:0] tx_cnt;
    reg [2:0] px_cnt;
    reg [3:0] spr_idx;
    reg [7:0] plane0_reg;
    reg [2:0] spr_dy_reg;

    // Calculos combinacionales para fondo
    wire [7:0] gy_eff   = render_gy + scy_shadow;
    wire [4:0] bg_ty    = gy_eff[7:3];
    wire [2:0] tile_row = gy_eff[2:0];
    wire [7:0] gx_base  = {tx_cnt, 3'b000} + scx_shadow;
    wire [4:0] bg_tx    = gx_base[7:3];
    wire [2:0] bg_fine_x = scx_shadow[2:0]; // simplificado (en Pong scx=0; soporta tiles alineados o fino abajo)

    // Calculos combinacionales para sprite actual
    wire [31:0] cur_spr      = oam_shadow[spr_idx];
    wire [7:0]  cur_spr_y    = cur_spr[7:0];
    wire [7:0]  cur_spr_x    = cur_spr[15:8];
    wire [5:0]  cur_spr_tile = cur_spr[21:16];
    wire        cur_spr_vis  = cur_spr[31];

    wire signed [9:0] spr_y_screen = $signed({2'b00, cur_spr_y}) - 10'sd16;
    wire signed [9:0] spr_x_screen = $signed({2'b00, cur_spr_x}) - 10'sd8;
    wire signed [9:0] spr_dy       = $signed({2'b00, render_gy}) - spr_y_screen;
    wire              spr_in_row   = cur_spr_vis && (spr_dy >= 10'sd0) && (spr_dy < 10'sd8);

    wire signed [9:0] bg_x_calc  = $signed({5'b00000, tx_cnt, 3'b000}) - $signed({7'b0, bg_fine_x}) + $signed({7'b0, px_cnt});
    wire [7:0]        bg_x_wr    = bg_x_calc[7:0];
    wire [1:0]        bg_px_col  = ctrl_shadow[0] ? {tile_dout_vid[3'd7 - px_cnt], plane0_reg[3'd7 - px_cnt]} : 2'b00;

    wire signed [9:0] spr_x_calc = spr_x_screen + $signed({7'b0, px_cnt});
    wire [1:0]        spr_px_col = {tile_dout_vid[3'd7 - px_cnt], plane0_reg[3'd7 - px_cnt]};

    reg       lbuf_we;
    reg [8:0] lbuf_waddr;
    reg [1:0] lbuf_wdata;

    always @(posedge clk_byte) begin
        if (lbuf_we)
            lbuf[lbuf_waddr] <= lbuf_wdata;
    end

    integer s;
    always @(posedge clk_byte) begin
        if (rst_byte) begin
            line_y_q           <= 10'd0;
            vblank_toggle_byte <= 1'b0;
            disp_bank          <= 1'b0;
            rstate             <= R_IDLE;
            render_bank        <= 1'b0;
            render_gy          <= 8'd0;
            tx_cnt             <= 5'd0;
            px_cnt             <= 3'd0;
            spr_idx            <= 4'd15;
            plane0_reg         <= 8'd0;
            spr_dy_reg         <= 3'd0;
            tile_raddr_vid     <= 10'd0;
            bg_raddr_vid       <= 10'd0;
            ctrl_shadow        <= 2'b00;
            scx_shadow         <= 8'd0;
            scy_shadow         <= 8'd0;
            lbuf_we            <= 1'b0;
            lbuf_waddr         <= 9'd0;
            lbuf_wdata         <= 2'd0;
            for (s = 0; s < 16; s = s + 1)
                oam_shadow[s] <= 32'd0;
        end else begin
            line_y_q <= line_y;
            lbuf_we  <= 1'b0;

            // Pulso de fin de cuadro activo (719 -> 0) hacia dominio CPU
            if (line_y_q == 10'd719 && line_y == 10'd0) begin
                vblank_toggle_byte <= ~vblank_toggle_byte;
            end

            // Disparos por cambio de linea fisica
            if (line_71_start) begin
                // Captura limpia de OAM y registros antes de empezar las 576 lineas activas
                ctrl_shadow <= vid_ctrl;
                scx_shadow  <= vid_scx;
                scy_shadow  <= vid_scy;
                for (s = 0; s < 16; s = s + 1)
                    oam_shadow[s] <= oam_cpu[s];

                render_gy   <= 8'd0;
                render_bank <= 1'b0;
                tx_cnt      <= 5'd0;
                px_cnt      <= 3'd0;
                rstate      <= vid_ctrl[0] ? R_BG_ADDR : R_BG_DRAW;
            end else if (active_band_start) begin
                disp_bank <= cur_gy[0];
                if (cur_gy < 8'd143) begin
                    render_gy   <= cur_gy + 8'd1;
                    render_bank <= ~cur_gy[0];
                    tx_cnt      <= 5'd0;
                    px_cnt      <= 3'd0;
                    rstate      <= ctrl_shadow[0] ? R_BG_ADDR : R_BG_DRAW;
                end
            end else begin
                // Maquina de renderizado de fila logica render_gy
                case (rstate)
                    R_IDLE: begin
                    end

                    R_BG_ADDR: begin
                        bg_raddr_vid <= {bg_ty, bg_tx};
                        rstate       <= R_BG_WAIT;
                    end

                    R_BG_WAIT: begin
                        rstate <= R_BG_T0_ADDR;
                    end

                    R_BG_T0_ADDR: begin
                        tile_raddr_vid <= {bg_dout_vid[5:0], tile_row, 1'b0};
                        rstate         <= R_BG_T1_ADDR;
                    end

                    R_BG_T1_ADDR: begin
                        tile_raddr_vid <= {bg_dout_vid[5:0], tile_row, 1'b1};
                        rstate         <= R_BG_T1_WAIT;
                    end

                    R_BG_T1_WAIT: begin
                        plane0_reg <= tile_dout_vid;
                        rstate     <= R_BG_DRAW;
                    end

                    R_BG_DRAW: begin
                        if (bg_x_calc >= 10'sd0 && bg_x_calc < 10'sd160) begin
                            lbuf_we    <= 1'b1;
                            lbuf_waddr <= {render_bank, bg_x_wr};
                            lbuf_wdata <= bg_px_col;
                        end

                        if (px_cnt == 3'd7) begin
                            px_cnt <= 3'd0;
                            if (tx_cnt == ((scx_shadow[2:0] == 3'd0) ? 5'd19 : 5'd20)) begin
                                spr_idx <= 4'd15;
                                rstate  <= ctrl_shadow[1] ? R_SPR_CHECK : R_IDLE;
                            end else begin
                                tx_cnt <= tx_cnt + 5'd1;
                                rstate <= ctrl_shadow[0] ? R_BG_ADDR : R_BG_DRAW;
                            end
                        end else begin
                            px_cnt <= px_cnt + 3'd1;
                        end
                    end

                    R_SPR_CHECK: begin
                        if (spr_in_row) begin
                            spr_dy_reg <= spr_dy[2:0];
                            rstate     <= R_SPR_T0_ADDR;
                        end else if (spr_idx == 4'd0) begin
                            rstate <= R_IDLE;
                        end else begin
                            spr_idx <= spr_idx - 4'd1;
                        end
                    end

                    R_SPR_T0_ADDR: begin
                        tile_raddr_vid <= {cur_spr_tile, spr_dy_reg, 1'b0};
                        rstate         <= R_SPR_T1_ADDR;
                    end

                    R_SPR_T1_ADDR: begin
                        tile_raddr_vid <= {cur_spr_tile, spr_dy_reg, 1'b1};
                        rstate         <= R_SPR_T1_WAIT;
                    end

                    R_SPR_T1_WAIT: begin
                        plane0_reg <= tile_dout_vid;
                        px_cnt     <= 3'd0;
                        rstate     <= R_SPR_DRAW;
                    end

                    R_SPR_DRAW: begin
                        if (spr_px_col != 2'b00 && spr_x_calc >= 10'sd0 && spr_x_calc < 10'sd160) begin
                            lbuf_we    <= 1'b1;
                            lbuf_waddr <= {render_bank, spr_x_calc[7:0]};
                            lbuf_wdata <= spr_px_col;
                        end

                        if (px_cnt == 3'd7) begin
                            px_cnt <= 3'd0;
                            if (spr_idx == 4'd0) begin
                                rstate <= R_IDLE;
                            end else begin
                                spr_idx <= spr_idx - 4'd1;
                                rstate  <= R_SPR_CHECK;
                            end
                        end else begin
                            px_cnt <= px_cnt + 3'd1;
                        end
                    end

                    default: rstate <= R_IDLE;
                endcase
            end
        end
    end

endmodule
