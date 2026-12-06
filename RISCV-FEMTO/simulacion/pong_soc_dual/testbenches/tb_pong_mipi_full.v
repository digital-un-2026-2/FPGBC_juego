`timescale 1ns / 1fs
// ============================================================================
// tb_pong_mipi_full.v - Simulacion end-to-end del sistema completo FPGBC:
//   Firmware Pong RV32I + PPU 160x144 + Adaptador 720x720 + Controlador MIPI DSI
//   Decodifica exclusivamente desde los pines fisicos LP/HS del top:
//     - Aislamiento inicial y secuencia prearranque (panel_ctrl_out = 200 us)
//     - 18 paquetes LPDT (204 bytes DSI comparados bit a bit contra init_mem.hex)
//     - Activacion posterior del backlight (EN=1, PWM=0)
//     - 1 cuadro completo de 743 lineas HS (VSS + 7 HSS + 720 RGB + 15 VFP)
//     - Verificacion de CRC16 MIPI DSI en las 720 lineas RGB
//     - Exportacion de imagen RGB888 720x720 a pong_title_mipi_720x720.ppm
// ============================================================================
module tb_pong_mipi_full;
    localparam integer PACKETS   = 18;
    localparam integer DSI_BYTES = 204;
    localparam integer ROM_WORDS = PACKETS + DSI_BYTES + 1;
    localparam [2:0]   ROM_BYTE  = 3'b000;
    localparam [2:0]   ROM_WAIT  = 3'b011;
    localparam [10:0]  ROM_END   = 11'h400;

    reg        clk40 = 1'b0;
    always #12.5 clk40 = ~clk40;

    reg        global_rst_n = 1'b0;
    reg        uart_rx      = 1'b1;
    reg  [7:0] btn_n        = 8'hFF;
    wire       uart_tx;
    wire       link_oe;
    wire       panel_ctrl_out;
    wire       backlight_en;
    wire       backlight_pwm;
    wire       LP_D0_P, LP_D0_N, LP_D1_P, LP_D1_N, LP_CLK_P, LP_CLK_N;
    wire       HS_D0_P, HS_D0_N, HS_D1_P, HS_D1_N, HS_CLK_P, HS_CLK_N;

    pong_fpgbc_top #(
        .PANEL_INITIAL_TICKS (100),
        .PANEL_FINAL_TICKS   (100),
        .INIT_CLK_BYTE_HZ    (55_000),
        .DEBOUNCE_CYCLES     (4),
        .TIMER_INIT_PERIOD   (666_666),
        .INIT_FILE_B0        ("build/player1/pong_player1_b0.hex"),
        .INIT_FILE_B1        ("build/player1/pong_player1_b1.hex"),
        .INIT_FILE_B2        ("build/player1/pong_player1_b2.hex"),
        .INIT_FILE_B3        ("build/player1/pong_player1_b3.hex")
    ) dut (
        .clk40          (clk40),
        .global_rst_n   (global_rst_n),
        .uart_rx        (uart_rx),
        .uart_tx        (uart_tx),
        .link_oe        (link_oe),
        .btn_n          (btn_n),
        .panel_ctrl_out (panel_ctrl_out),
        .backlight_en   (backlight_en),
        .backlight_pwm  (backlight_pwm),
        .LP_D0_P        (LP_D0_P),
        .LP_D0_N        (LP_D0_N),
        .LP_D1_P        (LP_D1_P),
        .LP_D1_N        (LP_D1_N),
        .LP_CLK_P       (LP_CLK_P),
        .LP_CLK_N       (LP_CLK_N),
        .HS_D0_P        (HS_D0_P),
        .HS_D0_N        (HS_D0_N),
        .HS_D1_P        (HS_D1_P),
        .HS_D1_N        (HS_D1_N),
        .HS_CLK_P       (HS_CLK_P),
        .HS_CLK_N       (HS_CLK_N)
    );

    wire [1:0] D0_LP = {LP_D0_P, LP_D0_N};
    wire [1:0] D1_LP = {LP_D1_P, LP_D1_N};
    wire [1:0] CLK_LP = {LP_CLK_P, LP_CLK_N};
    wire [1:0] D0_HS = {HS_D0_P, HS_D0_N};
    wire [1:0] D1_HS = {HS_D1_P, HS_D1_N};
    wire [1:0] CLK_HS_PAD = {HS_CLK_P, HS_CLK_N};

    reg [10:0] reference_rom [0:ROM_WORDS-1];
    reg [7:0]  line_rgb_bytes [0:2159];

    // CRC16 MSB-first independiente de la implementacion RTL (0x1021 + reflect16)
    function automatic [15:0] crc_msb_byte(input [15:0] crc, input [7:0] data);
        reg [15:0] remnant;
        reg        feedback;
        integer    b;
        begin
            remnant = crc;
            for (b = 0; b < 8; b = b + 1) begin
                feedback = remnant[15] ^ data[b];
                remnant = remnant << 1;
                if (feedback) remnant = remnant ^ 16'h1021;
            end
            crc_msb_byte = remnant;
        end
    endfunction

    function automatic [15:0] reflect16(input [15:0] crc);
        integer b;
        begin
            for (b = 0; b < 16; b = b + 1)
                reflect16[b] = crc[15 - b];
        end
    endfunction

    // Invariantes continuos de seguridad hardware
    always @(posedge clk40) begin
        if (link_oe !== 1'b0) begin
            $display("FAIL [tb_pong_mipi_full]: link_oe activo (%b)", link_oe);
            $fatal(1);
        end
        if (!dut.u_phy_sup.RST_SUP && dut.u_soc.bus_fault !== 1'b0) begin
            $display("FAIL [tb_pong_mipi_full]: bus_fault detectado en SoC");
            $fatal(1);
        end
    end

    // Decodificador LP asincrono desde los pads D0_LP
    task automatic decode_lp_byte(output reg [7:0] data);
        integer b;
        begin
            for (b = 0; b < 8; b = b + 1) begin
                @(D0_LP);
                #(1.0);
                if (D0_LP === 2'b01)      data[b] = 1'b0;
                else if (D0_LP === 2'b10) data[b] = 1'b1;
                else begin
                    $display("FAIL [tb_pong_mipi_full]: marca LP invalida en bit %0d: %b a %0t", b, D0_LP, $realtime);
                    $fatal(1);
                end
                @(D0_LP);
                #(1.0);
                if (D0_LP !== 2'b00) begin
                    $display("FAIL [tb_pong_mipi_full]: falto retorno a LP00 tras bit %0d (D0=%b)", b, D0_LP);
                    $fatal(1);
                end
            end
        end
    endtask

    // Muestra 1 bit por carril usando ambos flancos del reloj DDR HS_CLK_P
    task automatic sample_hs_bits(output reg [1:0] bits);
        begin
            @(HS_CLK_P);
            #(0.020);
            if (HS_CLK_P === 1'bz || HS_CLK_P === 1'bx) begin
                $display("FAIL [tb_pong_mipi_full]: HS_CLK desaparecio durante paquete HS");
                $fatal(1);
            end
            bits = {HS_D1_P, HS_D0_P};
        end
    endtask

    // Recibe y verifica una linea completa HS desde los pads diferenciales
    task automatic receive_hs_line(
        input  integer line_idx,
        input  integer ppm_fd,
        output integer line_kind
    );
        reg [1:0]  bits;
        reg [15:0] actual;
        reg [15:0] expected;
        reg [15:0] blank_crc;
        reg [15:0] rgb_crc;
        integer    n, b, rgb_idx;
        integer    px;
        reg [7:0]  r0, g0, b0, r1, g1, b1;
        begin
            wait (D0_HS !== 2'bzz && D1_HS !== 2'bzz);

            // Saltar HS-ZERO hasta primer flanco 1 de SoT (bit 3 de 0xB8)
            do begin
                sample_hs_bits(bits);
            end while (bits === 2'b00);

            if (bits !== 2'b11) begin
                $display("FAIL [tb_pong_mipi_full]: SoT desalineado en linea %0d (bits=%b)", line_idx, bits);
                $fatal(1);
            end

            // Palabra 0: SoT (0xB8 en ambos carriles)
            actual = 16'h0808;
            for (b = 4; b < 8; b = b + 1) begin
                sample_hs_bits(bits);
                {actual[8+b], actual[b]} = bits;
            end
            if (actual !== 16'hB8B8) begin
                $display("FAIL [tb_pong_mipi_full]: SoT invalido %04h en linea %0d", actual, line_idx);
                $fatal(1);
            end

            // Determinar tipo de paquete a partir de las 3 primeras palabras tras SoT
            blank_crc = 16'hFFFF;
            rgb_crc   = 16'hFFFF;

            for (n = 1; n <= 6; n = n + 1) begin
                actual = 16'h0000;
                for (b = 0; b < 8; b = b + 1) begin
                    sample_hs_bits(bits);
                    {actual[8+b], actual[b]} = bits;
                end
                if (n == 1) begin
                    if (actual === 16'h0001)      line_kind = 0; // VSS
                    else if (actual === 16'h0021) line_kind = 1; // HSS
                    else begin
                        $display("FAIL [tb_pong_mipi_full]: cabecera inicio linea %0d inesperada: %04h", line_idx, actual);
                        $fatal(1);
                    end
                end else if (n == 2) begin
                    expected = (line_kind == 0) ? 16'h0700 : 16'h1200;
                    if (actual !== expected) begin
                        $display("FAIL [tb_pong_mipi_full]: palabra 2=%04h esperada=%04h linea=%0d", actual, expected, line_idx);
                        $fatal(1);
                    end
                end else if (n == 3) begin
                    if (line_kind != 0 && actual === 16'h4419) begin
                        line_kind = 2; // Blanking + linea activa RGB
                    end else if (actual !== 16'h0031) begin
                        $display("FAIL [tb_pong_mipi_full]: palabra 3=%04h inesperada linea=%0d", actual, line_idx);
                        $fatal(1);
                    end
                end else if (n == 4) begin
                    expected = (line_kind == 2) ? 16'h1300 : 16'h0100;
                    if (actual !== expected) begin
                        $display("FAIL [tb_pong_mipi_full]: palabra 4=%04h esperada=%04h linea=%0d", actual, expected, line_idx);
                        $fatal(1);
                    end
                end else begin
                    if (line_kind == 2) begin
                        blank_crc = crc_msb_byte(crc_msb_byte(blank_crc, actual[7:0]), actual[15:8]);
                    end else begin
                        expected = (n == 5) ? 16'h0F08 : 16'h010F;
                        if (actual !== expected) begin
                            $display("FAIL [tb_pong_mipi_full]: EoTp blanking %04h != %04h linea %0d", actual, expected, line_idx);
                            $fatal(1);
                        end
                    end
                end
            end

            if (line_kind == 2) begin
                // Resto de prefijo blanking (n=7..38) + CRC blanking (n=39) + Cabecera RGB (n=40..41)
                // + 1080 palabras RGB (n=42..1121) + CRC RGB (n=1122) + EoTp (n=1123..1124)
                for (n = 7; n <= 1124; n = n + 1) begin
                    actual = 16'h0000;
                    for (b = 0; b < 8; b = b + 1) begin
                        sample_hs_bits(bits);
                        {actual[8+b], actual[b]} = bits;
                    end
                    if (n < 39) begin
                        blank_crc = crc_msb_byte(crc_msb_byte(blank_crc, actual[7:0]), actual[15:8]);
                    end else if (n == 39) begin
                        expected = reflect16(blank_crc);
                        if (actual !== expected) begin
                            $display("FAIL [tb_pong_mipi_full]: CRC blanking %04h != %04h en linea %0d", actual, expected, line_idx);
                            $fatal(1);
                        end
                    end else if (n == 40) begin
                        if (actual !== 16'h703E) begin
                            $display("FAIL [tb_pong_mipi_full]: RGB header0 %04h != 703E en linea %0d", actual, line_idx);
                            $fatal(1);
                        end
                    end else if (n == 41) begin
                        if (actual !== 16'h1308) begin
                            $display("FAIL [tb_pong_mipi_full]: RGB header1 %04h != 1308 en linea %0d", actual, line_idx);
                            $fatal(1);
                        end
                    end else if (n <= 1121) begin
                        rgb_idx = (n - 42) * 2;
                        line_rgb_bytes[rgb_idx]     = actual[7:0];
                        line_rgb_bytes[rgb_idx + 1] = actual[15:8];
                        rgb_crc = crc_msb_byte(crc_msb_byte(rgb_crc, actual[7:0]), actual[15:8]);
                    end else if (n == 1122) begin
                        expected = reflect16(rgb_crc);
                        if (actual !== expected) begin
                            $display("FAIL [tb_pong_mipi_full]: CRC16 RGB %04h != %04h en linea %0d", actual, expected, line_idx);
                            $fatal(1);
                        end
                    end else if (n == 1123) begin
                        if (actual !== 16'h0F08) begin
                            $display("FAIL [tb_pong_mipi_full]: EoTp[0] %04h != 0F08 en linea %0d", actual, line_idx);
                            $fatal(1);
                        end
                    end else if (n == 1124) begin
                        if (actual !== 16'h010F) begin
                            $display("FAIL [tb_pong_mipi_full]: EoTp[1] %04h != 010F en linea %0d", actual, line_idx);
                            $fatal(1);
                        end
                    end
                end

                // Exportar los 720 pixeles RGB888 de esta linea activa al archivo PPM
                for (px = 0; px < 360; px = px + 1) begin
                    r0 = line_rgb_bytes[px * 6 + 0];
                    g0 = line_rgb_bytes[px * 6 + 1];
                    b0 = line_rgb_bytes[px * 6 + 2];
                    r1 = line_rgb_bytes[px * 6 + 3];
                    g1 = line_rgb_bytes[px * 6 + 4];
                    b1 = line_rgb_bytes[px * 6 + 5];
                    $fwrite(ppm_fd, "%c%c%c%c%c%c", r0, g0, b0, r1, g1, b1);
                end
            end

            wait (D0_HS === 2'bzz && D1_HS === 2'bzz);
        end
    endtask

    integer fd_ppm;
    integer pkt, rom_addr, lp_bytes_seen;
    integer line_i, kind_i, vss_cnt, hss_cnt, rgb_cnt;
    reg [7:0] lp_rx;
    realtime t_pulse_s, t_pulse_e;
    bit bl_checked;

    initial begin
        if ($test$plusargs("waves")) begin
            $dumpfile("simulation/results/tb_pong_mipi_full.vcd");
            $dumpvars(0, tb_pong_mipi_full);
        end

        $readmemh("rtl/video/mipi/init_sequencer/init_mem.hex", reference_rom);
        if (reference_rom[ROM_WORDS - 1] !== ROM_END) begin
            $display("FAIL [tb_pong_mipi_full]: falta terminador ROM_END en init_mem.hex");
            $fatal(1);
        end

        // 1. Verificar aislamiento total durante reset
        #500;
        if ({D0_LP, D1_LP, CLK_LP, D0_HS, D1_HS, CLK_HS_PAD} !== 12'bzzzz_zzzz_zzzz) begin
            $display("FAIL [tb_pong_mipi_full]: pads MIPI no aislados durante reset");
            $fatal(1);
        end
        if (backlight_en !== 1'b0 || backlight_pwm !== 1'b1 || panel_ctrl_out !== 1'b0) begin
            $display("FAIL [tb_pong_mipi_full]: control LCD/backlight activo durante reset");
            $fatal(1);
        end

        // Liberar reset fisico
        global_rst_n = 1'b1;

        // 2. Prearranque: LP11 -> early LP (01_01_01) -> pulso pin 26 de 200 us -> preambulo
        wait ({CLK_LP, D1_LP, D0_LP} === 6'b11_11_11);
        wait ({CLK_LP, D1_LP, D0_LP} === 6'b01_01_01);
        @(posedge panel_ctrl_out);
        t_pulse_s = $realtime;
        if (backlight_en !== 1'b0) begin
            $display("FAIL [tb_pong_mipi_full]: backlight encendido antes del pulso de panel");
            $fatal(1);
        end
        @(negedge panel_ctrl_out);
        t_pulse_e = $realtime;
        if ((t_pulse_e - t_pulse_s) < 199_900.0 || (t_pulse_e - t_pulse_s) > 200_100.0) begin
            $display("FAIL [tb_pong_mipi_full]: duracion panel_ctrl_out=%0.1f ns (esperado ~200000 ns)", t_pulse_e - t_pulse_s);
            $fatal(1);
        end

        // Esperar fin del preambulo pre-LP (transicion D0_LP=10 y retorno a 11)
        wait (D0_LP === 2'b10);
        wait (D0_LP === 2'b11);
        $display("PASS prearranque FPGBC: LP11 -> early_LP -> pulso 200 us (%0.1f ns) -> preambulo", t_pulse_e - t_pulse_s);

        // 3. Verificar los 18 paquetes LPDT (204 bytes DSI exactos) en pines LP_D0_P/N
        rom_addr = 0;
        lp_bytes_seen = 0;
        for (pkt = 1; pkt <= PACKETS; pkt = pkt + 1) begin
            if (backlight_en !== 1'b0) begin
                $display("FAIL [tb_pong_mipi_full]: backlight habilitado antes de concluir init");
                $fatal(1);
            end

            // Entrada Escape Mode: 10 -> 00 -> 01 -> 00
            wait (D0_LP === 2'b10);
            @(D0_LP); #(1.0); if (D0_LP !== 2'b00) $fatal(1, "pkt %0d: falto LP00 en escape", pkt);
            @(D0_LP); #(1.0); if (D0_LP !== 2'b01) $fatal(1, "pkt %0d: falto LP01 en escape", pkt);
            @(D0_LP); #(1.0); if (D0_LP !== 2'b00) $fatal(1, "pkt %0d: falto segundo LP00 en escape", pkt);
            if (D1_LP !== 2'b11) $fatal(1, "pkt %0d: D1 debe permanecer LP11 durante LPDT", pkt);

            decode_lp_byte(lp_rx);
            if (lp_rx !== 8'h87)
                $fatal(1, "pkt %0d: selector DSI=%02h, esperado 87", pkt, lp_rx);

            while (rom_addr < ROM_WORDS && reference_rom[rom_addr][10:8] === ROM_BYTE) begin
                decode_lp_byte(lp_rx);
                if (lp_rx !== reference_rom[rom_addr][7:0]) begin
                    $fatal(1, "pkt %0d dir %0d: byte LP=%02h, esperado=%02h",
                           pkt, rom_addr, lp_rx, reference_rom[rom_addr][7:0]);
                end
                rom_addr = rom_addr + 1;
                lp_bytes_seen = lp_bytes_seen + 1;
            end

            // Marca de salida LP: 10 -> 11
            @(D0_LP); #(1.0); if (D0_LP !== 2'b10) $fatal(1, "pkt %0d: falto marca fin LP10", pkt);
            @(D0_LP); #(1.0); if (D0_LP !== 2'b11) $fatal(1, "pkt %0d: falto parada LP11", pkt);

            if (reference_rom[rom_addr][10:8] !== ROM_WAIT)
                $fatal(1, "pkt %0d dir %0d: faltaba comando WAIT", pkt, rom_addr);
            rom_addr = rom_addr + 1;
        end
        if (lp_bytes_seen !== DSI_BYTES || rom_addr !== ROM_WORDS - 1)
            $fatal(1, "Init LP incompleto: bytes=%0d rom_addr=%0d", lp_bytes_seen, rom_addr);
        $display("PASS init LPDT: 18 paquetes y 204 bytes DSI verificados en pines LP_D0_P/N");

        // 4. Recibir 1 cuadro completo de 743 lineas en paralelo con verificacion de backlight
        fd_ppm = $fopen("simulation/results/pong_title_mipi_720x720.ppm", "wb");
        if (fd_ppm == 0) $fatal(1, "No se pudo abrir pong_title_mipi_720x720.ppm");
        $fwrite(fd_ppm, "P6\n720 720\n255\n");

        vss_cnt = 0;
        hss_cnt = 0;
        rgb_cnt = 0;
        bl_checked = 1'b0;

        fork
            begin
                @(posedge backlight_en);
                #50;
                if (backlight_en !== 1'b1 || backlight_pwm !== 1'b0)
                    $fatal(1, "Polaridad backlight invalida: EN=%b PWM=%b", backlight_en, backlight_pwm);
                bl_checked = 1'b1;
                $display("PASS backlight: backlight_en=1, backlight_pwm=0 tras secuencia de init");
            end
            begin
                for (line_i = 0; line_i < 743; line_i = line_i + 1) begin
                    receive_hs_line(line_i, fd_ppm, kind_i);
                    if (line_i == 0) begin
                        if (kind_i != 0) $fatal(1, "Linea 0 debio ser VSS (tipo %0d)", kind_i);
                        vss_cnt = vss_cnt + 1;
                    end else if (line_i >= 8 && line_i < 728) begin
                        if (kind_i != 2) $fatal(1, "Linea activa %0d debio ser RGB (tipo %0d)", line_i, kind_i);
                        rgb_cnt = rgb_cnt + 1;
                    end else begin
                        if (kind_i != 1) $fatal(1, "Linea blanking %0d debio ser HSS (tipo %0d)", line_i, kind_i);
                        hss_cnt = hss_cnt + 1;
                    end
                end
            end
        join

        $fclose(fd_ppm);

        if (!bl_checked || vss_cnt != 1 || hss_cnt != 22 || rgb_cnt != 720)
            $fatal(1, "Conteo de cuadro invalido: bl=%b vss=%0d hss=%0d rgb=%0d",
                   bl_checked, vss_cnt, hss_cnt, rgb_cnt);

        if (dut.u_soc.status_out[31:16] !== 16'h5047 || dut.u_soc.bus_fault !== 1'b0)
            $fatal(1, "Estado SoC invalido tras cuadro completo: status=%08h fault=%b",
                   dut.u_soc.status_out, dut.u_soc.bus_fault);

        $display("PASS [tb_pong_mipi_full]: 1 cuadro completo (1 VSS + 22 HSS + 720 RGB), CRC16 720/720 OK, status=%08h",
                 dut.u_soc.status_out);
        $finish;
    end

    initial begin
        #120_000_000;
        $display("FAIL [tb_pong_mipi_full]: Timeout excedido (%0t ns)", $realtime);
        $fatal(1);
    end
endmodule
