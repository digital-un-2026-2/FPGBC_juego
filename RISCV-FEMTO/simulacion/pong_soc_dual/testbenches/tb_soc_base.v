`timescale 1ns/1ps
// ============================================================================
// tb_soc_base.v - Testbench de Etapa 3: pong_soc completo @ 40 MHz / 57600
//
// Verifica:
//   - Ejecucion real de test_soc_perip.c sobre FemtoRV32 + BSRAM 32 KiB.
//   - link_oe == 1'b0 constante en todo instante.
//   - bus_fault == 1'b0 durante toda la ejecucion.
//   - Antirrebote de botones (inyecta glitch corto previo + pulsacion estable).
//   - Loopback UART de paquete de 13 bytes a 57600 baud desde firmware C.
// ============================================================================
module tb_soc_base;
    reg clk    = 1'b0;
    reg resetn = 1'b0;
    always #12.5 clk = ~clk; // 40 MHz

    wire uart_tx, link_oe, bus_fault;
    wire [31:0] status_out;
    reg  [7:0]  btn_n = 8'hFF;

    // Loopback serial externo para probar RX/TX desde firmware C
    wire uart_rx = uart_tx;

    wire        ppu_cs, ppu_rd, ppu_wr;
    wire [11:0] ppu_addr;
    wire [31:0] ppu_wdata;
    wire [3:0]  ppu_wmask;

    pong_soc #(
        .CLK_HZ            (40_000_000),
        .BAUD              (57_600),
        .DEBOUNCE_CYCLES   (32),
        .TIMER_INIT_PERIOD (666_666),
        .INIT_FILE_B0      ("build/stage3/test_soc_perip_b0.hex"),
        .INIT_FILE_B1      ("build/stage3/test_soc_perip_b1.hex"),
        .INIT_FILE_B2      ("build/stage3/test_soc_perip_b2.hex"),
        .INIT_FILE_B3      ("build/stage3/test_soc_perip_b3.hex")
    ) dut (
        .clk              (clk),
        .resetn           (resetn),
        .uart_rx          (uart_rx),
        .uart_tx          (uart_tx),
        .link_oe          (link_oe),
        .btn_n            (btn_n),
        .ppu_cs           (ppu_cs),
        .ppu_addr         (ppu_addr),
        .ppu_rd           (ppu_rd),
        .ppu_wr           (ppu_wr),
        .ppu_wdata        (ppu_wdata),
        .ppu_wmask        (ppu_wmask),
        .ppu_rdata        (32'd0),
        .mipi_init_done_i (1'b0),
        .status_out       (status_out),
        .bus_fault        (bus_fault)
    );

    always @(posedge clk) begin
        if (link_oe !== 1'b0) $fatal(1, "FAIL: link_oe debe mantenerse en 0");
        if (resetn && bus_fault) $fatal(1, "FAIL: bus_fault activado (PC=%h)", dut.u_cpu.PC);
    end

    integer cyc;
    initial begin
        $dumpfile("simulation/results/tb_soc_base.vcd");
        $dumpvars(0, tb_soc_base);

        btn_n  = 8'hFF;
        resetn = 1'b0;
        repeat (10) @(negedge clk);
        resetn = 1'b1;

        // Esperar ~2500 ciclos mientras arranca y completa los 2 ticks del timer
        repeat (2500) @(posedge clk);

        // Inyectar glitch corto (debe ignorarse) y luego pulsacion estable UP(0)+START(6)
        btn_n = ~(8'h41);
        repeat (8) @(negedge clk);
        btn_n = 8'hFF;
        repeat (8) @(negedge clk);

        btn_n = ~(8'h41); // UP (bit 0) + START (bit 6) estables

        cyc = 0;
        while (status_out == 32'd0 && cyc < 400000) begin
            @(posedge clk);
            cyc = cyc + 1;
        end

        if (status_out !== 32'hC0DE0003) begin
            $fatal(1, "FAIL [tb_soc_base]: status_out=%h (esperado 0xC0DE0003, cyc=%0d)", status_out, cyc);
        end

        $display("PASS [tb_soc_base]: pong_soc completo verificado @ 40 MHz / 57600 baud (status=0x%08h, cyc=%0d)",
                 status_out, cyc);
        $finish;
    end
endmodule
