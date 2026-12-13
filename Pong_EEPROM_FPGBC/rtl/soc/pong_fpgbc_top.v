`timescale 1ns/1ps
// ============================================================================
// pong_fpgbc_top.v - Top fisico integrado de PONG_RISCV para Funnyplaying FPGBC
//
// Integra en un unico top Verilog puro (GW2AR-LV18EQ144PC8/I7):
//   - pong_soc        : CPU FemtoRV32 (RV32I+Zicsr), BSRAM 32 KiB, UART 57600,
//                       botones antirrebote, timer 60 Hz y link_oe=0 (40 MHz)
//   - perip_ppu       : PPU 160x144 dual-clock 40 MHz <-> 55 MHz (2 DPX9B)
//   - ppu_mipi_adapter: Escalado entero 4x4 centrado a 720x720 RGB888
//   - Controlador MIPI DSI de FPGBC_pantalla-main reutilizado intacto:
//     board_control, phy_supervisor, panel_startup, init_sequencer, mipi_tx, phy
// ============================================================================
module pong_fpgbc_top #(
    parameter integer PANEL_INITIAL_TICKS = 15_474_682,
    parameter integer PANEL_FINAL_TICKS   = 5_500_000,
    parameter integer INIT_CLK_BYTE_HZ    = 55_000_000,
    parameter integer CLK_HZ              = 40_000_000,
    parameter integer BAUD                = 57_600,
    parameter integer DEBOUNCE_CYCLES     = 400_000,
    parameter integer TIMER_INIT_PERIOD   = 666_666,
    parameter         INIT_FILE_B0        = "",
    parameter         INIT_FILE_B1        = "",
    parameter         INIT_FILE_B2        = "",
    parameter         INIT_FILE_B3        = ""
) (
    input  wire        clk40,
    input  wire        global_rst_n,

    // Puerto GB Link (UART 57600 8N1, sin contencion en SC)
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire        link_oe,

    // Botones FPGBC activos en bajo: {SELECT,START,B,A,RIGHT,LEFT,DOWN,UP}
    input  wire [7:0]  btn_n,

    // EEPROM ST24C04 I2C (open-drain, Pin 23 = SDA, Pin 24 = SCL, LVCMOS33 PULL_MODE=UP)
    inout  wire        i2c_sda,
    inout  wire        i2c_scl,

    // Control LCD y backlight
    output wire        panel_ctrl_out,
    output wire        backlight_en,
    output wire        backlight_pwm,

    // Interfaz fisica MIPI DSI 2-lane (Banco 0 LP CMOS12 + Banco 1 HS LVDS25)
    output wire        LP_D0_P,
    output wire        LP_D0_N,
    output wire        LP_D1_P,
    output wire        LP_D1_N,
    output wire        LP_CLK_P,
    output wire        LP_CLK_N,
    output wire        HS_D0_P,
    output wire        HS_D0_N,
    output wire        HS_D1_P,
    output wire        HS_D1_N,
    output wire        HS_CLK_P,
    output wire        HS_CLK_N
);

    // ------------------------------------------------------------------------
    // Buffers de entrada y salida de control fisico (compatibles con Gowin)
    // ------------------------------------------------------------------------
    wire clk_ref;
    wire button_rst_n;
    wire panel_ctrl;
    wire bl_en;
    wire bl_pwm;

    IBUF clk40_buf      (.I(clk40),        .O(clk_ref));
    IBUF reset_buf      (.I(global_rst_n), .O(button_rst_n));
    OBUF panel_ctrl_buf (.I(panel_ctrl),   .O(panel_ctrl_out));
    OBUF en_buf         (.I(bl_en),        .O(backlight_en));
    OBUF pwm_buf        (.I(bl_pwm),       .O(backlight_pwm));

    // ------------------------------------------------------------------------
    // Subsistema MIPI DSI intacto (control, supervisor, startup, init, tx, phy)
    // ------------------------------------------------------------------------
    wire        clk_byte;
    wire        lock_raw;
    wire        reset_pll;
    wire        rst_sup;
    wire        rst_byte;
    wire        iso;
    wire        init_done;
    wire        prepare_clk;
    wire        lp_driven;
    wire        pre_lp_active;
    wire [5:0]  pre_lp_pn;
    wire        init_enable;
    wire        seq_req;
    wire        tx_ready;
    wire        init_req;
    wire        init_ready;
    wire        init_next;
    wire        init_last;
    wire        init_done_tx;
    wire [7:0]  init_byte;
    wire        vid_req;
    wire        vid_line_rdy;
    wire        vid_rd;
    wire [15:0] vid_word;
    wire        ready;
    wire        lock;
    wire        hs_req;
    wire        clk_req;
    wire [1:0]  lp_p;
    wire [1:0]  lp_n;
    wire [7:0]  hs_byte0;
    wire [7:0]  hs_byte1;

    wire startup_cut = rst_byte | iso;
    assign init_req   = seq_req & init_enable;
    assign init_ready = tx_ready & init_enable;

    board_control u_board_ctrl (
        .CLK_REF      (clk_ref),
        .CLK_BYTE     (clk_byte),
        .GLOBAL_RST_N (button_rst_n),
        .RST_BYTE     (rst_byte),
        .ISO          (iso),
        .INIT_DONE    (init_done),
        .RST_SUP      (rst_sup),
        .BL_EN        (bl_en),
        .BL_PWM       (bl_pwm)
    );

    phy_supervisor u_phy_sup (
        .CLK_REF  (clk_ref),
        .CLK_BYTE (clk_byte),
        .LOCK_RAW (lock_raw),
        .RST_SUP  (rst_sup),
        .RST_LINK (1'b0),
        .RESET    (reset_pll),
        .RST_BYTE (rst_byte)
    );

    panel_startup #(
        .INITIAL_TICKS (PANEL_INITIAL_TICKS),
        .FINAL_TICKS   (PANEL_FINAL_TICKS)
    ) u_panel_startup (
        .CLK_REF       (clk_ref),
        .CLK_BYTE      (clk_byte),
        .CUT           (startup_cut),
        .LP_DRIVEN     (lp_driven),
        .READY         (ready),
        .LOCK          (lock),
        .PRE_LP_ACTIVE (pre_lp_active),
        .PRE_LP_PN     (pre_lp_pn),
        .INIT_ENABLE   (init_enable),
        .PANEL_CTRL    (panel_ctrl)
    );

    init_sequencer #(
        .CLK_BYTE_HZ (INIT_CLK_BYTE_HZ)
    ) u_init_seq (
        .CLK_BYTE     (clk_byte),
        .RST_BYTE     (rst_byte),
        .INIT_READY   (init_ready),
        .INIT_NEXT    (init_next),
        .INIT_DONE_TX (init_done_tx),
        .INIT_REQ     (seq_req),
        .INIT_BYTE    (init_byte),
        .INIT_LAST    (init_last),
        .INIT_DONE    (init_done),
        .PREPARE_CLK  (prepare_clk)
    );

    mipi_tx u_mipi_tx (
        .CLK_BYTE     (clk_byte),
        .RST_BYTE     (rst_byte),
        .INIT_REQ     (init_req),
        .INIT_BYTE    (init_byte),
        .INIT_LAST    (init_last),
        .INIT_READY   (tx_ready),
        .INIT_NEXT    (init_next),
        .INIT_DONE_TX (init_done_tx),
        .VID_REQ      (vid_req),
        .VID_LINE_RDY (vid_line_rdy),
        .VID_WORD     (vid_word),
        .VID_RD       (vid_rd),
        .READY        (ready),
        .LOCK         (lock),
        .HS_REQ       (hs_req),
        .CLK_REQ      (clk_req),
        .LP_P         (lp_p),
        .LP_N         (lp_n),
        .HS_BYTE0     (hs_byte0),
        .HS_BYTE1     (hs_byte1)
    );

    phy u_phy (
        .CLK_REF       (clk_ref),
        .RESET         (reset_pll),
        .RST_BYTE      (rst_byte),
        .HS_REQ        (hs_req),
        .CLK_REQ       (clk_req),
        .PREPARE_CLK   (prepare_clk),
        .LP_P          (lp_p),
        .LP_N          (lp_n),
        .HS_BYTE0      (hs_byte0),
        .HS_BYTE1      (hs_byte1),
        .CLK_BYTE      (clk_byte),
        .LOCK          (lock),
        .READY         (ready),
        .LP_D0_P       (LP_D0_P),
        .LP_D0_N       (LP_D0_N),
        .LP_D1_P       (LP_D1_P),
        .LP_D1_N       (LP_D1_N),
        .LP_CLK_P      (LP_CLK_P),
        .LP_CLK_N      (LP_CLK_N),
        .HS_D0_P       (HS_D0_P),
        .HS_D0_N       (HS_D0_N),
        .HS_D1_P       (HS_D1_P),
        .HS_D1_N       (HS_D1_N),
        .HS_CLK_P      (HS_CLK_P),
        .HS_CLK_N      (HS_CLK_N),
        .LOCK_RAW      (lock_raw),
        .ISO           (iso),
        .PRE_LP_ACTIVE (pre_lp_active),
        .PRE_LP_PN     (pre_lp_pn),
        .LP_DRIVEN     (lp_driven)
    );

    // ------------------------------------------------------------------------
    // PPU Pong (160x144) + Adaptador MIPI (720x720 con escalado 4x4 centrado)
    // ------------------------------------------------------------------------
    wire [9:0]  ppu_line_y;
    wire        ppu_in_vblank;
    wire [7:0]  ppu_req_gx;
    wire [1:0]  ppu_px_color;

    wire        ppu_cs;
    wire [11:0] ppu_addr;
    wire        ppu_rd;
    wire        ppu_wr;
    wire [31:0] ppu_wdata;
    wire [3:0]  ppu_wmask;
    wire [31:0] ppu_rdata;

    ppu_mipi_adapter u_ppu_adapter (
        .CLK_BYTE     (clk_byte),
        .RST_BYTE     (rst_byte),
        .INIT_DONE    (init_done),
        .VID_RD       (vid_rd),
        .VID_REQ      (vid_req),
        .VID_LINE_RDY (vid_line_rdy),
        .VID_WORD     (vid_word),
        .line_y       (ppu_line_y),
        .in_vblank    (ppu_in_vblank),
        .req_gx       (ppu_req_gx),
        .px_color     (ppu_px_color)
    );

    perip_ppu u_ppu (
        .clk_cpu   (clk_ref),
        .rst_cpu   (rst_sup),
        .cs        (ppu_cs),
        .addr      (ppu_addr),
        .rd        (ppu_rd),
        .wr        (ppu_wr),
        .d_in      (ppu_wdata),
        .wmask     (ppu_wmask),
        .d_out     (ppu_rdata),
        .clk_byte  (clk_byte),
        .rst_byte  (rst_byte),
        .line_y    (ppu_line_y),
        .in_vblank (ppu_in_vblank),
        .req_gx    (ppu_req_gx),
        .px_color  (ppu_px_color)
    );

    // ------------------------------------------------------------------------
    // SoC RV32I standalone (FemtoRV32 + BSRAM 32 KiB + UART + Botones + Timer + I2C)
    // ------------------------------------------------------------------------
    wire [31:0] soc_status_out;
    wire        soc_bus_fault;

    pong_soc #(
        .CLK_HZ            (CLK_HZ),
        .BAUD              (BAUD),
        .DEBOUNCE_CYCLES   (DEBOUNCE_CYCLES),
        .TIMER_INIT_PERIOD (TIMER_INIT_PERIOD),
        .INIT_FILE_B0      (INIT_FILE_B0),
        .INIT_FILE_B1      (INIT_FILE_B1),
        .INIT_FILE_B2      (INIT_FILE_B2),
        .INIT_FILE_B3      (INIT_FILE_B3)
    ) u_soc (
        .clk              (clk_ref),
        .resetn           (~rst_sup),
        .uart_rx          (uart_rx),
        .uart_tx          (uart_tx),
        .link_oe          (link_oe),
        .btn_n            (btn_n),
        .i2c_sda          (i2c_sda),
        .i2c_scl          (i2c_scl),
        .ppu_cs           (ppu_cs),
        .ppu_addr         (ppu_addr),
        .ppu_rd           (ppu_rd),
        .ppu_wr           (ppu_wr),
        .ppu_wdata        (ppu_wdata),
        .ppu_wmask        (ppu_wmask),
        .ppu_rdata        (ppu_rdata),
        .mipi_init_done_i (init_done),
        .status_out       (soc_status_out),
        .bus_fault        (soc_bus_fault)
    );

endmodule
