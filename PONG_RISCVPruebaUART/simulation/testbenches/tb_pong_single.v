`timescale 1ns/1ps
// ============================================================================
// tb_pong_single.v - Simulacion de jugabilidad completa 1 Jugador (CONTRA IA)
//
// Verifica sobre el firmware real compilado (sim_p1):
//   1. Pantalla de titulo ("P O N G") y bola demo en OAM
//   2. Navegacion por menu: CONTRA IA -> NORMAL -> SAQUE
//   3. Movimiento real de paleta J1 (BTN_UP / BTN_DOWN debounced)
//   4. Saque y movimiento de bola en ST_PLAY + captura PPM 160x144
//   5. Pausa ("PAUSA" en BG_MAP) + captura PPM 160x144 + reanudacion
//   6. Retorno limpio al titulo con SELECT
// ============================================================================
module tb_pong_single;
    localparam integer T_FRAME = 110_000;
    localparam [7:0] BTN_UP     = 8'h01,
                     BTN_DOWN   = 8'h02,
                     BTN_START  = 8'h40,
                     BTN_SELECT = 8'h80;
    localparam [7:0] TILE_EMPTY = 8'd0,
                     TILE_A     = 8'd15;

    function automatic [7:0] ch_tile(input [7:0] c);
        ch_tile = TILE_A + (c - 8'd65);
    endfunction

    reg clk = 1'b0;
    always #12.5 clk = ~clk;

    reg        clk_byte = 1'b0;
    reg        rst_byte = 1'b1;
    reg [9:0]  line_y   = 10'd0;
    reg        in_vblank = 1'b1;
    reg [7:0]  req_gx   = 8'd0;
    wire [1:0] px_color;

    reg        resetn = 1'b0;
    reg  [7:0] btn_n  = 8'hFF;
    wire       uart_tx;
    wire       link_oe;
    wire       ppu_cs, ppu_rd, ppu_wr;
    wire [11:0] ppu_addr;
    wire [31:0] ppu_wdata, ppu_rdata;
    wire [3:0]  ppu_wmask;
    wire [31:0] status_out;
    wire        bus_fault;

    pong_soc #(
        .CLK_HZ            (40_000_000),
        .BAUD              (57_600),
        .DEBOUNCE_CYCLES   (4),
        .TIMER_INIT_PERIOD (T_FRAME),
        .INIT_FILE_B0      ("build/sim_p1/pong_player1_b0.hex"),
        .INIT_FILE_B1      ("build/sim_p1/pong_player1_b1.hex"),
        .INIT_FILE_B2      ("build/sim_p1/pong_player1_b2.hex"),
        .INIT_FILE_B3      ("build/sim_p1/pong_player1_b3.hex")
    ) u_soc (
        .clk              (clk),
        .resetn           (resetn),
        .uart_rx          (1'b1),
        .uart_tx          (uart_tx),
        .link_oe          (link_oe),
        .btn_n            (btn_n),
        .ppu_cs           (ppu_cs),
        .ppu_addr         (ppu_addr),
        .ppu_rd           (ppu_rd),
        .ppu_wr           (ppu_wr),
        .ppu_wdata        (ppu_wdata),
        .ppu_wmask        (ppu_wmask),
        .ppu_rdata        (ppu_rdata),
        .mipi_init_done_i (1'b0),
        .status_out       (status_out),
        .bus_fault        (bus_fault)
    );

    perip_ppu u_ppu (
        .clk_cpu   (clk),
        .rst_cpu   (~resetn),
        .cs        (ppu_cs),
        .addr      (ppu_addr),
        .rd        (ppu_rd),
        .wr        (ppu_wr),
        .d_in      (ppu_wdata),
        .wmask     (ppu_wmask),
        .d_out     (ppu_rdata),
        .clk_byte  (clk_byte),
        .rst_byte  (rst_byte),
        .line_y    (line_y),
        .in_vblank (in_vblank),
        .req_gx    (req_gx),
        .px_color  (px_color)
    );

    always @(posedge clk) begin
        if (resetn) begin
            if (link_oe !== 1'b0) $fatal(1, "FAIL [tb_pong_single]: link_oe activo");
            if (bus_fault !== 1'b0) $fatal(1, "FAIL [tb_pong_single]: bus_fault activo");
        end
    end

    task automatic step_byte(input integer n);
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin
                #9 clk_byte = 1'b1;
                #9 clk_byte = 1'b0;
            end
        end
    endtask

    task automatic capture_ppu_ppm(input reg [8*64-1:0] filename);
        integer fd, gy, gx;
        reg [7:0] r, g, b;
        begin
            fd = $fopen(filename, "wb");
            if (fd == 0) $fatal(1, "No se pudo abrir archivo PPM");
            $fwrite(fd, "P6\n160 144\n255\n");

            line_y = 10'd70; in_vblank = 1'b1; req_gx = 8'd0;
            step_byte(4);
            line_y = 10'd71; in_vblank = 1'b0;
            step_byte(650);

            for (gy = 0; gy < 144; gy = gy + 1) begin
                line_y = 10'd72 + gy * 4;
                step_byte(3);
                for (gx = 0; gx < 160; gx = gx + 1) begin
                    req_gx = gx[7:0];
                    step_byte(1);
                    case (px_color)
                        2'd0: begin r = 8'h0C; g = 8'h12; b = 8'h20; end
                        2'd1: begin r = 8'h48; g = 8'h70; b = 8'hA0; end
                        2'd2: begin r = 8'h70; g = 8'hB0; b = 8'hE0; end
                        2'd3: begin r = 8'hF8; g = 8'hFC; b = 8'hFF; end
                    endcase
                    $fwrite(fd, "%c%c%c", r, g, b);
                end
                step_byte(500);
            end

            line_y = 10'd719; step_byte(2);
            line_y = 10'd0; in_vblank = 1'b1; step_byte(4);
            $fclose(fd);
        end
    endtask

    task automatic wait_frames(input integer n);
        reg [15:0] start_f;
        integer elapsed;
        begin
            start_f = status_out[15:0];
            elapsed = 0;
            while (elapsed < n) begin
                @(posedge clk);
                if (status_out[15:0] != start_f) begin
                    start_f = status_out[15:0];
                    elapsed = elapsed + 1;
                end
            end
        end
    endtask

    task automatic tap_button(input [7:0] mask, input integer hold_frames);
        begin
            btn_n = ~mask;
            wait_frames(hold_frames);
            btn_n = 8'hFF;
            wait_frames(2);
        end
    endtask

    reg [7:0] demo_x0, demo_x1;
    reg [7:0] p1_y0, p1_y1, p1_y2;
    reg [7:0] ball_x0, ball_x1;

    initial begin
        line_y = 10'd0; in_vblank = 1'b1; req_gx = 8'd0;
        step_byte(4);
        rst_byte = 1'b0;

        #200;
        resetn = 1'b1;

        // 1. Esperar pantalla de titulo y verificar "P O N G" + bola demo
        wait (status_out[15:0] >= 16'd2);
        if (u_ppu.bg_map[2 * 32 + 6] !== ch_tile("P") ||
            u_ppu.bg_map[2 * 32 + 8] !== ch_tile("O") ||
            u_ppu.bg_map[2 * 32 + 10] !== ch_tile("N") ||
            u_ppu.bg_map[2 * 32 + 12] !== ch_tile("G"))
            $fatal(1, "FAIL [tb_pong_single]: falta rotulo P O N G en titulo");

        demo_x0 = u_ppu.oam_cpu[8][15:8];
        wait_frames(4);
        demo_x1 = u_ppu.oam_cpu[8][15:8];
        if (demo_x1 == demo_x0 || u_ppu.oam_cpu[8][31] !== 1'b1)
            $fatal(1, "FAIL [tb_pong_single]: bola demo no se mueve (%0d -> %0d)", demo_x0, demo_x1);

        // 2. CONTRA IA -> NORMAL -> SAQUE
        tap_button(BTN_START, 2); // PAG_MODO -> PAG_IA
        if (u_ppu.bg_map[6 * 32 + 5] !== ch_tile("C"))
            $fatal(1, "FAIL [tb_pong_single]: no entro a menu CONTRA LA IA");
        tap_button(BTN_START, 2); // PAG_IA -> ST_SERVE
        if (u_ppu.oam_cpu[0][31] !== 1'b1 || u_ppu.oam_cpu[4][31] !== 1'b1)
            $fatal(1, "FAIL [tb_pong_single]: paletas no visibles en SAQUE");

        // 3. Mover paleta J1 arriba y luego abajo
        p1_y0 = u_ppu.oam_cpu[0][7:0];
        tap_button(BTN_UP, 6);
        p1_y1 = u_ppu.oam_cpu[0][7:0];
        if (p1_y1 >= p1_y0)
            $fatal(1, "FAIL [tb_pong_single]: paleta J1 no subio (%0d -> %0d)", p1_y0, p1_y1);

        tap_button(BTN_DOWN, 6);
        p1_y2 = u_ppu.oam_cpu[0][7:0];
        if (p1_y2 <= p1_y1)
            $fatal(1, "FAIL [tb_pong_single]: paleta J1 no bajo (%0d -> %0d)", p1_y1, p1_y2);

        // 4. Sacar y verificar desplazamiento activo de bola
        tap_button(BTN_START, 2);
        ball_x0 = u_ppu.oam_cpu[8][15:8];
        wait_frames(18);
        ball_x1 = u_ppu.oam_cpu[8][15:8];
        if (ball_x1 == ball_x0)
            $fatal(1, "FAIL [tb_pong_single]: la bola no avanzo tras el saque");
        capture_ppu_ppm("simulation/results/pong_1p_play_160x144.ppm");

        // 5. Pausa y verificacion en BG_MAP + PPM
        tap_button(BTN_START, 2);
        if (u_ppu.bg_map[8 * 32 + 8] !== ch_tile("P") ||
            u_ppu.bg_map[8 * 32 + 9] !== ch_tile("A") ||
            u_ppu.bg_map[8 * 32 + 12] !== ch_tile("A"))
            $fatal(1, "FAIL [tb_pong_single]: falta rotulo PAUSA");
        capture_ppu_ppm("simulation/results/pong_1p_pause_160x144.ppm");

        // 6. Reanudar -> Pausar -> SELECT volver a titulo
        tap_button(BTN_START, 2);
        if (u_ppu.bg_map[8 * 32 + 8] !== TILE_EMPTY)
            $fatal(1, "FAIL [tb_pong_single]: PAUSA no se limpio al reanudar");

        tap_button(BTN_START, 2);
        tap_button(BTN_SELECT, 2);
        if (u_ppu.bg_map[2 * 32 + 6] !== ch_tile("P"))
            $fatal(1, "FAIL [tb_pong_single]: SELECT no regreso al titulo");

        $display("PASS [tb_pong_single]: 1P IA completo (titulo, menu, paletas, juego, pausa, PPMs)");
        $finish;
    end

    initial begin
        #600_000_000;
        $fatal(1, "FAIL [tb_pong_single]: Timeout excedido");
    end
endmodule
