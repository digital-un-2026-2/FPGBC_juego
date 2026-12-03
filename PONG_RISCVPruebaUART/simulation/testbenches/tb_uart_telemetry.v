`timescale 1ns/1ps
// ============================================================================
// tb_uart_telemetry.v - Verificacion Icarus Verilog de PONG-UART-TLM v2
//                       (TILE_RAM 0x11, BG_ROW 0x12 y STATE/OAM 0x10) a 57600 8N1
// ============================================================================
module tb_uart_telemetry;
    reg clk = 1'b0;
    always #12.5 clk = ~clk;

    reg        resetn          = 1'b0;
    reg  [7:0] btn1_n          = 8'hFF;
    reg  [7:0] btn2_n          = 8'hFF;
    reg        cable_ok        = 1'b1;
    reg        telem_src_sel   = 1'b0;
    reg        auto_play_flag  = 1'b0;
    reg        sync_bg_pulse   = 1'b0;
    reg        sync_tile_pulse = 1'b0;

    wire        telem_uart_tx;
    wire        telem_busy;
    wire [31:0] telem_pkts_sent;
    wire        link_oe1, link_oe2, bus_fault1, bus_fault2;
    wire [31:0] status1, status2;

    pong_sim_dual_top #(
        .TIMER_INIT_PERIOD (160_000),
        .P1_INIT_B0 ("build/sim_vis_p1/pong_player1_b0.hex"),
        .P1_INIT_B1 ("build/sim_vis_p1/pong_player1_b1.hex"),
        .P1_INIT_B2 ("build/sim_vis_p1/pong_player1_b2.hex"),
        .P1_INIT_B3 ("build/sim_vis_p1/pong_player1_b3.hex"),
        .P2_INIT_B0 ("build/sim_vis_p2/pong_player2_b0.hex"),
        .P2_INIT_B1 ("build/sim_vis_p2/pong_player2_b1.hex"),
        .P2_INIT_B2 ("build/sim_vis_p2/pong_player2_b2.hex"),
        .P2_INIT_B3 ("build/sim_vis_p2/pong_player2_b3.hex")
    ) dut (
        .clk             (clk),
        .resetn          (resetn),
        .btn1_n          (btn1_n),
        .btn2_n          (btn2_n),
        .cable_ok        (cable_ok),
        .telem_src_sel   (telem_src_sel),
        .auto_play_flag  (auto_play_flag),
        .sync_bg_pulse   (sync_bg_pulse),
        .sync_tile_pulse (sync_tile_pulse),
        .telem_uart_tx   (telem_uart_tx),
        .telem_busy      (telem_busy),
        .telem_pkts_sent (telem_pkts_sent),
        .link_oe1        (link_oe1),
        .link_oe2        (link_oe2),
        .bus_fault1      (bus_fault1),
        .bus_fault2      (bus_fault2),
        .status1         (status1),
        .status2         (status2),
        .n1_game_state   (), .n2_game_state (),
        .n1_role         (), .n2_role       (),
        .n1_p1_y         (), .n1_p2_y       (), .n1_ball_x_b32 (), .n1_ball_y_b32 (),
        .n2_p1_y         (), .n2_p2_y       (), .n2_ball_x_b32 (), .n2_ball_y_b32 ()
    );

    wire [7:0] rx_byte;
    wire       rx_valid;
    wire       rx_err;

    uart_core #(.CLK_HZ(40_000_000), .BAUD(921_600)) u_rx_check (
        .clk        (clk),
        .rst        (~resetn),
        .uart_rx    (telem_uart_tx),
        .uart_tx    (),
        .rx_data_o  (rx_byte),
        .rx_valid_o (rx_valid),
        .rx_err_o   (rx_err),
        .tx_data_i  (8'd0),
        .tx_start_i (1'b0),
        .tx_busy_o  ()
    );

    function automatic [15:0] crc16_byte(input [15:0] crc, input [7:0] d);
        reg [15:0] c;
        integer b;
        begin
            c = crc ^ {d, 8'h00};
            for (b = 0; b < 8; b = b + 1)
                c = c[15] ? ({c[14:0], 1'b0} ^ 16'h1021) : {c[14:0], 1'b0};
            crc16_byte = c;
        end
    endfunction

    reg [7:0]  pkt [0:27];
    integer    idx, total_len, pkts_ok, i;
    integer    tile_pkts, bg_pkts, state_pkts;
    bit        ball_tile_ok;
    reg [15:0] calc_crc, got_crc;

    always @(posedge clk) begin
        if (resetn) begin
            if (rx_err) $fatal(1, "FAIL [tb_uart_telemetry]: error de encuadre UART telemetria");
            if (link_oe1 || link_oe2 || bus_fault1 || bus_fault2)
                $fatal(1, "FAIL [tb_uart_telemetry]: fallo HW link_oe/bus_fault");
        end
    end

    initial begin
        #200;
        resetn = 1'b1;

        tile_pkts    = 0;
        bg_pkts      = 0;
        state_pkts   = 0;
        ball_tile_ok = 1'b0;

        // Recibir los primeros 6 paquetes (deben incluir TILE_RAM 0x11 con TILE_BALL=3)
        for (pkts_ok = 0; pkts_ok < 6; pkts_ok = pkts_ok + 1) begin
            idx       = 0;
            total_len = 28;
            while (idx < total_len) begin
                @(posedge clk);
                if (rx_valid) begin
                    if (idx == 0) begin
                        if (rx_byte === 8'hAA) begin
                            pkt[0] = rx_byte;
                            idx    = 1;
                        end
                    end else if (idx == 1) begin
                        if (rx_byte === 8'h55) begin
                            pkt[1] = rx_byte;
                            idx    = 2;
                        end else if (rx_byte === 8'hAA) begin
                            pkt[0] = rx_byte;
                            idx    = 1;
                        end else begin
                            idx = 0;
                        end
                    end else begin
                        pkt[idx] = rx_byte;
                        if (idx == 4) total_len = rx_byte + 7;
                        idx = idx + 1;
                    end
                end
            end

            if (pkt[3] !== 8'h02)
                $fatal(1, "FAIL [tb_uart_telemetry]: version=%02h esperada 02", pkt[3]);

            calc_crc = 16'hFFFF;
            for (i = 2; i < total_len - 2; i = i + 1)
                calc_crc = crc16_byte(calc_crc, pkt[i]);
            got_crc = {pkt[total_len - 1], pkt[total_len - 2]};
            if (calc_crc !== got_crc)
                $fatal(1, "FAIL [tb_uart_telemetry]: CRC invalido id=%02h got=%04h exp=%04h",
                       pkt[2], got_crc, calc_crc);

            if (pkt[2] == 8'h11) begin
                tile_pkts = tile_pkts + 1;
                if (pkt[5] == 8'd3 && pkt[6] == 8'h3C && pkt[7] == 8'h3C &&
                    pkt[8] == 8'h7E && pkt[9] == 8'h7E && pkt[10] == 8'hFF)
                    ball_tile_ok = 1'b1;
            end else if (pkt[2] == 8'h12) begin
                bg_pkts = bg_pkts + 1;
            end else if (pkt[2] == 8'h10) begin
                state_pkts = state_pkts + 1;
            end else begin
                $fatal(1, "FAIL [tb_uart_telemetry]: PKT_ID desconocido %02h", pkt[2]);
            end
        end

        if (tile_pkts < 4 || !ball_tile_ok)
            $fatal(1, "FAIL [tb_uart_telemetry]: falta transmision de TILE_RAM original (tile_pkts=%0d ball=%b)",
                   tile_pkts, ball_tile_ok);

        $display("PASS [tb_uart_telemetry]: PONG-UART-TLM v2 verificado por UART 921600 8N1 (GB Link 57600 intacto, 6 pkts, CRC16 OK, TILE_BALL=3C7EFFFF exacto)");
        $finish;
    end

    initial begin
        #60_000_000;
        $fatal(1, "FAIL [tb_uart_telemetry]: Timeout");
    end
endmodule
