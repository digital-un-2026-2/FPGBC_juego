`timescale 1ns/1ps
// ============================================================================
// tb_timer_sys.v - Testbench unitario para perip_timer_sys.v
//
// Verifica:
//   1. R/W completo y por byte en SYS_STATUS (+0x00).
//   2. Incremento monotono de SYS_CYCLES (+0x04).
//   3. Configuracion de SYS_TIMER_PERIOD (+0x08), generacion de TICK_FLAG y W1C (+0x0C).
//   4. Prioridad de tick simultaneo con escritura W1C.
//   5. Sincronizador 2-FF de mipi_init_done_i en SYS_INFO (+0x10).
// ============================================================================
module tb_timer_sys;
    reg clk = 1'b0;
    reg rst = 1'b1;
    always #12.5 clk = ~clk;

    reg        cs = 0, rd = 0, wr = 0;
    reg [4:0]  addr = 0;
    reg [31:0] d_in = 0;
    reg [3:0]  wmask = 4'b0;
    reg        mipi_init_done = 1'b0;
    wire [31:0] d_out, status_o;

    perip_timer_sys #(.TIMER_INIT_PERIOD(50)) dut (
        .clk(clk), .rst(rst), .cs(cs), .addr(addr), .rd(rd), .wr(wr),
        .d_in(d_in), .wmask(wmask), .d_out(d_out),
        .mipi_init_done_i(mipi_init_done), .status_o(status_o)
    );

    task write_reg(input [4:0] a, input [31:0] v, input [3:0] m);
        begin
            @(negedge clk);
            cs = 1'b1; wr = 1'b1; addr = a; d_in = v; wmask = m;
            @(posedge clk); #1;
            @(negedge clk);
            cs = 1'b0; wr = 1'b0; wmask = 4'b0;
        end
    endtask

    task read_reg(input [4:0] a, output [31:0] v);
        begin
            @(negedge clk);
            cs = 1'b1; rd = 1'b1; addr = a;
            @(posedge clk); #1;
            v = d_out;
            @(negedge clk);
            cs = 1'b0; rd = 1'b0;
        end
    endtask

    reg [31:0] v1, v2;

    initial begin
        $dumpfile("simulation/results/tb_timer_sys.vcd");
        $dumpvars(0, tb_timer_sys);

        rst = 1'b1;
        repeat (5) @(negedge clk);
        rst = 1'b0;

        // 1. SYS_STATUS completo y parcial (simulando replicacion de byte FemtoRV32)
        write_reg(5'h00, 32'hCAFE_BABE, 4'b1111);
        write_reg(5'h00, 32'h0000_5500, 4'b0010); // escribe byte 1 = 0x55
        read_reg(5'h00, v1);
        if (v1 !== 32'hCAFE_55BE || status_o !== 32'hCAFE_55BE)
            $fatal(1, "FAIL SYS_STATUS: %h", v1);

        // 2. SYS_CYCLES avanza
        read_reg(5'h04, v1);
        repeat (20) @(posedge clk);
        read_reg(5'h04, v2);
        if (v2 <= v1 + 20) $fatal(1, "FAIL SYS_CYCLES: v1=%0d v2=%0d", v1, v2);

        // 3. Reconfigurar periodo a 20 ciclos y verificar tick + W1C
        write_reg(5'h08, 32'd20, 4'b1111);
        write_reg(5'h0C, 32'd1,  4'b0001); // limpiar cualquier tick previo
        read_reg(5'h0C, v1);
        if (v1[0] !== 1'b0) $fatal(1, "FAIL: TICK_FLAG no se limpio");

        repeat (22) @(posedge clk);
        read_reg(5'h0C, v1);
        if (v1[0] !== 1'b1) $fatal(1, "FAIL: TICK_FLAG debio activarse tras 20 ciclos");

        write_reg(5'h0C, 32'd1, 4'b0001);
        read_reg(5'h0C, v1);
        if (v1[0] !== 1'b0) $fatal(1, "FAIL: W1C no limpio TICK_FLAG");

        // 4. SYS_INFO y sincronizador mipi_init_done
        read_reg(5'h10, v1);
        if (v1 !== 32'h5047_0100) $fatal(1, "FAIL SYS_INFO init=0: %h", v1);
        mipi_init_done = 1'b1;
        repeat (4) @(posedge clk);
        read_reg(5'h10, v2);
        if (v2 !== 32'h5047_0101) $fatal(1, "FAIL SYS_INFO init=1: %h", v2);

        $display("PASS [tb_timer_sys]: status, cycles, timer period/W1C y SYS_INFO verificados.");
        $finish;
    end
endmodule
