`timescale 1ns/1ps
// ============================================================================
// pong_sim_dual_top.v - Banco RTL Dual-FPGA optimizado (SOLO SIMULACION)
//
// Instancia intactos:
//   - Dos nodos pong_soc + perip_ppu (FPGBC #1 y FPGBC #2) @ 40 MHz
//   - Enlace fisico cruzado GB Link UART 57600 8N1 (uart_tx1 <-> uart_rx2)
//   - Instrumentacion exclusiva de simulacion:
//       * sim_ppu_snoop x2 (observa TILE_RAM, BG_MAP y OAM reales)
//       * link_byte_counter x2 (cuenta tramas 57600 8N1 reales en GB Link)
//       * sim_uart_telemetry (PONG-UART-TLM v2 a TELEM_BAUD, default 921600 8N1)
// ============================================================================
module link_byte_counter #(
    parameter integer CLK_HZ = 40_000_000,
    parameter integer BAUD   = 57_600
) (
    input  wire clk,
    input  wire rst,
    input  wire uart_rx,
    output reg  byte_pulse_o
);
    localparam integer CLKS_PER_BIT = (CLK_HZ + (BAUD / 2)) / BAUD;
    localparam integer HALF_BIT     = CLKS_PER_BIT / 2;
    localparam integer WAIT_STOP    = 9 * CLKS_PER_BIT - 1;

    localparam [1:0] S_IDLE  = 2'd0,
                     S_START = 2'd1,
                     S_DATA  = 2'd2;

    reg [1:0]  st;
    reg [12:0] cnt;

    always @(posedge clk) begin
        if (rst) begin
            st           <= S_IDLE;
            cnt          <= 13'd0;
            byte_pulse_o <= 1'b0;
        end else begin
            byte_pulse_o <= 1'b0;
            case (st)
                S_IDLE: begin
                    cnt <= 13'd0;
                    if (!uart_rx)
                        st <= S_START;
                end
                S_START: begin
                    if (cnt == HALF_BIT[12:0]) begin
                        cnt <= 13'd0;
                        st  <= !uart_rx ? S_DATA : S_IDLE;
                    end else begin
                        cnt <= cnt + 13'd1;
                    end
                end
                S_DATA: begin
                    if (cnt == WAIT_STOP[12:0]) begin
                        cnt <= 13'd0;
                        st  <= S_IDLE;
                        if (uart_rx)
                            byte_pulse_o <= 1'b1;
                    end else begin
                        cnt <= cnt + 13'd1;
                    end
                end
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule

module pong_sim_dual_top #(
    parameter integer CLK_HZ            = 40_000_000,
    parameter integer BAUD              = 57_600,   // GB Link entre FPGBC #1 y #2 (NO MODIFICAR)
    parameter integer TELEM_BAUD        = 921_600,  // Canal virtual de telemetria hacia Python
    parameter integer DEBOUNCE_CYCLES   = 1,
    parameter integer TIMER_INIT_PERIOD = 96_000,
    parameter         P1_INIT_B0        = "build/sim_vis_p1/pong_player1_b0.hex",
    parameter         P1_INIT_B1        = "build/sim_vis_p1/pong_player1_b1.hex",
    parameter         P1_INIT_B2        = "build/sim_vis_p1/pong_player1_b2.hex",
    parameter         P1_INIT_B3        = "build/sim_vis_p1/pong_player1_b3.hex",
    parameter         P2_INIT_B0        = "build/sim_vis_p2/pong_player2_b0.hex",
    parameter         P2_INIT_B1        = "build/sim_vis_p2/pong_player2_b1.hex",
    parameter         P2_INIT_B2        = "build/sim_vis_p2/pong_player2_b2.hex",
    parameter         P2_INIT_B3        = "build/sim_vis_p2/pong_player2_b3.hex"
) (
    input  wire        clk,
    input  wire        resetn,
    input  wire [7:0]  btn1_n,
    input  wire [7:0]  btn2_n,
    input  wire        cable_ok,
    input  wire        telem_src_sel,   // 0 = FPGBC #1, 1 = FPGBC #2
    input  wire        auto_play_flag,
    input  wire        sync_bg_pulse,   // Pulso 1 ciclo: reenviar 18 filas BG_MAP
    input  wire        sync_tile_pulse, // Pulso 1 ciclo: reenviar TILE_RAM completo

    // Linea serie de telemetria (TELEM_BAUD 8N1)
    output wire        telem_uart_tx,
    output wire        telem_busy,
    output wire [31:0] telem_pkts_sent,

    // Observacion de estado para el driver de botones virtuales / depuracion
    output wire        link_oe1,
    output wire        link_oe2,
    output wire        bus_fault1,
    output wire        bus_fault2,
    output wire [31:0] status1,
    output wire [31:0] status2,
    output wire [2:0]  n1_game_state,
    output wire [2:0]  n2_game_state,
    output wire [1:0]  n1_role,
    output wire [1:0]  n2_role,
    output wire [7:0]  n1_p1_y,
    output wire [7:0]  n1_p2_y,
    output wire [7:0]  n1_ball_x_b32,
    output wire [7:0]  n1_ball_y_b32,
    output wire [7:0]  n2_p1_y,
    output wire [7:0]  n2_p2_y,
    output wire [7:0]  n2_ball_x_b32,
    output wire [7:0]  n2_ball_y_b32
);
    // Registrar todas las entradas primarias elimina caminos combinacionales _ico en Verilator
    reg        resetn_r    = 1'b0;
    reg [7:0]  btn1_n_r    = 8'hFF;
    reg [7:0]  btn2_n_r    = 8'hFF;
    reg        cable_ok_r  = 1'b1;
    reg        telem_src_r = 1'b0;
    reg        auto_play_r = 1'b0;
    reg        sync_bg_r   = 1'b0;
    reg        sync_tile_r = 1'b0;
    reg        telem_src_q = 1'b0;

    always @(posedge clk) begin
        resetn_r    <= resetn;
        btn1_n_r    <= btn1_n;
        btn2_n_r    <= btn2_n;
        cable_ok_r  <= cable_ok;
        telem_src_r <= telem_src_sel;
        auto_play_r <= auto_play_flag;
        sync_bg_r   <= sync_bg_pulse;
        sync_tile_r <= sync_tile_pulse;
        if (!resetn_r)
            telem_src_q <= 1'b0;
        else
            telem_src_q <= telem_src_r;
    end

    wire rst         = ~resetn_r;
    wire src_changed = (telem_src_r != telem_src_q);

    // ------------------------------------------------------------------------
    // Enlace GB Link real entre FPGBC #1 y FPGBC #2 (57600 8N1, sin VCC)
    // ------------------------------------------------------------------------
    wire uart_tx1, uart_tx2;
    wire uart_rx1 = cable_ok_r ? uart_tx2 : 1'b1;
    wire uart_rx2 = cable_ok_r ? uart_tx1 : 1'b1;

    // ------------------------------------------------------------------------
    // Nodo 1: FPGBC #1 (pong_soc + perip_ppu intactos)
    // ------------------------------------------------------------------------
    wire        ppu1_cs, ppu1_rd, ppu1_wr;
    wire [11:0] ppu1_addr;
    wire [31:0] ppu1_wdata, ppu1_rdata;
    wire [3:0]  ppu1_wmask;

    pong_soc #(
        .CLK_HZ            (CLK_HZ),
        .BAUD              (BAUD),
        .DEBOUNCE_CYCLES   (DEBOUNCE_CYCLES),
        .TIMER_INIT_PERIOD (TIMER_INIT_PERIOD),
        .INIT_FILE_B0      (P1_INIT_B0),
        .INIT_FILE_B1      (P1_INIT_B1),
        .INIT_FILE_B2      (P1_INIT_B2),
        .INIT_FILE_B3      (P1_INIT_B3)
    ) u_soc1 (
        .clk              (clk),
        .resetn           (resetn_r),
        .uart_rx          (uart_rx1),
        .uart_tx          (uart_tx1),
        .link_oe          (link_oe1),
        .btn_n            (btn1_n_r),
        .ppu_cs           (ppu1_cs),
        .ppu_addr         (ppu1_addr),
        .ppu_rd           (ppu1_rd),
        .ppu_wr           (ppu1_wr),
        .ppu_wdata        (ppu1_wdata),
        .ppu_wmask        (ppu1_wmask),
        .ppu_rdata        (ppu1_rdata),
        .mipi_init_done_i (1'b0),
        .status_out       (status1),
        .bus_fault        (bus_fault1)
    );

    perip_ppu u_ppu1 (
        .clk_cpu(clk), .rst_cpu(rst),
        .cs(ppu1_cs), .addr(ppu1_addr), .rd(ppu1_rd), .wr(ppu1_wr),
        .d_in(ppu1_wdata), .wmask(ppu1_wmask), .d_out(ppu1_rdata),
        .clk_byte(1'b0), .rst_byte(1'b1),
        .line_y(10'd0), .in_vblank(1'b1), .req_gx(8'd0), .px_color()
    );

    // ------------------------------------------------------------------------
    // Nodo 2: FPGBC #2 (pong_soc + perip_ppu intactos)
    // ------------------------------------------------------------------------
    wire        ppu2_cs, ppu2_rd, ppu2_wr;
    wire [11:0] ppu2_addr;
    wire [31:0] ppu2_wdata, ppu2_rdata;
    wire [3:0]  ppu2_wmask;

    pong_soc #(
        .CLK_HZ            (CLK_HZ),
        .BAUD              (BAUD),
        .DEBOUNCE_CYCLES   (DEBOUNCE_CYCLES),
        .TIMER_INIT_PERIOD (TIMER_INIT_PERIOD),
        .INIT_FILE_B0      (P2_INIT_B0),
        .INIT_FILE_B1      (P2_INIT_B1),
        .INIT_FILE_B2      (P2_INIT_B2),
        .INIT_FILE_B3      (P2_INIT_B3)
    ) u_soc2 (
        .clk              (clk),
        .resetn           (resetn_r),
        .uart_rx          (uart_rx2),
        .uart_tx          (uart_tx2),
        .link_oe          (link_oe2),
        .btn_n            (btn2_n_r),
        .ppu_cs           (ppu2_cs),
        .ppu_addr         (ppu2_addr),
        .ppu_rd           (ppu2_rd),
        .ppu_wr           (ppu2_wr),
        .ppu_wdata        (ppu2_wdata),
        .ppu_wmask        (ppu2_wmask),
        .ppu_rdata        (ppu2_rdata),
        .mipi_init_done_i (1'b0),
        .status_out       (status2),
        .bus_fault        (bus_fault2)
    );

    perip_ppu u_ppu2 (
        .clk_cpu(clk), .rst_cpu(rst),
        .cs(ppu2_cs), .addr(ppu2_addr), .rd(ppu2_rd), .wr(ppu2_wr),
        .d_in(ppu2_wdata), .wmask(ppu2_wmask), .d_out(ppu2_rdata),
        .clk_byte(1'b0), .rst_byte(1'b1),
        .line_y(10'd0), .in_vblank(1'b1), .req_gx(8'd0), .px_color()
    );

    // ------------------------------------------------------------------------
    // Snoopers pasivos de PPU (solo simulacion)
    // ------------------------------------------------------------------------
    wire [4:0]  tlm_bg_rd_row, tlm_bg_rd_col, tlm_bg_ack_row;
    wire [5:0]  tlm_tile_rd_idx, tlm_tile_ack_idx;
    wire [3:0]  tlm_tile_rd_byte;
    wire        tlm_bg_ack_valid, tlm_tile_ack_valid;

    wire        n1_p1_vis, n1_p2_vis, n1_ball_vis, n1_frame_pulse;
    wire [7:0]  n1_p1_x, n1_p2_x, n1_bg_data, n1_tile_data;
    wire [3:0]  n1_s1, n1_s2;
    wire [2:0]  n1_over;
    wire [15:0] n1_fseq;
    wire [17:0] n1_bg_dirty;
    wire [63:0] n1_tile_dirty;

    sim_ppu_snoop u_snoop1 (
        .clk(clk), .rst(rst),
        .ppu_cs(ppu1_cs), .ppu_addr(ppu1_addr), .ppu_wr(ppu1_wr),
        .ppu_wdata(ppu1_wdata), .ppu_wmask(ppu1_wmask), .status_out(status1),
        .force_bg_sync_i   ((!telem_src_r) && (sync_bg_r || src_changed)),
        .force_tile_sync_i ((!telem_src_r) && sync_tile_r),
        .bg_ack_valid_i    ((!telem_src_r) && tlm_bg_ack_valid),
        .bg_ack_row_i      (tlm_bg_ack_row),
        .tile_ack_valid_i  ((!telem_src_r) && tlm_tile_ack_valid),
        .tile_ack_idx_i    (tlm_tile_ack_idx),
        .bg_rd_row_i       (tlm_bg_rd_row),
        .bg_rd_col_i       (tlm_bg_rd_col),
        .bg_rd_data_o      (n1_bg_data),
        .tile_rd_idx_i     (tlm_tile_rd_idx),
        .tile_rd_byte_i    (tlm_tile_rd_byte),
        .tile_rd_data_o    (n1_tile_data),
        .bg_dirty_o        (n1_bg_dirty),
        .tile_dirty_o      (n1_tile_dirty),
        .p1_vis(n1_p1_vis), .p1_x(n1_p1_x), .p1_y(n1_p1_y),
        .p2_vis(n1_p2_vis), .p2_x(n1_p2_x), .p2_y(n1_p2_y),
        .ball_vis(n1_ball_vis), .ball_x_b32(n1_ball_x_b32), .ball_y_b32(n1_ball_y_b32),
        .score1(n1_s1), .score2(n1_s2), .game_state(n1_game_state),
        .role_out(n1_role), .over_result(n1_over), .frame_seq(n1_fseq),
        .frame_pulse(n1_frame_pulse)
    );

    wire        n2_p1_vis, n2_p2_vis, n2_ball_vis, n2_frame_pulse;
    wire [7:0]  n2_p1_x, n2_p2_x, n2_bg_data, n2_tile_data;
    wire [3:0]  n2_s1, n2_s2;
    wire [2:0]  n2_over;
    wire [15:0] n2_fseq;
    wire [17:0] n2_bg_dirty;
    wire [63:0] n2_tile_dirty;

    sim_ppu_snoop u_snoop2 (
        .clk(clk), .rst(rst),
        .ppu_cs(ppu2_cs), .ppu_addr(ppu2_addr), .ppu_wr(ppu2_wr),
        .ppu_wdata(ppu2_wdata), .ppu_wmask(ppu2_wmask), .status_out(status2),
        .force_bg_sync_i   (telem_src_r && (sync_bg_r || src_changed)),
        .force_tile_sync_i (telem_src_r && sync_tile_r),
        .bg_ack_valid_i    (telem_src_r && tlm_bg_ack_valid),
        .bg_ack_row_i      (tlm_bg_ack_row),
        .tile_ack_valid_i  (telem_src_r && tlm_tile_ack_valid),
        .tile_ack_idx_i    (tlm_tile_ack_idx),
        .bg_rd_row_i       (tlm_bg_rd_row),
        .bg_rd_col_i       (tlm_bg_rd_col),
        .bg_rd_data_o      (n2_bg_data),
        .tile_rd_idx_i     (tlm_tile_rd_idx),
        .tile_rd_byte_i    (tlm_tile_rd_byte),
        .tile_rd_data_o    (n2_tile_data),
        .bg_dirty_o        (n2_bg_dirty),
        .tile_dirty_o      (n2_tile_dirty),
        .p1_vis(n2_p1_vis), .p1_x(n2_p1_x), .p1_y(n2_p1_y),
        .p2_vis(n2_p2_vis), .p2_x(n2_p2_x), .p2_y(n2_p2_y),
        .ball_vis(n2_ball_vis), .ball_x_b32(n2_ball_x_b32), .ball_y_b32(n2_ball_y_b32),
        .score1(n2_s1), .score2(n2_s2), .game_state(n2_game_state),
        .role_out(n2_role), .over_result(n2_over), .frame_seq(n2_fseq),
        .frame_pulse(n2_frame_pulse)
    );

    // ------------------------------------------------------------------------
    // Contadores ligeros de bytes reales en el enlace GB Link (57600 8N1)
    // ------------------------------------------------------------------------
    wire link_1to2_valid, link_2to1_valid;
    reg [7:0] link_1to2_cnt, link_2to1_cnt;
    reg       link_seen_frame;

    link_byte_counter #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_sniff_1to2 (
        .clk(clk), .rst(rst), .uart_rx(uart_rx2), .byte_pulse_o(link_1to2_valid)
    );

    link_byte_counter #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_sniff_2to1 (
        .clk(clk), .rst(rst), .uart_rx(uart_rx1), .byte_pulse_o(link_2to1_valid)
    );

    wire sel_frame_pulse = telem_src_r ? n2_frame_pulse : n1_frame_pulse;

    always @(posedge clk) begin
        if (rst) begin
            link_1to2_cnt   <= 8'd0;
            link_2to1_cnt   <= 8'd0;
            link_seen_frame <= 1'b0;
        end else begin
            if (link_1to2_valid) begin
                link_1to2_cnt   <= link_1to2_cnt + 8'd1;
                link_seen_frame <= 1'b1;
            end
            if (link_2to1_valid) begin
                link_2to1_cnt   <= link_2to1_cnt + 8'd1;
                link_seen_frame <= 1'b1;
            end
            if (sel_frame_pulse && !link_1to2_valid && !link_2to1_valid)
                link_seen_frame <= 1'b0;
        end
    end

    // ------------------------------------------------------------------------
    // Multiplexacion de fuente de telemetria (FPGBC #1 o FPGBC #2)
    // ------------------------------------------------------------------------
    wire        s_p1_vis    = telem_src_r ? n2_p1_vis     : n1_p1_vis;
    wire [7:0]  s_p1_x      = telem_src_r ? n2_p1_x       : n1_p1_x;
    wire [7:0]  s_p1_y      = telem_src_r ? n2_p1_y       : n1_p1_y;
    wire        s_p2_vis    = telem_src_r ? n2_p2_vis     : n1_p2_vis;
    wire [7:0]  s_p2_x      = telem_src_r ? n2_p2_x       : n1_p2_x;
    wire [7:0]  s_p2_y      = telem_src_r ? n2_p2_y       : n1_p2_y;
    wire        s_ball_vis  = telem_src_r ? n2_ball_vis   : n1_ball_vis;
    wire [7:0]  s_ball_x    = telem_src_r ? n2_ball_x_b32 : n1_ball_x_b32;
    wire [7:0]  s_ball_y    = telem_src_r ? n2_ball_y_b32 : n1_ball_y_b32;
    wire [3:0]  s_s1        = telem_src_r ? n2_s1         : n1_s1;
    wire [3:0]  s_s2        = telem_src_r ? n2_s2         : n1_s2;
    wire [2:0]  s_state     = telem_src_r ? n2_game_state : n1_game_state;
    wire [1:0]  s_role      = telem_src_r ? n2_role       : n1_role;
    wire [2:0]  s_over      = telem_src_r ? n2_over       : n1_over;
    wire [15:0] s_fseq      = telem_src_r ? n2_fseq       : n1_fseq;
    wire [17:0] s_bg_dirty  = telem_src_r ? n2_bg_dirty   : n1_bg_dirty;
    wire [63:0] s_tile_dirty= telem_src_r ? n2_tile_dirty : n1_tile_dirty;
    wire [7:0]  s_bg_data   = telem_src_r ? n2_bg_data    : n1_bg_data;
    wire [7:0]  s_tile_data = telem_src_r ? n2_tile_data  : n1_tile_data;

    wire [7:0] src_flags = {
        cable_ok_r,
        auto_play_r,
        (bus_fault1 | bus_fault2),
        (link_oe1 | link_oe2),
        link_seen_frame,
        s_role,
        telem_src_r
    };

    wire [7:0] vis_flags = {
        s_over,
        (s_p2_x > 8'd144),
        (s_p1_x < 8'd8),
        s_ball_vis,
        s_p2_vis,
        s_p1_vis
    };

    localparam [7:0] DIMS_PONG_HW = 8'h8A;

    sim_uart_telemetry #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (TELEM_BAUD)
    ) u_telem (
        .clk                    (clk),
        .rst                    (rst),
        .trigger_i              (sel_frame_pulse),
        .invalidate_bg_cache_i  (sync_bg_r),
        .src_flags_i            (src_flags),
        .game_state_i           ({5'b0, s_state}),
        .vis_flags_i            (vis_flags),
        .p1_x_i                 (s_p1_x),
        .p1_y_i                 (s_p1_y),
        .p2_x_i                 (s_p2_x),
        .p2_y_i                 (s_p2_y),
        .ball_x_b32_i           (s_ball_x),
        .ball_y_b32_i           (s_ball_y),
        .dims_pack_i            (DIMS_PONG_HW),
        .scores_i               ({s_s1, s_s2}),
        .frame_seq_i            (s_fseq),
        .link_rx_cnt_i          (link_2to1_cnt),
        .link_tx_cnt_i          (link_1to2_cnt),
        .bg_dirty_i             (s_bg_dirty),
        .tile_dirty_i           (s_tile_dirty),
        .bg_rd_row_o            (tlm_bg_rd_row),
        .bg_rd_col_o            (tlm_bg_rd_col),
        .bg_rd_data_i           (s_bg_data),
        .tile_rd_idx_o          (tlm_tile_rd_idx),
        .tile_rd_byte_o         (tlm_tile_rd_byte),
        .tile_rd_data_i         (s_tile_data),
        .bg_ack_valid_o         (tlm_bg_ack_valid),
        .bg_ack_row_o           (tlm_bg_ack_row),
        .tile_ack_valid_o       (tlm_tile_ack_valid),
        .tile_ack_idx_o         (tlm_tile_ack_idx),
        .telem_uart_tx          (telem_uart_tx),
        .telem_busy_o           (telem_busy),
        .pkts_sent_o            (telem_pkts_sent)
    );

endmodule
