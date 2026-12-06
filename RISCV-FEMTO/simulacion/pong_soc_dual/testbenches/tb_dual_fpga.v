`timescale 1ns/1ps
// ============================================================================
// tb_dual_fpga.v - Simulacion end-to-end de DOS placas FPGBC conectadas por UART
//
// Instancia dos pong_soc + perip_ppu independientes con relojes asincronos:
//   - FPGA 1: 40.00 MHz (sim_p1, PLAYER_ID=1)
//   - FPGA 2: 40.02 MHz (sim_p2, PLAYER_ID=2, +0.05% deriva de reloj)
// Enlace UART real a 57600 8N1 cruzado RX<->TX con switch de cable e inyector de error:
//   1. Navegacion en ambos nodos a 1 VS 1 -> CABLE
//   2. Handshake maestro-esclavo automatico ("TU" izq/der)
//   3. Saque maestro, movimiento remoto de J2 (LINK_BOTONES -> LINK_ESTADO) y sync OAM
//   4. Corrupcion UART transitoria rechazada por checksum sin perder la partida
//   5. Pausa iniciada por esclavo y reanudada por maestro
//   6. Desconexion fisica (>120 cuadros sin datos) -> "SIN CONEXION" en ambos nodos
//   7. Retorno limpio al titulo con SELECT y exportacion de capturas PPM 160x144
// ============================================================================
module tb_dual_fpga;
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

    // Relojes independientes con deriva realista de cristal (+0.05%)
    reg clk1 = 1'b0;
    reg clk2 = 1'b0;
    always #12.500   clk1 = ~clk1; // 40.00 MHz
    always #12.49375 clk2 = ~clk2; // 40.02 MHz

    reg        clk_byte = 1'b0;
    reg        rst_byte = 1'b1;
    reg [9:0]  line_y   = 10'd0;
    reg        in_vblank = 1'b1;
    reg [7:0]  req_gx   = 8'd0;
    wire [1:0] px_color1, px_color2;

    reg        resetn = 1'b0;
    reg  [7:0] btn1_n = 8'hFF;
    reg  [7:0] btn2_n = 8'hFF;
    reg        cable_connected = 1'b1;
    reg        inject_noise    = 1'b0;

    wire uart_tx1, uart_tx2, link_oe1, link_oe2;
    wire uart_rx1 = cable_connected ? (inject_noise ? ~uart_tx2 : uart_tx2) : 1'b1;
    wire uart_rx2 = cable_connected ? uart_tx1 : 1'b1;

    wire        ppu1_cs, ppu1_rd, ppu1_wr;
    wire [11:0] ppu1_addr;
    wire [31:0] ppu1_wdata, ppu1_rdata;
    wire [3:0]  ppu1_wmask;
    wire [31:0] status1;
    wire        fault1;

    wire        ppu2_cs, ppu2_rd, ppu2_wr;
    wire [11:0] ppu2_addr;
    wire [31:0] ppu2_wdata, ppu2_rdata;
    wire [3:0]  ppu2_wmask;
    wire [31:0] status2;
    wire        fault2;

    pong_soc #(
        .CLK_HZ            (40_000_000),
        .BAUD              (57_600),
        .DEBOUNCE_CYCLES   (4),
        .TIMER_INIT_PERIOD (T_FRAME),
        .INIT_FILE_B0      ("build/sim_p1/pong_player1_b0.hex"),
        .INIT_FILE_B1      ("build/sim_p1/pong_player1_b1.hex"),
        .INIT_FILE_B2      ("build/sim_p1/pong_player1_b2.hex"),
        .INIT_FILE_B3      ("build/sim_p1/pong_player1_b3.hex")
    ) u_soc1 (
        .clk              (clk1),
        .resetn           (resetn),
        .uart_rx          (uart_rx1),
        .uart_tx          (uart_tx1),
        .link_oe          (link_oe1),
        .btn_n            (btn1_n),
        .ppu_cs           (ppu1_cs),
        .ppu_addr         (ppu1_addr),
        .ppu_rd           (ppu1_rd),
        .ppu_wr           (ppu1_wr),
        .ppu_wdata        (ppu1_wdata),
        .ppu_wmask        (ppu1_wmask),
        .ppu_rdata        (ppu1_rdata),
        .mipi_init_done_i (1'b0),
        .status_out       (status1),
        .bus_fault        (fault1)
    );

    perip_ppu u_ppu1 (
        .clk_cpu(clk1), .rst_cpu(~resetn),
        .cs(ppu1_cs), .addr(ppu1_addr), .rd(ppu1_rd), .wr(ppu1_wr),
        .d_in(ppu1_wdata), .wmask(ppu1_wmask), .d_out(ppu1_rdata),
        .clk_byte(clk_byte), .rst_byte(rst_byte),
        .line_y(line_y), .in_vblank(in_vblank), .req_gx(req_gx), .px_color(px_color1)
    );

    pong_soc #(
        .CLK_HZ            (40_000_000),
        .BAUD              (57_600),
        .DEBOUNCE_CYCLES   (4),
        .TIMER_INIT_PERIOD (T_FRAME),
        .INIT_FILE_B0      ("build/sim_p2/pong_player2_b0.hex"),
        .INIT_FILE_B1      ("build/sim_p2/pong_player2_b1.hex"),
        .INIT_FILE_B2      ("build/sim_p2/pong_player2_b2.hex"),
        .INIT_FILE_B3      ("build/sim_p2/pong_player2_b3.hex")
    ) u_soc2 (
        .clk              (clk2),
        .resetn           (resetn),
        .uart_rx          (uart_rx2),
        .uart_tx          (uart_tx2),
        .link_oe          (link_oe2),
        .btn_n            (btn2_n),
        .ppu_cs           (ppu2_cs),
        .ppu_addr         (ppu2_addr),
        .ppu_rd           (ppu2_rd),
        .ppu_wr           (ppu2_wr),
        .ppu_wdata        (ppu2_wdata),
        .ppu_wmask        (ppu2_wmask),
        .ppu_rdata        (ppu2_rdata),
        .mipi_init_done_i (1'b0),
        .status_out       (status2),
        .bus_fault        (fault2)
    );

    perip_ppu u_ppu2 (
        .clk_cpu(clk2), .rst_cpu(~resetn),
        .cs(ppu2_cs), .addr(ppu2_addr), .rd(ppu2_rd), .wr(ppu2_wr),
        .d_in(ppu2_wdata), .wmask(ppu2_wmask), .d_out(ppu2_rdata),
        .clk_byte(clk_byte), .rst_byte(rst_byte),
        .line_y(line_y), .in_vblank(in_vblank), .req_gx(req_gx), .px_color(px_color2)
    );

    always @(posedge clk1) begin
        if (resetn) begin
            if (link_oe1 !== 1'b0 || fault1 !== 1'b0)
                $fatal(1, "FAIL [tb_dual_fpga]: invariante roto en FPGA 1 (oe=%b fault=%b)", link_oe1, fault1);
        end
    end
    always @(posedge clk2) begin
        if (resetn) begin
            if (link_oe2 !== 1'b0 || fault2 !== 1'b0)
                $fatal(1, "FAIL [tb_dual_fpga]: invariante roto en FPGA 2 (oe=%b fault=%b)", link_oe2, fault2);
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

    task automatic capture_both_ppms(input reg [8*64-1:0] file1, input reg [8*64-1:0] file2);
        integer fd1, fd2, gy, gx;
        reg [7:0] r1, g1, b1, r2, g2, b2;
        begin
            fd1 = $fopen(file1, "wb");
            fd2 = $fopen(file2, "wb");
            if (fd1 == 0 || fd2 == 0) $fatal(1, "No se pudo abrir archivo PPM dual");
            $fwrite(fd1, "P6\n160 144\n255\n");
            $fwrite(fd2, "P6\n160 144\n255\n");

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
                    case (px_color1)
                        2'd0: begin r1 = 8'h0C; g1 = 8'h12; b1 = 8'h20; end
                        2'd1: begin r1 = 8'h48; g1 = 8'h70; b1 = 8'hA0; end
                        2'd2: begin r1 = 8'h70; g1 = 8'hB0; b1 = 8'hE0; end
                        2'd3: begin r1 = 8'hF8; g1 = 8'hFC; b1 = 8'hFF; end
                    endcase
                    case (px_color2)
                        2'd0: begin r2 = 8'h0C; g2 = 8'h12; b2 = 8'h20; end
                        2'd1: begin r2 = 8'h48; g2 = 8'h70; b2 = 8'hA0; end
                        2'd2: begin r2 = 8'h70; g2 = 8'hB0; b2 = 8'hE0; end
                        2'd3: begin r2 = 8'hF8; g2 = 8'hFC; b2 = 8'hFF; end
                    endcase
                    $fwrite(fd1, "%c%c%c", r1, g1, b1);
                    $fwrite(fd2, "%c%c%c", r2, g2, b2);
                end
                step_byte(500);
            end

            line_y = 10'd719; step_byte(2);
            line_y = 10'd0; in_vblank = 1'b1; step_byte(4);
            $fclose(fd1);
            $fclose(fd2);
        end
    endtask

    task automatic wait_frames_n1(input integer n);
        reg [15:0] prev_f;
        integer elapsed;
        begin
            prev_f = status1[15:0];
            elapsed = 0;
            while (elapsed < n) begin
                @(posedge clk1);
                if (status1[15:0] != prev_f) begin
                    prev_f = status1[15:0];
                    elapsed = elapsed + 1;
                end
            end
        end
    endtask

    task automatic tap_both(input [7:0] m1, input [7:0] m2, input integer hold);
        begin
            btn1_n = ~m1;
            btn2_n = ~m2;
            wait_frames_n1(hold);
            btn1_n = 8'hFF;
            btn2_n = 8'hFF;
            wait_frames_n1(3);
        end
    endtask

    function integer abs_diff(input [7:0] a, input [7:0] b);
        integer ia, ib;
        begin
            ia = a; ib = b;
            abs_diff = (ia >= ib) ? (ia - ib) : (ib - ia);
        end
    endfunction

    bit n1_is_master;
    integer tries;
    reg [7:0] p2y_before, p2y_after, m_bx, s_bx, m_p2y, s_p2y;

    initial begin
        line_y = 10'd0; in_vblank = 1'b1; req_gx = 8'd0;
        step_byte(4);
        rst_byte = 1'b0;

        #200;
        resetn = 1'b1;

        // Esperar a que FPGA 2 termine su desfase inicial PLAYER_ID=2 en hal_init()
        wait (status2[15:0] >= 16'd2 && status1[15:0] >= 16'd2);

        // 1. Navegar ambas consolas: DOWN -> START (1 VS 1) -> DOWN -> START (CABLE)
        tap_both(BTN_DOWN,  BTN_DOWN,  2);
        tap_both(BTN_START, BTN_START, 2);
        tap_both(BTN_DOWN,  BTN_DOWN,  2);
        tap_both(BTN_START, BTN_START, 2);

        // 2. Esperar negociacion Maestro/Esclavo por UART 57600
        tries = 0;
        while (tries < 30 &&
               !((u_ppu1.bg_map[6] == ch_tile("T") && u_ppu1.bg_map[7] == ch_tile("U")) ||
                 (u_ppu1.bg_map[13] == ch_tile("T") && u_ppu1.bg_map[14] == ch_tile("U")))) begin
            wait_frames_n1(1);
            tries = tries + 1;
        end
        if (tries >= 30) $fatal(1, "FAIL [tb_dual_fpga]: timeout handshake maestro-esclavo");

        wait_frames_n1(3);
        if (u_ppu1.bg_map[6] == ch_tile("T") && u_ppu2.bg_map[13] == ch_tile("T")) begin
            n1_is_master = 1'b1;
            $display("PASS handshake UART: FPGA1=MAESTRO (TU izq), FPGA2=ESCLAVO (TU der) en %0d cuadros", tries);
        end else if (u_ppu1.bg_map[13] == ch_tile("T") && u_ppu2.bg_map[6] == ch_tile("T")) begin
            n1_is_master = 1'b0;
            $display("PASS handshake UART: FPGA2=MAESTRO (TU izq), FPGA1=ESCLAVO (TU der) en %0d cuadros", tries);
        end else begin
            $fatal(1, "FAIL [tb_dual_fpga]: roles inconsistentes en HUD");
        end

        // 3. Saque del maestro y movimiento remoto de paleta del esclavo (BTN_UP)
        if (n1_is_master) tap_both(BTN_START, 8'h00, 2);
        else              tap_both(8'h00, BTN_START, 2);

        p2y_before = n1_is_master ? u_ppu1.oam_cpu[4][7:0] : u_ppu2.oam_cpu[4][7:0];
        if (n1_is_master) tap_both(8'h00, BTN_UP, 8);
        else              tap_both(BTN_UP, 8'h00, 8);

        p2y_after = n1_is_master ? u_ppu1.oam_cpu[4][7:0] : u_ppu2.oam_cpu[4][7:0];
        if (p2y_after >= p2y_before)
            $fatal(1, "FAIL [tb_dual_fpga]: paleta J2 en maestro no subio via LINK_BOTONES (%0d -> %0d)", p2y_before, p2y_after);

        // Verificar coherencia Maestro <-> Esclavo en paletas y bola
        wait_frames_n1(8);
        m_bx  = n1_is_master ? u_ppu1.oam_cpu[8][15:8] : u_ppu2.oam_cpu[8][15:8];
        s_bx  = n1_is_master ? u_ppu2.oam_cpu[8][15:8] : u_ppu1.oam_cpu[8][15:8];
        m_p2y = n1_is_master ? u_ppu1.oam_cpu[4][7:0]  : u_ppu2.oam_cpu[4][7:0];
        s_p2y = n1_is_master ? u_ppu2.oam_cpu[4][7:0]  : u_ppu1.oam_cpu[4][7:0];
        if (abs_diff(m_p2y, s_p2y) > 4 || abs_diff(m_bx, s_bx) > 8)
            $fatal(1, "FAIL [tb_dual_fpga]: desincronizacion M/S: p2y=%0d/%0d bx=%0d/%0d", m_p2y, s_p2y, m_bx, s_bx);

        if (n1_is_master)
            capture_both_ppms("simulation/results/pong_2p_master_160x144.ppm",
                              "simulation/results/pong_2p_slave_160x144.ppm");
        else
            capture_both_ppms("simulation/results/pong_2p_slave_160x144.ppm",
                              "simulation/results/pong_2p_master_160x144.ppm");

        $display("PASS sync OAM 1vs1: p2y=%0d/%0d bx=%0d/%0d (capturas PPM generadas)", m_p2y, s_p2y, m_bx, s_bx);

        // 4. Inyeccion de corrupcion UART transitoria (~1 paquete corrupto) -> recuperacion por checksum
        inject_noise = 1'b1;
        #300_000;
        inject_noise = 1'b0;
        wait_frames_n1(12);
        if (u_ppu1.bg_map[6 * 32 + 4] == ch_tile("S") || u_ppu2.bg_map[6 * 32 + 4] == ch_tile("S"))
            $fatal(1, "FAIL [tb_dual_fpga]: error transitorio rompio la partida injustificadamente");

        // 5. Pausa iniciada por Esclavo -> visible en ambos; Reanudar por Maestro -> limpio en ambos
        if (n1_is_master) tap_both(8'h00, BTN_START, 2);
        else              tap_both(BTN_START, 8'h00, 2);
        wait_frames_n1(4);
        if (u_ppu1.bg_map[8 * 32 + 8] !== ch_tile("P") || u_ppu2.bg_map[8 * 32 + 8] !== ch_tile("P"))
            $fatal(1, "FAIL [tb_dual_fpga]: PAUSA iniciada por esclavo no se reflejo en ambos nodos");

        if (n1_is_master) tap_both(BTN_START, 8'h00, 2);
        else              tap_both(8'h00, BTN_START, 2);
        wait_frames_n1(4);
        if (u_ppu1.bg_map[8 * 32 + 8] !== TILE_EMPTY || u_ppu2.bg_map[8 * 32 + 8] !== TILE_EMPTY)
            $fatal(1, "FAIL [tb_dual_fpga]: reanudacion del maestro no limpio PAUSA en ambos");

        // 6. Desconexion fisica de cable (>125 cuadros) -> "SIN CONEXION" en ambos nodos
        cable_connected = 1'b0;
        wait_frames_n1(135);
        if (u_ppu1.bg_map[6 * 32 + 4] !== ch_tile("S") || u_ppu1.bg_map[6 * 32 + 5] !== ch_tile("I") ||
            u_ppu2.bg_map[6 * 32 + 4] !== ch_tile("S") || u_ppu2.bg_map[6 * 32 + 5] !== ch_tile("I"))
            $fatal(1, "FAIL [tb_dual_fpga]: desconexion >120 cuadros no activo SIN CONEXION en ambos");

        capture_both_ppms("simulation/results/pong_2p_lost_p1_160x144.ppm",
                          "simulation/results/pong_2p_lost_p2_160x144.ppm");

        // 7. Retorno limpio al titulo con SELECT en ambos nodos
        tap_both(BTN_SELECT, BTN_SELECT, 2);
        if (u_ppu1.bg_map[2 * 32 + 6] !== ch_tile("P") || u_ppu2.bg_map[2 * 32 + 6] !== ch_tile("P"))
            $fatal(1, "FAIL [tb_dual_fpga]: SELECT no regreso al titulo tras SIN CONEXION");

        $display("PASS [tb_dual_fpga]: Juego completo dual-FPGA UART 57600 (handshake, sync, checksum, pausa, SIN CONEXION)");
        $finish;
    end

    initial begin
        #1_200_000_000;
        $fatal(1, "FAIL [tb_dual_fpga]: Timeout excedido");
    end
endmodule
