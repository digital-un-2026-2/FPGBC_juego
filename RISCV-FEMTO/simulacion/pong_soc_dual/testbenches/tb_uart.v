`timescale 1ns/1ps
// ============================================================================
// tb_uart.v - Testbench unitario para uart_core + perip_uart (40 MHz / 57600)
//
// Verifica:
//   1. Velocidad real de bit a 40 MHz (CLKS_PER_BIT = 694 -> 17.35 us/bit).
//   2. Transmision y recepcion de byte suelto entre dos instancias (A -> B y B -> A).
//   3. Rafaga continua de 13 bytes (LINK_ESTADO) sin leer RX durante el envio
//      (verifica FIFO RX de 64 B y FIFO TX de 32 B sin perdida de bytes).
//   4. Llenado completo de TX FIFO (32 bytes -> TX_FULL = 1) y drenaje completo.
//   5. Inyeccion de bit de parada invalido -> RX_ERR=1, y borrado por UART_CTRL.
//   6. Lectura con FIFO vacio devuelve bit8 = 0 (32'h0000_0000).
// ============================================================================
module tb_uart;
    localparam real CLK_HALF_NS = 12.5;   // 40 MHz
    localparam real BIT_NS      = 17361.1; // 1e9 / 57600 exacto

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #(CLK_HALF_NS) clk = ~clk;

    // Instancia A
    reg         a_cs = 0, a_rd = 0, a_wr = 0;
    reg  [4:0]  a_addr = 0;
    reg  [31:0] a_din = 0;
    wire [31:0] a_dout;
    wire        a_tx;
    reg         a_rx_err_inject = 1'b0;

    // Instancia B
    reg         b_cs = 0, b_rd = 0, b_wr = 0;
    reg  [4:0]  b_addr = 0;
    reg  [31:0] b_din = 0;
    wire [31:0] b_dout;
    wire        b_tx;
    reg         b_rx_override = 1'b0;
    reg         b_rx_forced = 1'b1;

    wire a_rx_line = b_tx;
    wire b_rx_line = b_rx_override ? b_rx_forced : a_tx;

    perip_uart #(.CLK_HZ(40_000_000), .BAUD(57_600)) dut_a (
        .clk(clk), .rst(rst), .cs(a_cs), .addr(a_addr), .rd(a_rd), .wr(a_wr),
        .d_in(a_din), .d_out(a_dout), .uart_rx(a_rx_line), .uart_tx(a_tx)
    );

    perip_uart #(.CLK_HZ(40_000_000), .BAUD(57_600)) dut_b (
        .clk(clk), .rst(rst), .cs(b_cs), .addr(b_addr), .rd(b_rd), .wr(b_wr),
        .d_in(b_din), .d_out(b_dout), .uart_rx(b_rx_line), .uart_tx(b_tx)
    );

    task write_a(input [4:0] addr, input [31:0] val);
        begin
            @(negedge clk);
            a_cs = 1'b1; a_wr = 1'b1; a_addr = addr; a_din = val;
            @(posedge clk); #1;
            @(negedge clk);
            a_cs = 1'b0; a_wr = 1'b0;
        end
    endtask

    task read_a(input [4:0] addr, output [31:0] val);
        begin
            @(negedge clk);
            a_cs = 1'b1; a_rd = 1'b1; a_addr = addr;
            @(posedge clk); #1;
            val = a_dout;
            @(negedge clk);
            a_cs = 1'b0; a_rd = 1'b0;
        end
    endtask

    task write_b(input [4:0] addr, input [31:0] val);
        begin
            @(negedge clk);
            b_cs = 1'b1; b_wr = 1'b1; b_addr = addr; b_din = val;
            @(posedge clk); #1;
            @(negedge clk);
            b_cs = 1'b0; b_wr = 1'b0;
        end
    endtask

    task read_b(input [4:0] addr, output [31:0] val);
        begin
            @(negedge clk);
            b_cs = 1'b1; b_rd = 1'b1; b_addr = addr;
            @(posedge clk); #1;
            val = b_dout;
            @(negedge clk);
            b_cs = 1'b0; b_rd = 1'b0;
        end
    endtask

    integer i;
    reg [31:0] st, v;
    reg [7:0] burst [0:12];

    initial begin
        $dumpfile("simulation/results/tb_uart.vcd");
        $dumpvars(0, tb_uart);

        rst = 1'b1;
        repeat (10) @(negedge clk);
        rst = 1'b0;
        repeat (5) @(negedge clk);

        // 1. Lectura con FIFO vacio debe devolver 0 (bit 8 = 0)
        read_b(5'h00, v);
        if (v !== 32'h0000_0000) $fatal(1, "FAIL: lectura vacia devolvio %h", v);

        // 2. Envio bidireccional simple (A->B: 0x5A, B->A: 0xA5)
        write_a(5'h00, 32'h0000_005A);
        write_b(5'h00, 32'h0000_00A5);
        #(BIT_NS * 12);

        read_b(5'h04, st);
        if (!st[0] || st[14:8] !== 7'd1) $fatal(1, "FAIL B status tras 1 byte: %h", st);
        read_b(5'h00, v);
        if (v !== 32'h0000_015A) $fatal(1, "FAIL B rx dato: %h (esp 015A)", v);

        read_a(5'h04, st);
        if (!st[0] || st[14:8] !== 7'd1) $fatal(1, "FAIL A status tras 1 byte: %h", st);
        read_a(5'h00, v);
        if (v !== 32'h0000_01A5) $fatal(1, "FAIL A rx dato: %h (esp 01A5)", v);
        $display("[tb_uart] PASS 1: Envio bidireccional 40MHz/57600 (0x5A / 0xA5)");

        // 3. Rafaga de 13 bytes (LINK_ESTADO) sin lectura intermedia
        burst[0] = 8'h5A; burst[1] = 8'h53; burst[2] = 8'h02; burst[3] = 8'd60;
        burst[4] = 8'd70; burst[5] = 8'd112; burst[6] = 8'd96; burst[7] = 8'd3;
        burst[8] = 8'd4;  burst[9] = 8'h05;  burst[10]= 8'd17; burst[11]= 8'd2;
        burst[12]= 8'h9F;

        for (i = 0; i < 13; i = i + 1)
            write_a(5'h00, {24'b0, burst[i]});

        read_a(5'h04, st);
        if (!st[2]) $fatal(1, "FAIL: A deberia indicar TX_BUSY durante rafaga (%h)", st);

        #(BIT_NS * 13 * 11); // Esperar 13 bytes a 57600 baud (~2.48 ms)

        read_b(5'h04, st);
        if (st[14:8] !== 7'd13) $fatal(1, "FAIL: B debio acumular 13 bytes en RX FIFO, tiene %0d", st[14:8]);
        if (st[3] || st[4])     $fatal(1, "FAIL: B reporto OVF/ERR inesperado (%h)", st);

        for (i = 0; i < 13; i = i + 1) begin
            read_b(5'h00, v);
            if (v[8] !== 1'b1 || v[7:0] !== burst[i])
                $fatal(1, "FAIL rafaga byte %0d: leido %h esperado 1%02h", i, v, burst[i]);
        end
        read_b(5'h04, st);
        if (st[0] !== 1'b0 || st[14:8] !== 7'd0)
            $fatal(1, "FAIL: RX FIFO B debio quedar vacio (%h)", st);
        $display("[tb_uart] PASS 2: Rafaga LINK_ESTADO de 13 bytes en RX FIFO sin perdidas");

        // 4. Llenado completo de TX FIFO (32 bytes -> TX_FULL = 1)
        // Llenar 33 para saturar: el primer byte sale al transmisor en 1 ciclo, quedan 32 en FIFO
        for (i = 0; i < 33; i = i + 1)
            write_a(5'h00, {24'b0, i[7:0]});
        read_a(5'h04, st);
        if (!st[1]) $fatal(1, "FAIL: TX_FULL deberia estar activo tras 33 escrituras (%h)", st);
        #(BIT_NS * 34 * 11);
        read_b(5'h04, st);
        if (st[14:8] !== 7'd33) $fatal(1, "FAIL: B debio recibir 33 bytes, recibio %0d", st[14:8]);
        // Probar CLEAR_RX
        write_b(5'h08, 32'h0000_0001);
        read_b(5'h04, st);
        if (st[14:8] !== 7'd0 || st[0] !== 1'b0) $fatal(1, "FAIL: CLEAR_RX no vacio FIFO (%h)", st);
        $display("[tb_uart] PASS 3: Saturacion TX_FULL (32B), drenaje de 33B en RX FIFO (64B) y CLEAR_RX");

        // 5. Inyeccion de error de bit de parada (framing error)
        b_rx_override = 1'b1;
        b_rx_forced   = 1'b0; #(BIT_NS);         // Start bit
        for (i = 0; i < 8; i = i + 1) begin
            b_rx_forced = i[0]; #(BIT_NS);       // 8 data bits
        end
        b_rx_forced   = 1'b0; #(BIT_NS * 2);     // Stop bit INVALIDO (0 en vez de 1)
        b_rx_override = 1'b0;
        b_rx_forced   = 1'b1;
        #(BIT_NS);

        read_b(5'h04, st);
        if (!st[4] || st[0]) $fatal(1, "FAIL: debio detectar RX_ERR=1 y no encolar byte invalido (%h)", st);
        write_b(5'h08, 32'h0000_0002); // CLEAR_ERR
        read_b(5'h04, st);
        if (st[4]) $fatal(1, "FAIL: CLEAR_ERR no limpio RX_ERR (%h)", st);
        $display("[tb_uart] PASS 4: Deteccion de error de bit de parada (RX_ERR) y limpieza");

        $display("============================================================");
        $display("PASS [tb_uart]: Todas las pruebas unitarias UART superadas.");
        $display("============================================================");
        $finish;
    end
endmodule
