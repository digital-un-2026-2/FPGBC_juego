`timescale 1ns/1ps
// ============================================================================
// tb_cpu_mem.v - Testbench de Etapa 2: FemtoRV32 + BSRAM interna 32 KiB
//
// Reloj: 40 MHz (periodo 25 ns -> semiperiodo 12.5 ns).
// Verifica:
//   1. Salida limpia de reset activo en bajo y arranque en PC = 0x0000_0000.
//   2. Ejecucion real de instrucciones RV32I desde la BSRAM de 32 KiB.
//   3. Cero fallos de bus (bus_fault == 0) y cero escrituras en zona CODE_ROM
//      (0x0000_0000 .. 0x0000_5FFF).
//   4. Lectura directa del bloque de resultados en los 4 bancos de BSRAM
//      (0x0000_7800 .. 0x0000_781F) y validacion de cada campo esperado.
//   5. Reset en caliente (warm reset): verifica que .data y .bss se restauran
//      correctamente y que el firmware vuelve a superar todas las pruebas.
// ============================================================================
module tb_cpu_mem;
    localparam real CLK_HALF_NS = 12.5; // 40 MHz exacto (T = 25 ns)

    reg         clk    = 1'b0;
    reg         resetn = 1'b0;
    wire [31:0] status_out;
    wire        bus_fault;

    always #(CLK_HALF_NS) clk = ~clk;

    cpu_mem_top dut (
        .clk        (clk),
        .resetn     (resetn),
        .status_out (status_out),
        .bus_fault  (bus_fault)
    );

    // Contadores de ejecucion y monitoreo en vivo
    integer cycle_cnt   = 0;
    integer fetch_cnt   = 0;
    integer ram_wr_cnt  = 0;
    integer ram_rd_cnt  = 0;
    reg     first_fetch_seen = 1'b0;

    always @(posedge clk) begin
        if (resetn) begin
            cycle_cnt <= cycle_cnt + 1;

            // FETCH_INSTR en femtorv32_quark_un_irq.v corresponde a state == 4'b0001
            if (dut.u_cpu.state == 4'b0001 && dut.mem_rstrb) begin
                fetch_cnt <= fetch_cnt + 1;
                if (!first_fetch_seen) begin
                    first_fetch_seen <= 1'b1;
                    if (dut.mem_addr !== 32'h0000_0000) begin
                        $display("FAIL: Primer fetch fuera de 0x00000000: PC=0x%08h", dut.mem_addr);
                        $fatal(1);
                    end
                    $display("[INFO] Primer fetch tras reset en PC = 0x%08h (ciclo %0d)", dut.mem_addr, cycle_cnt);
                end
            end

            // Monitoreo de lecturas de datos (EXECUTE con mem_rstrb)
            if (dut.u_cpu.state == 4'b0100 && dut.mem_rstrb && dut.bram_sel) begin
                ram_rd_cnt <= ram_rd_cnt + 1;
            end

            // Monitoreo de escrituras en BSRAM y proteccion de CODE_ROM
            if (dut.mem_wr && dut.bram_sel) begin
                ram_wr_cnt <= ram_wr_cnt + 1;
                if (dut.mem_addr < 32'h0000_6000) begin
                    $display("FAIL: Escritura ilegal en zona CODE_ROM: addr=0x%08h wmask=%b",
                             dut.mem_addr, dut.mem_wmask);
                    $fatal(1);
                end
            end

            if (bus_fault) begin
                $display("FAIL: bus_fault activado en ciclo %0d (addr=0x%08h, PC=0x%08h)",
                         cycle_cnt, dut.mem_addr, dut.u_cpu.PC);
                $fatal(1);
            end
        end
    end

    // Funcion auxiliar para leer una palabra de 32 bits directamente de los 4 bancos BSRAM
    function [31:0] read_bram_word;
        input [12:0] waddr;
        begin
            read_bram_word = {
                dut.u_bram.mem3[waddr],
                dut.u_bram.mem2[waddr],
                dut.u_bram.mem1[waddr],
                dut.u_bram.mem0[waddr]
            };
        end
    endfunction

    task run_and_verify;
        input [8*24-1:0] label;
        integer wait_cycles;
        reg [31:0] r0, r1, r2, r3, r4, r5, r6, r7;
        begin
            resetn = 1'b0;
            repeat (10) @(negedge clk);
            first_fetch_seen = 1'b0;
            cycle_cnt        = 0;
            fetch_cnt        = 0;
            ram_wr_cnt       = 0;
            ram_rd_cnt       = 0;
            resetn = 1'b1;

            wait_cycles = 0;
            while (status_out == 32'h0000_0000 && wait_cycles < 200000) begin
                @(posedge clk);
                wait_cycles = wait_cycles + 1;
            end

            if (status_out == 32'h0000_0000) begin
                $display("FAIL [%0s]: Timeout esperando firma de finalizacion (PC=0x%08h)",
                         label, dut.u_cpu.PC);
                $fatal(1);
            end

            // Esperar un par de ciclos tras escribir status_out
            repeat (4) @(posedge clk);

            // Leer directamente el bloque de resultados en 0x0000_7800 (palabra 0x1E00 = 7680)
            r0 = read_bram_word(13'h1E00);
            r1 = read_bram_word(13'h1E01);
            r2 = read_bram_word(13'h1E02);
            r3 = read_bram_word(13'h1E03);
            r4 = read_bram_word(13'h1E04);
            r5 = read_bram_word(13'h1E05);
            r6 = read_bram_word(13'h1E06);
            r7 = read_bram_word(13'h1E07);

            $display("------------------------------------------------------------");
            $display("RESULTADOS [%0s]", label);
            $display("  status_out     = 0x%08h (esperado 0xC0DE003F)", status_out);
            $display("  bus_fault      = %b (esperado 0)", bus_fault);
            $display("  ciclos totales = %0d (%.2f us a 40 MHz)", cycle_cnt, cycle_cnt * 0.025);
            $display("  fetches instr  = %0d", fetch_cnt);
            $display("  BSRAM rd / wr  = %0d / %0d", ram_rd_cnt, ram_wr_cnt);
            $display("  [0x7800] MAGIC = 0x%08h (esperado 0x504F4E47)", r0);
            $display("  [0x7804] MASK  = 0x%08h (esperado 0x0000003F)", r1);
            $display("  [0x7808] SUM20 = %0d (esperado 210)", r2);
            $display("  [0x780C] BYTEW = 0x%08h (esperado 0x44802211)", r3);
            $display("  [0x7810] HALFW = 0x%08h (esperado 0xCAFE8001)", r4);
            $display("  [0x7814] CYCDL = %0d ciclos (rdcycle delta > 100)", r5);
            $display("  [0x7818] DATA  = 0x%08h (esperado 0x13579BE0)", r6);
            $display("  [0x781C] ERRS  = %0d (esperado 0)", r7);

            if (status_out !== 32'hC0DE003F) $fatal(1, "Firma status_out incorrecta");
            if (r0 !== 32'h504F4E47)         $fatal(1, "MAGIC incorrecto en BSRAM");
            if (r1 !== 32'h0000003F)         $fatal(1, "Mascara de pruebas incompleta");
            if (r2 !== 32'd210)              $fatal(1, "Suma recursiva/iterativa incorrecta");
            if (r3 !== 32'h44802211)         $fatal(1, "Escritura/lectura por byte incorrecta");
            if (r4 !== 32'hCAFE8001)         $fatal(1, "Escritura/lectura por media palabra incorrecta");
            if (r5 <= 32'd100)               $fatal(1, "Contador rdcycle invalido");
            if (r6 !== 32'h13579BE0)         $fatal(1, "Seccion .data no inicializada correctamente");
            if (r7 !== 32'd0)                $fatal(1, "Se reportaron errores internos");
            if (fetch_cnt < 50 || ram_wr_cnt < 20 || ram_rd_cnt < 10)
                $fatal(1, "Actividad de bus insuficiente");

            $display("PASS [%0s]: Todas las verificaciones de CPU + BSRAM 32 KiB superadas.", label);
        end
    endtask

    initial begin
        $dumpfile("simulation/results/tb_cpu_mem.vcd");
        $dumpvars(0, tb_cpu_mem);

        // Ejecucion 1: Arranque en frio
        run_and_verify("ARRANQUE EN FRIO");

        // Ejecucion 2: Reset en caliente (demuestra restauracion de .data y limpieza de .bss)
        run_and_verify("RESET EN CALIENTE");

        $display("============================================================");
        $display("ETAPA 2 SIMULACION: PASS COMPLETO (FRIO + RESET EN CALIENTE)");
        $display("============================================================");
        $finish;
    end
endmodule
