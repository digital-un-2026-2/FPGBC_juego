`timescale 1ns/1ps
// ============================================================================
// tb_soc_eeprom.v - Testbench de integracion SoC (pong_soc + ST24C04)
//
// Verifica:
//   1. Decodificacion de direcciones EEPROM en 0x0045_0000 desde CPU FemtoRV32.
//   2. Lectura/escritura real de CSRs y de EEPROM ST24C04 (bloque 0 y bloque 1).
//   3. Ausencia de colisiones con BRAM, UART, Botones, Timer y PPU.
//   4. link_oe == 1'b0 constante y bus_fault == 1'b0 durante toda la fase valida.
//   5. Activacion controlada de bus_fault al acceder a direccion no mapeada (0x0046_0000).
// ============================================================================
module tb_soc_eeprom;
    reg clk    = 1'b0;
    reg resetn = 1'b0;
    always #12.5 clk = ~clk; // 40 MHz

    wire        uart_tx, link_oe, bus_fault;
    wire [31:0] status_out;
    reg  [7:0]  btn_n = 8'hFF;
    wire        uart_rx = uart_tx;

    wire        ppu_cs, ppu_rd, ppu_wr;
    wire [11:0] ppu_addr;
    wire [31:0] ppu_wdata;
    wire [3:0]  ppu_wmask;

    // Bus I2C conectado al modelo ST24C04 con pull-ups
    tri1 i2c_sda;
    tri1 i2c_scl;
    wire eeprom_busy_wr;

    pong_soc #(
        .CLK_HZ             (40_000_000),
        .BAUD               (57_600),
        .DEBOUNCE_CYCLES    (4),
        .TIMER_INIT_PERIOD  (666_666),
        .I2C_HZ             (100_000),
        .I2C_T_WR_CYCLES    (400),
        .I2C_TIMEOUT_CYCLES (25_000),
        .INIT_FILE_B0       ("build/fw_soc_eeprom_b0.hex"),
        .INIT_FILE_B1       ("build/fw_soc_eeprom_b1.hex"),
        .INIT_FILE_B2       ("build/fw_soc_eeprom_b2.hex"),
        .INIT_FILE_B3       ("build/fw_soc_eeprom_b3.hex")
    ) dut (
        .clk              (clk),
        .resetn           (resetn),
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
        .ppu_rdata        (32'd0),
        .mipi_init_done_i (1'b0),
        .status_out       (status_out),
        .bus_fault        (bus_fault)
    );

    st24c04_model #(
        .T_WR_NS (5000)
    ) u_eeprom (
        .sda     (i2c_sda),
        .scl     (i2c_scl),
        .pre     (1'b0),
        .mode    (1'b1),
        .busy_wr (eeprom_busy_wr)
    );

    reg allow_bus_fault = 1'b0;
    integer sda_x_cnt = 0;

    always @(posedge clk) begin
        if (link_oe !== 1'b0)
            $fatal(1, "FAIL [tb_soc_eeprom]: link_oe debe mantenerse en 0");
        if (resetn && !allow_bus_fault && bus_fault)
            $fatal(1, "FAIL [tb_soc_eeprom]: bus_fault inesperado en fase valida (status=0x%08h)", status_out);
        if (resetn && (i2c_sda === 1'bx))
            sda_x_cnt = sda_x_cnt + 1;
    end

    integer cyc;
    initial begin
        $dumpfile("logs/tb_soc_eeprom.vcd");
        $dumpvars(0, tb_soc_eeprom);

        resetn = 1'b0;
        repeat (10) @(negedge clk);
        resetn = 1'b1;

        // Fase 1: esperar 0xCAFE0001 (CSRs + EEPROM Bloque 0/1 + perifericos OK sin bus_fault)
        cyc = 0;
        while ((status_out !== 32'hCAFE0001) && (status_out[31:16] !== 16'hDEAD) && (cyc < 600_000)) begin
            @(posedge clk);
            cyc = cyc + 1;
        end

        if (status_out !== 32'hCAFE0001) begin
            $fatal(1, "FAIL [tb_soc_eeprom]: Fase 1 fallida (status=0x%08h, cyc=%0d)", status_out, cyc);
        end
        $display("[PASS] Fase 1 SoC: CSRs I2C, escritura/lectura ST24C04 (B0 y B1) y no colision OK (cyc=%0d)", cyc);

        // Fase 2: habilitar observacion de bus_fault para acceso intencional a 0x0046_0000
        allow_bus_fault = 1'b1;
        while ((status_out !== 32'hCAFE0002) && (status_out[31:16] !== 16'hDEAD) && (cyc < 650_000)) begin
            @(posedge clk);
            cyc = cyc + 1;
        end

        if (status_out !== 32'hCAFE0002) begin
            $fatal(1, "FAIL [tb_soc_eeprom]: Fase 2 fallida (status=0x%08h, cyc=%0d)", status_out, cyc);
        end
        if (bus_fault !== 1'b1) begin
            $fatal(1, "FAIL [tb_soc_eeprom]: bus_fault NO se activo al acceder a 0x0046_0000");
        end
        if (sda_x_cnt != 0) begin
            $fatal(1, "FAIL [tb_soc_eeprom]: contencion detectada en i2c_sda (%0d eventos)", sda_x_cnt);
        end
        if ((u_eeprom.mem[9'h010] !== 8'h3A) || (u_eeprom.mem[9'h120] !== 8'hC5)) begin
            $fatal(1, "FAIL [tb_soc_eeprom]: contenido EEPROM inesperado (0x010=%02h, 0x120=%02h)",
                   u_eeprom.mem[9'h010], u_eeprom.mem[9'h120]);
        end

        $display("[PASS] Fase 2 SoC: bus_fault verificado en direccion no mapeada 0x0046_0000");
        $display("PASS [tb_soc_eeprom]: Integracion pong_soc + perip_i2c + ST24C04 verificada (cyc=%0d)", cyc);
        $finish;
    end
endmodule
