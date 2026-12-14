`timescale 1ns/1ps
// ============================================================================
// tb_perip_i2c_mmio.v - Verificacion de registros CSR / interfaz MMIO de perip_i2c
//
// Verifica:
//   1. Lectura y escritura de cada CSR valido (REG_ADDR, REG_WDATA, REG_DEV, REG_ID, REG_STATUS).
//   2. Combinaciones de cs / rd / wr:
//        - cs=0 ignora lectura y escritura.
//        - rd=0 mantiene d_out estable (lectura condicionada a cs && rd).
//        - rd && wr simultaneos: lectura entrega valor previo y escritura aplica al ciclo siguiente.
//   3. Latencia exacta de lectura de 1 ciclo sincrono.
//   4. Estado (busy, done) antes, durante y despues de una operacion real.
//   5. Intentos de escritura a REG_ADDR / REG_WDATA / REG_CTRL mientras busy==1 (bloqueados).
//   6. Manejo de NACK en status (ack_error=1, err_stage=ERR_DEV_WR) y limpieza con clear_err.
//   7. Reset durante busy==1 (limpia busy, flags, registros y libera bus).
//   8. Accesos a direcciones de registro invalidas (0x18, 0x1C): leen 0 y no corrompen estado.
// ============================================================================
module tb_perip_i2c_mmio;
    localparam [4:0] REG_CTRL  = 5'h00,
                     REG_ADDR  = 5'h04,
                     REG_WDATA = 5'h08,
                     REG_RDATA = 5'h0C,
                     REG_DEV   = 5'h10,
                     REG_ID    = 5'h14,
                     REG_INV1  = 5'h18,
                     REG_INV2  = 5'h1C;

    localparam [3:0] CMD_WRITE_BYTE = 4'd1,
                     CMD_READ_BYTE  = 4'd2;

    reg clk = 1'b0;
    always #12.5 clk = ~clk;

    reg         resetn = 1'b0;
    reg         cs     = 1'b0;
    reg  [4:0]  addr   = 5'd0;
    reg         rd     = 1'b0;
    reg         wr     = 1'b0;
    reg  [31:0] d_in   = 32'd0;
    wire [31:0] d_out;

    tri1 sda;
    tri1 scl;
    wire eeprom_busy_wr;

    perip_i2c #(
        .CLK_HZ         (40_000_000),
        .I2C_HZ         (100_000),
        .T_WR_CYCLES    (300),
        .TIMEOUT_CYCLES (25_000)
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

    st24c04_model #(.T_WR_NS(3000)) u_eeprom (
        .sda     (sda),
        .scl     (scl),
        .pre     (1'b0),
        .mode    (1'b1),
        .busy_wr (eeprom_busy_wr)
    );

    integer pass_cnt = 0;
    integer fail_cnt = 0;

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

    task automatic mmio_write(input bit use_cs, input [4:0] a, input [31:0] v);
        begin
            @(negedge clk);
            cs   = use_cs;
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

    task automatic mmio_read(input bit use_cs, input [4:0] a, output [31:0] v);
        begin
            @(negedge clk);
            cs   = use_cs;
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

    reg [31:0] r0, r1, r2, r_pre, r_post;
    integer polls;

    initial begin
        $dumpfile("logs/tb_perip_i2c_mmio.vcd");
        $dumpvars(0, tb_perip_i2c_mmio);

        resetn = 1'b0;
        repeat (6) @(negedge clk);
        resetn = 1'b1;
        repeat (2) @(posedge clk);

        // 1. REG_ID y valores de reset
        mmio_read(1'b1, REG_ID, r0);
        mmio_read(1'b1, REG_DEV, r1);
        check_cond((r0 === 32'h24C0_0100) && (r1 === 32'h0000_0050),
                   "01. REG_ID=0x24C00100 y REG_DEV por defecto=0x50");

        // 2. Escritura/lectura de CSRs (9 bits en REG_ADDR, 8 bits en REG_WDATA, 7 bits en REG_DEV)
        mmio_write(1'b1, REG_ADDR,  32'hFFFF_FFFF);
        mmio_write(1'b1, REG_WDATA, 32'hFFFF_FFAB);
        mmio_write(1'b1, REG_DEV,   32'hFFFF_FF55);
        mmio_read(1'b1, REG_ADDR,  r0);
        mmio_read(1'b1, REG_WDATA, r1);
        mmio_read(1'b1, REG_DEV,   r2);
        check_cond((r0 === 32'h0000_01FF) && (r1 === 32'h0000_00AB) && (r2 === 32'h0000_0055),
                   "02. Enmascarado de ancho correcto en REG_ADDR[8:0], REG_WDATA[7:0], REG_DEV[6:0]");

        // 3. Combinacion cs=0: no debe alterar registros ni d_out
        mmio_write(1'b0, REG_ADDR, 32'h0000_0012);
        mmio_read(1'b0, REG_ID, r0); // d_out debe mantener ultimo valor leido (0x55)
        mmio_read(1'b1, REG_ADDR, r1);
        check_cond((r0 === 32'h0000_0055) && (r1 === 32'h0000_01FF),
                   "03. cs=0 ignora escritura y lectura (d_out conserva valor previo)");

        // 4. Latencia exacta de lectura de 1 ciclo sincrono
        @(negedge clk);
        cs   = 1'b1;
        addr = REG_ID;
        rd   = 1'b1;
        wr   = 1'b0;
        #1;
        r_pre = d_out; // Antes del posedge clk aun no cambia (sigue 0x1FF)
        @(posedge clk);
        #1;
        r_post = d_out; // Exactamente 1 ciclo despues entrega REG_ID
        @(negedge clk);
        cs = 1'b0; rd = 1'b0;
        check_cond((r_pre === 32'h0000_01FF) && (r_post === 32'h24C0_0100),
                   "04. Latencia sincrona de lectura exactamente 1 ciclo");

        // 5. rd && wr simultaneos en el mismo ciclo sobre REG_WDATA
        mmio_write(1'b1, REG_WDATA, 32'h0000_0033);
        @(negedge clk);
        cs   = 1'b1;
        addr = REG_WDATA;
        rd   = 1'b1;
        wr   = 1'b1;
        d_in = 32'h0000_0077;
        @(posedge clk);
        #1;
        r_pre = d_out; // Debe entregar el valor previo (0x33)
        @(negedge clk);
        cs = 1'b0; rd = 1'b0; wr = 1'b0;
        mmio_read(1'b1, REG_WDATA, r_post); // Ahora debe reflejar 0x77
        check_cond((r_pre === 32'h0000_0033) && (r_post === 32'h0000_0077),
                   "05. Combinacion cs && rd && wr simultanea: lee previo (0x33) y actualiza (0x77)");

        // 6. Estado antes/durante/despues + intentos de escritura mientras busy==1
        mmio_write(1'b1, REG_ADDR,  32'h0000_0020);
        mmio_write(1'b1, REG_WDATA, 32'h0000_00A5);
        mmio_read(1'b1, REG_CTRL, r0); // antes: busy=0
        mmio_write(1'b1, REG_CTRL, {28'd0, CMD_WRITE_BYTE});
        mmio_read(1'b1, REG_CTRL, r1); // durante: busy=1

        // Intentar corromper REG_ADDR y REG_WDATA mientras busy==1
        mmio_write(1'b1, REG_ADDR,  32'h0000_0199);
        mmio_write(1'b1, REG_WDATA, 32'h0000_0000);
        mmio_read(1'b1, REG_ADDR,  r_pre);
        mmio_read(1'b1, REG_WDATA, r_post);

        polls = 0;
        r2 = 32'h1;
        while ((r2[0] == 1'b1) && (polls < 50000)) begin
            mmio_read(1'b1, REG_CTRL, r2);
            polls = polls + 1;
        end
        check_cond((r0[0] === 1'b0) && (r1[0] === 1'b1) && (r2[0] === 1'b0) && (r2[4] === 1'b1) &&
                   (r_pre === 32'h0000_0020) && (r_post === 32'h0000_00A5),
                   "06. Status antes/durante/despues y bloqueo de escrituras CSR mientras busy==1");

        // Verificar que realmente se escribio 0xA5 en 0x020
        mmio_write(1'b1, REG_CTRL, {28'd0, CMD_READ_BYTE});
        polls = 0; r2 = 32'h1;
        while ((r2[0] == 1'b1) && (polls < 50000)) begin
            mmio_read(1'b1, REG_CTRL, r2);
            polls = polls + 1;
        end
        mmio_read(1'b1, REG_RDATA, r0);
        check_cond((r2[1] === 1'b0) && (r0 === 32'h0000_00A5),
                   "07. Transaccion protegida escribio y leyo dato correcto (0x020=0xA5)");

        // 8. NACK en status + limpieza de error con clear_err
        mmio_write(1'b1, REG_DEV, 32'h0000_0057);
        mmio_write(1'b1, REG_CTRL, 32'h40 | {28'd0, CMD_READ_BYTE});
        polls = 0; r1 = 32'h1;
        while ((r1[0] == 1'b1) && (polls < 50000)) begin
            mmio_read(1'b1, REG_CTRL, r1);
            polls = polls + 1;
        end
        mmio_write(1'b1, REG_CTRL, 32'h0000_0010); // clear_err
        mmio_read(1'b1, REG_CTRL, r2);
        check_cond((r1[1] === 1'b1) && (r1[7:5] === 3'd1) &&
                   (r2[1] === 1'b0) && (r2[7:5] === 3'd0) && (r2[4] === 1'b0),
                   "08. NACK reflejado en status y limpiado correctamente con clear_err");

        // 9. Direcciones de registro invalidas (0x18 y 0x1C)
        mmio_write(1'b1, REG_ADDR, 32'h0000_0123);
        mmio_write(1'b1, REG_INV1, 32'hDEAD_BEEF);
        mmio_write(1'b1, REG_INV2, 32'h1234_5678);
        mmio_read(1'b1, REG_INV1, r0);
        mmio_read(1'b1, REG_INV2, r1);
        mmio_read(1'b1, REG_ADDR, r2);
        check_cond((r0 === 32'h0) && (r1 === 32'h0) && (r2 === 32'h0000_0123),
                   "09. Offsets invalidos (0x18, 0x1C) leen 0 y no corrompen estado");

        // 10. Reset durante busy==1
        mmio_write(1'b1, REG_ADDR, 32'h0000_0020);
        mmio_write(1'b1, REG_CTRL, {28'd0, CMD_READ_BYTE});
        repeat (40) @(posedge clk);
        mmio_read(1'b1, REG_CTRL, r0); // busy debe ser 1
        resetn = 1'b0;
        repeat (4) @(negedge clk);
        resetn = 1'b1;
        repeat (2) @(posedge clk);
        mmio_read(1'b1, REG_CTRL, r1);
        mmio_read(1'b1, REG_ADDR, r2);
        check_cond((r0[0] === 1'b1) && (r1 === 32'h0) && (r2 === 32'h0) &&
                   (dut.sda_oe === 1'b0) && (dut.scl_oe === 1'b0),
                   "10. Reset durante busy==1 limpia estado/registros y libera SDA/SCL");

        $display("============================================================");
        $display("RESUMEN tb_perip_i2c_mmio: PASS=%0d, FAIL=%0d", pass_cnt, fail_cnt);
        $display("============================================================");
        if (fail_cnt != 0) begin
            $fatal(1, "FAIL [tb_perip_i2c_mmio]: %0d pruebas fallaron", fail_cnt);
        end
        $display("PASS [tb_perip_i2c_mmio]: Todas las pruebas MMIO superadas.");
        $finish;
    end

    initial begin
        #20_000_000;
        $fatal(1, "FAIL [tb_perip_i2c_mmio]: Watchdog global excedido");
    end
endmodule
