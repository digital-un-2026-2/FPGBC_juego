`timescale 1ns/1ps
// tb_cart_bus.v - Prueba CORTA (unos microsegundos) del periferico cart_bus_wb.
//   iverilog -g2012 -o tb tb_cart_bus.v ../rtl/cart_bus_*.v && vvp tb
//
// Modelo de cartucho: flash de 64 KB con MBC5 (registro de banco en 0x2000),
// lectura asincrona con 90 ns de retardo, y 8 KB de RAM en 0xA000 (/CS).
module tb_cart_bus;
    reg clk = 0, rst = 1;
    always #12.5 clk = ~clk;          // 40 MHz

    reg  [13:0] adr; reg [31:0] dat_w; reg [3:0] sel; reg cyc = 0, stb = 0, we = 0;
    wire [31:0] dat_r; wire ack;
    reg  invertir = 0;

    wire [15:0] A; wire [7:0] d_o, d_i; wire d_oe, rd_n, wr_n, cs_n, dir;

    cart_bus_wb dut (
        .clk(clk), .rst(rst),
        .wb_adr(adr), .wb_dat_w(dat_w), .wb_dat_r(dat_r), .wb_sel(sel),
        .wb_cyc(cyc), .wb_stb(stb), .wb_we(we), .wb_ack(ack),
        .t_acc(8'd6), .invertir(invertir),
        .cart_a(A), .cart_d_i(d_i), .cart_d_o(d_o), .cart_d_oe(d_oe),
        .cart_rd_n(rd_n), .cart_wr_n(wr_n), .cart_cs_n(cs_n), .cart_dir(dir)
    );

    // ---------------- Modelo del cartucho ----------------
    reg [7:0] flash [0:65535];
    reg [7:0] sram  [0:8191];
    reg [7:0] banco = 8'd1;
    wire [7:0] rom_byte = (A < 16'h4000) ? flash[A] : flash[{banco[1:0], A[13:0]}];
    wire [7:0] cart_out = (!cs_n) ? sram[A[12:0]] : rom_byte;
    reg  [7:0] bus_cart;
    always @* #90 bus_cart = cart_out;               // tiempo de acceso
    // Lo que ve la FPGA: el cartucho solo maneja con /RD=0 y DIR=1
    assign d_i = (!rd_n && dir) ? bus_cart : 8'hzz;
    // Contencion: la FPGA no debe manejar el bus si DIR=1
    always @(posedge clk) if (d_oe && dir) begin $display("ERROR: contencion (OE con DIR=1)"); errores = errores + 1; end
    // Escrituras en el flanco de subida de /WR
    always @(posedge wr_n) if (!dir) begin
        if (!cs_n) sram[A[12:0]] <= d_o;
        else if (A[15:12] == 4'h2) banco <= d_o;
    end

    integer i, errores = 0;
    task wb_read(input [15:0] dir_byte, output [31:0] v);
        begin
            @(posedge clk); adr <= dir_byte[15:2]; sel <= 4'hF; we <= 0; cyc <= 1; stb <= 1;
            @(posedge clk); while (!ack) @(posedge clk);
            v = dat_r; cyc <= 0; stb <= 0;
        end
    endtask
    task wb_write(input [15:0] dir_byte, input [31:0] v, input [3:0] s);
        begin
            @(posedge clk); adr <= dir_byte[15:2]; dat_w <= v; sel <= s; we <= 1; cyc <= 1; stb <= 1;
            @(posedge clk); while (!ack) @(posedge clk);
            cyc <= 0; stb <= 0; we <= 0;
        end
    endtask
    task revisa(input [31:0] obtenido, input [31:0] esperado, input [8*24-1:0] nombre);
        begin
            if (obtenido !== esperado) begin
                $display("FALLA %0s: %h (esperado %h)", nombre, obtenido, esperado);
                errores = errores + 1;
            end else $display("ok    %0s: %h", nombre, obtenido);
        end
    endtask

    reg [31:0] v; time t0;
    initial begin
        for (i = 0; i < 65536; i = i + 1) flash[i] = i[7:0] ^ i[15:8];
        flash[0] = 8'h37; flash[1] = 8'h21; flash[2] = 8'h00; flash[3] = 8'h00;
        flash[16'h8000] = 8'hB2; flash[16'h8001] = 8'hB2; flash[16'h8002] = 8'hB2; flash[16'h8003] = 8'h02;
        for (i = 0; i < 8192; i = i + 1) sram[i] = 8'h00;
        #100 rst = 0;

        t0 = $time;
        wb_read(16'h0000, v);  revisa(v, 32'h00002137, "lw 0x0000 (little-end)");
        $display("      una palabra tarda %0t ns", $time - t0);
        wb_read(16'h0104, v);  revisa(v, {8'h07^8'h01, 8'h06^8'h01, 8'h05^8'h01, 8'h04^8'h01}, "lw 0x0104");
        wb_read(16'h4000, v);  revisa(v, {8'h03^8'h40, 8'h02^8'h40, 8'h01^8'h40, 8'h00^8'h40}, "lw 0x4000 banco 1");
        wb_write(16'h2000, 32'h00000002, 4'b0001);          // sb 2 -> 0x2000
        revisa(banco, 2, "MBC5 banco = 2");
        wb_read(16'h4000, v);  revisa(v, 32'h02B2B2B2, "lw 0x4000 banco 2");
        wb_write(16'hA010, 32'hCAFE1234, 4'b1111);
        wb_write(16'hA012, 32'h00AB0000, 4'b0100);          // sb solo el byte 2
        wb_read(16'hA010, v);  revisa(v, 32'hCAAB1234, "RAM 0xA010 sw+sb");
        invertir = 1;
        wb_read(16'h0000, v);  revisa(v, 32'h000084EC, "lw 0x0000 invertido");
        if (errores == 0) $display("TODO OK");
        else $display("%0d ERRORES", errores);
        $finish;
    end
    initial #200000 begin $display("TIMEOUT"); $finish; end
endmodule
