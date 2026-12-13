`timescale 1ns/1ps
// ============================================================================
// tb_perip_i2c.v - Banco de pruebas del controlador I2C + modelo ST24C04
//
// Cubre los 19 casos exigidos en la bateria de validacion:
//   01. Estado inicial tras reset (idle, sin busy, sin errores)
//   02. SDA liberada en reposo (pull-up = 1'b1, sin drive)
//   03. Escritura y lectura de 1 byte en bloque 0 (0x025)
//   04. Fronteras de bloque 0 (0x000 y 0x0FF)
//   05. Fronteras de bloque 1 (0x100 y 0x1FF)
//   06. Acceso a ambos bloques sin aliasing (0x010 vs 0x110)
//   07. Lectura secuencial (4 bytes cruzando frontera 0x0FE..0x101)
//   08. Escritura multibyte/pagina con cruce de frontera de pagina (wrap 4 B)
//   09. NACK ante direccion I2C inexistente (REG_DEV = 7'h54)
//   10. NACK durante transferencia de datos (bloque 1 protegido con PRE=1)
//   11. EEPROM ocupada durante t_WR (no_twr_wait=1 + ACK polling NACK -> ACK)
//   12. Timeout de bus (SCL forzada a 0 externamente -> timeout_error + liberacion)
//   13. Reset en mitad de operacion (retorno a idle + persistencia EEPROM intacta)
//   14. Recuperacion limpia tras error (clear_err + nueva escritura/lectura OK)
//   15. Dos operaciones consecutivas sin interferencia
//   16. Bytes no escritos leen 0xFF
//   17. Verificacion de periodo/frecuencia de SCL (100 kHz nominal = 10000 ns)
//   18. Verificacion de ausencia de contencion en SDA durante toda la sim
//   19. Verificacion de ausencia de deadlock (watchdog global)
// ============================================================================
module tb_perip_i2c;
    localparam integer CLK_HZ         = 40_000_000;
    localparam integer I2C_HZ         = 100_000;
    localparam integer T_WR_CYCLES    = 12_000;   // 300 us en sim (> T_WR_NS=250 us)
    localparam integer TIMEOUT_CYCLES = 25_000;   // 625 us en sim (> max transaccion ~390 us)
    localparam integer T_WR_NS        = 250_000;  // 250 us (~2.5 tramas ACK_POLL @ 100 kHz)

    // Offsets CSR
    localparam [4:0] REG_CTRL  = 5'h00,
                     REG_ADDR  = 5'h04,
                     REG_WDATA = 5'h08,
                     REG_RDATA = 5'h0C,
                     REG_DEV   = 5'h10,
                     REG_ID    = 5'h14;

    // Comandos
    localparam [3:0] CMD_WRITE_BYTE     = 4'd1,
                     CMD_READ_BYTE      = 4'd2,
                     CMD_SEQ_READ_START = 4'd3,
                     CMD_SEQ_READ_NEXT  = 4'd4,
                     CMD_SEQ_READ_LAST  = 4'd5,
                     CMD_PAGE_WR_START  = 4'd6,
                     CMD_PAGE_WR_NEXT   = 4'd7,
                     CMD_PAGE_WR_STOP   = 4'd8,
                     CMD_ACK_POLL       = 4'd9;

    // Reloj 40 MHz (periodo 25 ns)
    reg clk = 1'b0;
    always #12.5 clk = ~clk;

    reg         resetn = 1'b0;
    reg         cs     = 1'b0;
    reg  [4:0]  addr   = 5'd0;
    reg         rd     = 1'b0;
    reg         wr     = 1'b0;
    reg  [31:0] d_in   = 32'd0;
    wire [31:0] d_out;

    // Bus I2C open-drain con pull-ups y fuerza externa para prueba de timeout
    tri1 sda;
    tri1 scl;
    reg  force_scl_low = 1'b0;
    assign scl = force_scl_low ? 1'b0 : 1'bz;

    reg  eeprom_pre  = 1'b0;
    reg  eeprom_mode = 1'b1; // 1 = multibyte 4 bytes
    wire eeprom_busy_wr;

    perip_i2c #(
        .CLK_HZ         (CLK_HZ),
        .I2C_HZ         (I2C_HZ),
        .T_WR_CYCLES    (T_WR_CYCLES),
        .TIMEOUT_CYCLES (TIMEOUT_CYCLES)
    ) dut (
        .clk    (clk),
        .resetn (resetn),
        .cs     (cs),
        .addr   (addr),
        .rd     (rd),
        .wr     (wr),
        .d_in   (d_in),
        .d_out  (d_out),
        .sda    (sda),
        .scl    (scl)
    );

    st24c04_model #(
        .T_WR_NS (T_WR_NS)
    ) u_eeprom (
        .sda     (sda),
        .scl     (scl),
        .pre     (eeprom_pre),
        .mode    (eeprom_mode),
        .busy_wr (eeprom_busy_wr)
    );

    // ------------------------------------------------------------------------
    // Contadores PASS/FAIL y monitores continuos (contencion SDA y periodo SCL)
    // ------------------------------------------------------------------------
    integer pass_cnt = 0;
    integer fail_cnt = 0;
    integer sda_contention_cnt = 0;

    task automatic check_cond(input bit cond, input string msg);
        begin
            if (cond) begin
                pass_cnt = pass_cnt + 1;
                $display("[PASS] %s", msg);
            end else begin
                fail_cnt = fail_cnt + 1;
                $display("[FAIL] %s (t=%0t ns)", msg, $time);
            end
        end
    endtask

    // Monitor 18: deteccion continua de contencion en SDA (1'bx tras reset)
    always @(sda) begin
        if (resetn && (sda === 1'bx)) begin
            sda_contention_cnt = sda_contention_cnt + 1;
            $display("[ERROR] Contencion detectada en SDA (x) en t=%0t ns", $time);
        end
    end

    // Monitor 17: medicion del periodo de SCL durante transferencias normales
    realtime last_scl_rise = 0.0;
    realtime scl_period_ns = 0.0;
    integer  scl_samples   = 0;
    integer  scl_bad_cnt   = 0;
    reg      measure_scl   = 1'b0;

    always @(posedge scl) begin
        if (resetn && measure_scl && !force_scl_low) begin
            if (last_scl_rise > 0.0) begin
                scl_period_ns = $realtime - last_scl_rise;
                // Solo considerar pulsos consecutivos dentro de un mismo byte (< 15 us)
                if (scl_period_ns < 15000.0) begin
                    scl_samples = scl_samples + 1;
                    // Nominal 10000 ns (100 kHz), tolerancia +-5%
                    if (scl_period_ns < 9500.0 || scl_period_ns > 10500.0) begin
                        scl_bad_cnt = scl_bad_cnt + 1;
                        $display("[WARN] Periodo SCL fuera de rango: %0.2f ns", scl_period_ns);
                    end
                end
            end
            last_scl_rise = $realtime;
        end
    end

    // ------------------------------------------------------------------------
    // Helpers MMIO
    // ------------------------------------------------------------------------
    task automatic csr_write(input [4:0] a, input [31:0] v);
        begin
            @(negedge clk);
            cs   = 1'b1;
            addr = a;
            wr   = 1'b1;
            rd   = 1'b0;
            d_in = v;
            @(posedge clk);
            @(negedge clk);
            cs   = 1'b0;
            wr   = 1'b0;
        end
    endtask

    task automatic csr_read(input [4:0] a, output [31:0] v);
        begin
            @(negedge clk);
            cs   = 1'b1;
            addr = a;
            rd   = 1'b1;
            wr   = 1'b0;
            @(posedge clk);
            #1;
            v = d_out;
            @(negedge clk);
            cs   = 1'b0;
            rd   = 1'b0;
        end
    endtask

    task automatic wait_not_busy(output [31:0] st, input integer max_polls);
        integer p;
        begin
            p = 0;
            st = 32'h1;
            while ((st[0] == 1'b1) && (p < max_polls)) begin
                csr_read(REG_CTRL, st);
                p = p + 1;
            end
        end
    endtask

    task automatic eeprom_write_byte(input [8:0] a, input [7:0] val, input [31:0] flags, output [31:0] st);
        begin
            csr_write(REG_ADDR,  {23'd0, a});
            csr_write(REG_WDATA, {24'd0, val});
            csr_write(REG_CTRL,  flags | {28'd0, CMD_WRITE_BYTE});
            wait_not_busy(st, 50000);
        end
    endtask

    task automatic eeprom_read_byte(input [8:0] a, input [31:0] flags, output [7:0] val, output [31:0] st);
        reg [31:0] rd_tmp;
        begin
            csr_write(REG_ADDR, {23'd0, a});
            csr_write(REG_CTRL, flags | {28'd0, CMD_READ_BYTE});
            wait_not_busy(st, 50000);
            csr_read(REG_RDATA, rd_tmp);
            val = rd_tmp[7:0];
        end
    endtask

    // ------------------------------------------------------------------------
    // Secuencia principal de pruebas (19 casos)
    // ------------------------------------------------------------------------
    reg [31:0] st, st_tmp;
    reg [7:0]  rb0, rb1, rb2, rb3;
    integer    polls;

    initial begin
        $dumpfile("logs/tb_perip_i2c.vcd");
        $dumpvars(0, tb_perip_i2c);

        // Reset inicial
        resetn = 1'b0;
        repeat (8) @(negedge clk);
        resetn = 1'b1;
        repeat (4) @(posedge clk);

        // CASO 01: Estado inicial tras reset
        csr_read(REG_CTRL, st);
        check_cond((st[0] === 1'b0) && (st[1] === 1'b0) && (st[2] === 1'b0) && (st[3] === 1'b0),
                   "01. Estado inicial tras reset (idle, busy=0, sin errores)");

        // CASO 02: SDA y SCL liberadas en reposo (pull-up = 1)
        check_cond((sda === 1'b1) && (scl === 1'b1) && (dut.sda_oe === 1'b0) && (dut.scl_oe === 1'b0),
                   "02. SDA y SCL liberadas en reposo (Hi-Z + pull-up = 1)");

        // CASO 16 (previo a escribir): Bytes no escritos leen 0xFF
        measure_scl = 1'b1;
        eeprom_read_byte(9'h077, 32'd0, rb0, st);
        eeprom_read_byte(9'h188, 32'd0, rb1, st);
        check_cond((st[1] === 1'b0) && (rb0 === 8'hFF) && (rb1 === 8'hFF),
                   "16. Bytes no escritos (0x077 y 0x188) devuelven 0xFF");

        // CASO 03: Escritura y lectura de 1 byte en bloque 0 (0x025)
        eeprom_write_byte(9'h025, 8'h5A, 32'd0, st);
        eeprom_read_byte(9'h025, 32'd0, rb0, st);
        check_cond((st[1] === 1'b0) && (rb0 === 8'h5A),
                   "03. Escritura y lectura de 1 byte en bloque 0 (0x025 = 0x5A)");

        // CASO 04: Fronteras bloque 0 (0x000 y 0x0FF)
        eeprom_write_byte(9'h000, 8'hA1, 32'd0, st);
        eeprom_write_byte(9'h0FF, 8'hB2, 32'd0, st);
        eeprom_read_byte(9'h000, 32'd0, rb0, st);
        eeprom_read_byte(9'h0FF, 32'd0, rb1, st);
        check_cond((rb0 === 8'hA1) && (rb1 === 8'hB2),
                   "04. Fronteras bloque 0 (0x000=0xA1, 0x0FF=0xB2)");

        // CASO 05: Fronteras bloque 1 (0x100 y 0x1FF)
        eeprom_write_byte(9'h100, 8'hC3, 32'd0, st);
        eeprom_write_byte(9'h1FF, 8'hD4, 32'd0, st);
        eeprom_read_byte(9'h100, 32'd0, rb0, st);
        eeprom_read_byte(9'h1FF, 32'd0, rb1, st);
        check_cond((rb0 === 8'hC3) && (rb1 === 8'hD4),
                   "05. Fronteras bloque 1 (0x100=0xC3, 0x1FF=0xD4)");

        // CASO 06: Acceso a ambos bloques sin aliasing (0x010 vs 0x110)
        eeprom_write_byte(9'h010, 8'h11, 32'd0, st);
        eeprom_write_byte(9'h110, 8'h99, 32'd0, st);
        eeprom_read_byte(9'h010, 32'd0, rb0, st);
        eeprom_read_byte(9'h110, 32'd0, rb1, st);
        check_cond((rb0 === 8'h11) && (rb1 === 8'h99),
                   "06. Ambos bloques independientes sin aliasing (0x010=0x11, 0x110=0x99)");

        // CASO 07: Lectura secuencial (4 bytes cruzando frontera 0x0FE -> 0x101)
        eeprom_write_byte(9'h0FE, 8'hE1, 32'd0, st);
        // 0x0FF ya tiene 0xB2, 0x100 ya tiene 0xC3
        eeprom_write_byte(9'h101, 8'hF4, 32'd0, st);

        csr_write(REG_ADDR, 32'h0FE);
        csr_write(REG_CTRL, {28'd0, CMD_SEQ_READ_START});
        wait_not_busy(st, 50000);
        csr_read(REG_RDATA, st); rb0 = st[7:0];

        csr_write(REG_CTRL, {28'd0, CMD_SEQ_READ_NEXT});
        wait_not_busy(st, 50000);
        csr_read(REG_RDATA, st); rb1 = st[7:0];

        csr_write(REG_CTRL, {28'd0, CMD_SEQ_READ_NEXT});
        wait_not_busy(st, 50000);
        csr_read(REG_RDATA, st); rb2 = st[7:0];

        csr_write(REG_CTRL, {28'd0, CMD_SEQ_READ_LAST});
        wait_not_busy(st, 50000);
        csr_read(REG_RDATA, st); rb3 = st[7:0];

        check_cond((rb0 === 8'hE1) && (rb1 === 8'hB2) && (rb2 === 8'hC3) && (rb3 === 8'hF4),
                   "07. Lectura secuencial 4B cruzando 0x0FE..0x101 (E1,B2,C3,F4)");

        // CASO 08: Escritura multibyte (4 B, mode=1) cruzando frontera de pagina
        // Empezando en 0x032 (dentro de pagina 0x030..0x033): escribe 4 bytes ->
        // debe escribir 0x032=0x10, 0x033=0x20, wrap a 0x030=0x30, 0x031=0x40
        // y NO modificar 0x034 (debe seguir 0xFF).
        csr_write(REG_ADDR,  32'h032);
        csr_write(REG_WDATA, 32'h10);
        csr_write(REG_CTRL,  {28'd0, CMD_PAGE_WR_START});
        wait_not_busy(st, 50000);

        csr_write(REG_WDATA, 32'h20);
        csr_write(REG_CTRL,  {28'd0, CMD_PAGE_WR_NEXT});
        wait_not_busy(st, 50000);

        csr_write(REG_WDATA, 32'h30);
        csr_write(REG_CTRL,  {28'd0, CMD_PAGE_WR_NEXT});
        wait_not_busy(st, 50000);

        csr_write(REG_WDATA, 32'h40);
        csr_write(REG_CTRL,  {28'd0, CMD_PAGE_WR_STOP});
        wait_not_busy(st, 50000);

        eeprom_read_byte(9'h030, 32'd0, rb0, st);
        eeprom_read_byte(9'h031, 32'd0, rb1, st);
        eeprom_read_byte(9'h032, 32'd0, rb2, st);
        eeprom_read_byte(9'h033, 32'd0, rb3, st);
        check_cond((rb0 === 8'h30) && (rb1 === 8'h40) && (rb2 === 8'h10) && (rb3 === 8'h20) &&
                   (u_eeprom.mem[9'h034] === 8'hFF),
                   "08. Escritura multibyte 4B con wrap en frontera de pagina (0x030..0x033)");

        // CASO 09: NACK de direccion I2C inexistente (REG_DEV=7'h54, use_custom_dev=1)
        csr_write(REG_DEV, 32'h54);
        eeprom_read_byte(9'h000, 32'h40, rb0, st); // bit6 = use_custom_dev
        check_cond((st[1] === 1'b1) && (st[7:5] === 3'd1) && (st[0] === 1'b0),
                   "09. NACK ante direccion I2C inexistente (ack_error=1, err_stage=DEV_WR)");

        // CASO 10: NACK durante transferencia (escritura en bloque 1 con PRE=1)
        eeprom_pre = 1'b1;
        eeprom_write_byte(9'h120, 8'h77, 32'd0, st);
        eeprom_pre = 1'b0;
        check_cond((st[1] === 1'b1) && (st[7:5] === 3'd3) && (u_eeprom.mem[9'h120] === 8'hFF),
                   "10. NACK durante transferencia de datos (PRE=1 -> err_stage=DATA_WR, mem intacta)");

        // CASO 11: EEPROM ocupada durante t_WR (no_twr_wait=1 -> ACK_POLL NACK y luego ACK)
        eeprom_write_byte(9'h040, 8'h6E, 32'h20, st); // bit5 = no_twr_wait
        // Inmediatamente lanzar ACK_POLL: EEPROM esta en T_WR_NS=5000 ns -> debe NACK
        csr_write(REG_ADDR, 32'h040);
        csr_write(REG_CTRL, {28'd0, CMD_ACK_POLL});
        wait_not_busy(st, 50000);
        // Debe haber recibido NACK mientras eeprom_busy_wr estaba activo
        if (st[1] !== 1'b1) begin
            check_cond(1'b0, "11a. EEPROM ocupada en t_WR debio devolver NACK en ACK_POLL inmediato");
        end else begin
            // Esperar a que termine t_WR mediante polling real hasta obtener ACK
            polls = 0;
            while ((st[1] === 1'b1) && (polls < 20)) begin
                csr_write(REG_CTRL, {28'd0, CMD_ACK_POLL});
                wait_not_busy(st, 50000);
                polls = polls + 1;
            end
            eeprom_read_byte(9'h040, 32'd0, rb0, st);
            check_cond((st[1] === 1'b0) && (polls >= 1) && (rb0 === 8'h6E),
                       "11. EEPROM busy en t_WR: NACK inmediato y recuperacion por ACK polling (0x040=0x6E)");
        end

        // CASO 12: Timeout de bus (forzar SCL bajo durante transferencia)
        measure_scl = 1'b0;
        csr_write(REG_ADDR, 32'h050);
        csr_write(REG_CTRL, {28'd0, CMD_READ_BYTE});
        repeat (50) @(posedge clk);
        force_scl_low = 1'b1;
        wait_not_busy(st, 100000);
        force_scl_low = 1'b0;
        repeat (10) @(posedge clk);
        check_cond((st[2] === 1'b1) && (st[0] === 1'b0) && (dut.sda_oe === 1'b0) && (dut.scl_oe === 1'b0),
                   "12. Timeout de bus ante SCL bloqueada (timeout_error=1 y lineas liberadas)");

        // CASO 14: Recuperacion limpia tras error (clear_err + escritura/lectura exitosa)
        csr_write(REG_CTRL, 32'h10); // bit4 = clear_err
        csr_read(REG_CTRL, st);
        eeprom_write_byte(9'h050, 8'h88, 32'd0, st_tmp);
        eeprom_read_byte(9'h050, 32'd0, rb0, st);
        check_cond((st[1] === 1'b0) && (st[2] === 1'b0) && (rb0 === 8'h88),
                   "14. Recuperacion tras error con clear_err y nueva operacion exitosa (0x050=0x88)");

        // CASO 13: Reset en mitad de operacion (controlador vuelve a idle y EEPROM persiste)
        csr_write(REG_ADDR, 32'h060);
        csr_write(REG_WDATA, 8'hAA);
        csr_write(REG_CTRL, {28'd0, CMD_WRITE_BYTE});
        repeat (600) @(posedge clk); // En plena trama I2C
        resetn = 1'b0;
        repeat (6) @(negedge clk);
        resetn = 1'b1;
        repeat (4) @(posedge clk);
        csr_read(REG_CTRL, st);
        eeprom_read_byte(9'h025, 32'd0, rb0, st_tmp); // 0x025 fue escrito en Caso 03 (0x5A)
        check_cond((st[0] === 1'b0) && (dut.sda_oe === 1'b0) && (dut.scl_oe === 1'b0) && (rb0 === 8'h5A),
                   "13. Reset en mitad de operacion: retorno limpio a idle y EEPROM persistente (0x025=0x5A)");

        // CASO 15: Dos operaciones consecutivas sin interferencia
        eeprom_write_byte(9'h061, 8'h3C, 32'd0, st);
        eeprom_write_byte(9'h161, 8'hC3, 32'd0, st);
        eeprom_read_byte(9'h061, 32'd0, rb0, st);
        eeprom_read_byte(9'h161, 32'd0, rb1, st);
        check_cond((rb0 === 8'h3C) && (rb1 === 8'hC3),
                   "15. Dos operaciones consecutivas bloque 0 y bloque 1 sin interferencia");

        // CASO 17: Verificacion de periodo/frecuencia de SCL
        check_cond((scl_samples >= 20) && (scl_bad_cnt == 0),
                   "17. Frecuencia/periodo SCL 100 kHz verificado dentro de tolerancia");

        // CASO 18: Ausencia total de contencion en SDA
        check_cond(sda_contention_cnt == 0,
                   "18. Ausencia de contencion en SDA durante toda la simulacion");

        // CASO 19: Ausencia de deadlock (llegada normal al cierre)
        check_cond(1'b1,
                   "19. Ausencia de deadlock (simulacion completada antes del watchdog)");

        $display("============================================================");
        $display("RESUMEN tb_perip_i2c: PASS=%0d, FAIL=%0d (muestras SCL=%0d)",
                 pass_cnt, fail_cnt, scl_samples);
        $display("============================================================");
        if (fail_cnt != 0) begin
            $fatal(1, "FAIL [tb_perip_i2c]: %0d pruebas fallaron", fail_cnt);
        end
        $display("PASS [tb_perip_i2c]: Todas las pruebas superadas.");
        $finish;
    end

    // Watchdog global (Caso 19)
    initial begin
        #50_000_000; // 50 ms simulados
        $fatal(1, "FAIL [tb_perip_i2c]: Watchdog global excedido (posible deadlock)");
    end
endmodule
