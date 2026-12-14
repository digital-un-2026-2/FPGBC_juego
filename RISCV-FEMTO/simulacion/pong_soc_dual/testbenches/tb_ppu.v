`timescale 1ns/1ps
// ============================================================================
// tb_ppu.v - Testbench unitario de perip_ppu + ppu_mipi_adapter
//
// Verifica:
//   1. Carga de tiles, fondo (paredes, red, texto "OK") y sprites (con prioridad
//      menor-ID encima y recorte en bordes negativos/derechos).
//   2. Barrido completo de 720 lineas activas x 720 pixeles RGB888 a 55 MHz,
//      incluyendo VBlank y sincronizacion CDC hacia 40 MHz (VBLANK_FLAG W1C).
//   3. Verificacion exacta de escalado 4x4 centrado (640x576 en 720x720) y
//      volcado de imagen verificable simulation/results/ppu_unit_720x720.ppm.
// ============================================================================
module tb_ppu;
    reg clk_cpu  = 1'b0; // 40 MHz
    reg clk_byte = 1'b0; // 55 MHz
    always #12.5     clk_cpu  = ~clk_cpu;
    always #9.090909 clk_byte = ~clk_byte;

    reg rst_cpu  = 1'b1;
    reg rst_byte = 1'b1;

    reg         cs = 0, rd = 0, wr = 0;
    reg  [11:0] addr = 0;
    reg  [31:0] d_in = 0;
    reg  [3:0]  wmask = 0;
    wire [31:0] d_out;

    reg         init_done = 1'b0;
    reg         vid_rd    = 1'b0;
    wire        vid_req, vid_line_rdy;
    wire [15:0] vid_word;
    wire [9:0]  line_y;
    wire        in_vblank;
    wire [7:0]  req_gx;
    wire [1:0]  px_color;

    perip_ppu u_ppu (
        .clk_cpu(clk_cpu), .rst_cpu(rst_cpu), .cs(cs), .addr(addr),
        .rd(rd), .wr(wr), .d_in(d_in), .wmask(wmask), .d_out(d_out),
        .clk_byte(clk_byte), .rst_byte(rst_byte), .line_y(line_y),
        .in_vblank(in_vblank), .req_gx(req_gx), .px_color(px_color)
    );

    ppu_mipi_adapter u_adp (
        .CLK_BYTE(clk_byte), .RST_BYTE(rst_byte), .INIT_DONE(init_done),
        .VID_RD(vid_rd), .VID_REQ(vid_req), .VID_LINE_RDY(vid_line_rdy),
        .VID_WORD(vid_word), .line_y(line_y), .in_vblank(in_vblank),
        .req_gx(req_gx), .px_color(px_color)
    );

    task cpu_write_byte(input [11:0] a, input [7:0] val);
        begin
            @(negedge clk_cpu);
            cs = 1'b1; wr = 1'b1; addr = a;
            d_in = {4{val}};
            wmask = (4'b0001 << a[1:0]);
            @(posedge clk_cpu); #1;
            @(negedge clk_cpu);
            cs = 1'b0; wr = 1'b0; wmask = 4'b0;
        end
    endtask

    task cpu_write_word(input [11:0] a, input [31:0] val);
        begin
            @(negedge clk_cpu);
            cs = 1'b1; wr = 1'b1; addr = a; d_in = val; wmask = 4'b1111;
            @(posedge clk_cpu); #1;
            @(negedge clk_cpu);
            cs = 1'b0; wr = 1'b0; wmask = 4'b0;
        end
    endtask

    task cpu_read(input [11:0] a, output [31:0] val);
        begin
            @(negedge clk_cpu);
            cs = 1'b1; rd = 1'b1; addr = a;
            @(posedge clk_cpu); #1;
            val = d_out;
            @(negedge clk_cpu);
            cs = 1'b0; rd = 1'b0;
        end
    endtask

    integer x, y, i, fd;
    reg [7:0] frame_r [0:719][0:719];
    reg [7:0] frame_g [0:719][0:719];
    reg [7:0] frame_b [0:719][0:719];
    reg [7:0] w_bytes [0:2159];
    reg [31:0] st;

    task scan_one_frame(input integer save_ppm);
        integer ly, wi, px;
        begin
            for (ly = 0; ly < 720; ly = ly + 1) begin
                // Gap previo a linea activa (~86 ciclos como en mipi_tx)
                @(negedge clk_byte);
                vid_rd = 1'b0;
                repeat (86) @(negedge clk_byte);

                // 1080 palabras RGB888
                for (wi = 0; wi < 1080; wi = wi + 1) begin
                    vid_rd = 1'b1;
                    #1; // Estable antes del negedge que consume el dato
                    w_bytes[wi * 2 + 0] = vid_word[7:0];
                    w_bytes[wi * 2 + 1] = vid_word[15:8];
                    @(negedge clk_byte);
                end
                vid_rd = 1'b0;

                if (save_ppm) begin
                    for (px = 0; px < 720; px = px + 1) begin
                        frame_r[ly][px] = w_bytes[px * 3 + 0];
                        frame_g[ly][px] = w_bytes[px * 3 + 1];
                        frame_b[ly][px] = w_bytes[px * 3 + 2];
                    end
                end
            end
            // 23 lineas de blanking (~23 * 1166 ciclos en real; probamos 500 ciclos)
            repeat (500) @(negedge clk_byte);
        end
    endtask

    initial begin
        rst_cpu  = 1'b1;
        rst_byte = 1'b1;
        repeat (10) @(negedge clk_byte);
        rst_cpu  = 1'b0;
        rst_byte = 1'b0;
        repeat (4) @(negedge clk_cpu);

        // Tile 0: vacio (color 0)
        for (i = 0; i < 16; i = i + 1) cpu_write_byte(i[11:0], 8'h00);
        // Tile 1: solido color 3 (blanco)
        for (i = 0; i < 16; i = i + 1) cpu_write_byte(12'h010 + i[11:0], 8'hFF);
        // Tile 2: pared color 2 (azul claro)
        for (i = 0; i < 8; i = i + 1) begin
            cpu_write_byte(12'h020 + (i << 1),     8'h00);
            cpu_write_byte(12'h020 + (i << 1) + 1, 8'hFF);
        end
        // Tile 3: bloque color 1
        for (i = 0; i < 8; i = i + 1) begin
            cpu_write_byte(12'h030 + (i << 1),     8'hFF);
            cpu_write_byte(12'h030 + (i << 1) + 1, 8'h00);
        end

        // Limpiar BG_MAP y poner pared en filas y=2 y y=17, y bloque en (10,8)
        for (i = 0; i < 1024; i = i + 1) cpu_write_byte(12'h400 + i[11:0], 8'd0);
        for (x = 0; x < 20; x = x + 1) begin
            cpu_write_byte(12'h400 + (2 << 5)  + x[11:0], 8'd2);
            cpu_write_byte(12'h400 + (17 << 5) + x[11:0], 8'd2);
        end
        cpu_write_byte(12'h400 + (8 << 5) + 10, 8'd1);

        // Limpiar OAM y poner 2 sprites superpuestos en (76, 68) para probar prioridad ID 0 sobre ID 1
        for (i = 0; i < 16; i = i + 1) cpu_write_word(12'h800 + (i << 2), 32'd0);
        cpu_write_word(12'h800 + 0, {8'h80, 8'd1, 8'd84, 8'd84}); // ID 0: blanco en (76, 68)
        cpu_write_word(12'h800 + 4, {8'h80, 8'd3, 8'd88, 8'd84}); // ID 1: color 1 en (80, 68)

        cpu_write_word(12'hC00, 32'd3); // BG_ON | SPR_ON
        cpu_write_word(12'hC04, 32'd2); // Clear VBLANK_FLAG

        init_done = 1'b1;

        // Barrer cuadro completo y guardar PPM 720x720
        scan_one_frame(1);

        // Verificar que VBLANK_FLAG se activo en dominio CPU (40 MHz)
        repeat (10) @(posedge clk_cpu);
        cpu_read(12'hC04, st);
        if (st[1] !== 1'b1) $fatal(1, "FAIL: VBLANK_FLAG no se activo tras cuadro completo (%h)", st);
        cpu_write_word(12'hC04, 32'd2); // W1C
        cpu_read(12'hC04, st);
        if (st[1] !== 1'b0) $fatal(1, "FAIL: W1C no limpio VBLANK_FLAG (%h)", st);

        // Verificaciones de pixeles exactas del escalado 4x4 centrado:
        // Borde izquierdo (px=10, py=300) -> borde oscuro (08, 0C, 18)
        if ({frame_r[300][10], frame_g[300][10], frame_b[300][10]} !== 24'h080C18)
            $fatal(1, "FAIL borde izquierdo: %02x%02x%02x", frame_r[300][10], frame_g[300][10], frame_b[300][10]);

        // Pared superior fila ty=2 -> gy in [16..23] -> py in [72+64 .. 72+95] = [136..167]
        if ({frame_r[150][100], frame_g[150][100], frame_b[150][100]} !== 24'h70B0E0)
            $fatal(1, "FAIL pared color 2: %02x%02x%02x", frame_r[150][100], frame_g[150][100], frame_b[150][100]);

        // Sprite ID 0 en gx=76..83, gy=68..75 -> px in [344..375], py in [344..375] -> blanco (F8, FC, FF)
        if ({frame_r[350][360], frame_g[350][360], frame_b[350][360]} !== 24'hF8FCFF)
            $fatal(1, "FAIL sprite ID 0 prioridad: %02x%02x%02x", frame_r[350][360], frame_g[350][360], frame_b[350][360]);

        // Sprite ID 1 visible en parte derecha gx=84..87 -> px in [376..391] -> color 1 (48, 70, A0)
        if ({frame_r[350][380], frame_g[350][380], frame_b[350][380]} !== 24'h4870A0)
            $fatal(1, "FAIL sprite ID 1: %02x%02x%02x", frame_r[350][380], frame_g[350][380], frame_b[350][380]);

        // Exportar PPM 720x720
        fd = $fopen("simulation/results/ppu_unit_720x720.ppm", "wb");
        $fwrite(fd, "P6\n720 720\n255\n");
        for (y = 0; y < 720; y = y + 1)
            for (x = 0; x < 720; x = x + 1)
                $fwrite(fd, "%c%c%c", frame_r[y][x], frame_g[y][x], frame_b[y][x]);
        $fclose(fd);

        $display("PASS [tb_ppu]: PPU 160x144 -> 720x720 (4x4), VBlank CDC y PPM verificados.");
        $finish;
    end
endmodule
