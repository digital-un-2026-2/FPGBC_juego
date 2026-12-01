`timescale 1ns/1ps
// ============================================================================
// cpu_mem_top.v - Integracion de Etapa 2: FemtoRV32 + BSRAM interna 32 KiB
//
// Mapa de memoria de Etapa 2:
//   0x0000_0000 .. 0x0000_7FFF : BSRAM 32 KiB (8192 palabras de 32 bits, R/W)
//   0x0043_0000                : Registro de estado/firma de prueba (32 bits, R/W)
//   Cualquier otra direccion   : Lectura = 0x0000_0000, escritura ignorada,
//                                activa pulso bus_fault.
//
// Nota: La CPU (rtl/cpu/femtorv32_quark_un_irq.v) se instancia intacta sin
//       modificaciones, con interrupt_request = 1'b0 y sin estados de espera.
// ============================================================================
module cpu_mem_top #(
    parameter integer MEM_WORDS    = 8192,
    parameter integer ADDR_BITS    = 13,
    parameter         INIT_FILE_B0 = "build/stage2/test_cpu_mem_b0.hex",
    parameter         INIT_FILE_B1 = "build/stage2/test_cpu_mem_b1.hex",
    parameter         INIT_FILE_B2 = "build/stage2/test_cpu_mem_b2.hex",
    parameter         INIT_FILE_B3 = "build/stage2/test_cpu_mem_b3.hex"
) (
    input  wire        clk,
    input  wire        resetn,
    output reg  [31:0] status_out,
    output reg         bus_fault
);
    wire [31:0] mem_addr;
    wire [31:0] mem_wdata;
    wire [3:0]  mem_wmask;
    wire        mem_rstrb;
    wire        mem_wr = |mem_wmask;

    // Decodificador estricto de direcciones
    wire bram_sel   = (mem_addr[31:15] == 17'h00000);       // 0x0000_0000 .. 0x0000_7FFF
    wire status_sel = (mem_addr == 32'h0043_0000);          // Registro de estado/firma
    wire valid_sel  = bram_sel | status_sel;

    wire [31:0] bram_rdata;
    reg  [31:0] status_rdata;

    // Registro de estado/firma (escritura completa o por byte) y detector de fallo de bus
    always @(posedge clk) begin
        if (!resetn) begin
            status_out   <= 32'h0000_0000;
            status_rdata <= 32'h0000_0000;
            bus_fault    <= 1'b0;
        end else begin
            if (status_sel && mem_wr) begin
                if (mem_wmask[0]) status_out[ 7: 0] <= mem_wdata[ 7: 0];
                if (mem_wmask[1]) status_out[15: 8] <= mem_wdata[15: 8];
                if (mem_wmask[2]) status_out[23:16] <= mem_wdata[23:16];
                if (mem_wmask[3]) status_out[31:24] <= mem_wdata[31:24];
            end
            if (status_sel && mem_rstrb) begin
                status_rdata <= status_out;
            end
            if ((mem_rstrb || mem_wr) && !valid_sel) begin
                bus_fault <= 1'b1;
            end
        end
    end

    // Registro del selector de lectura (latencia 1 ciclo alineada con BSRAM)
    reg bram_sel_q;
    reg status_sel_q;
    always @(posedge clk) begin
        if (!resetn) begin
            bram_sel_q   <= 1'b0;
            status_sel_q <= 1'b0;
        end else if (mem_rstrb) begin
            bram_sel_q   <= bram_sel;
            status_sel_q <= status_sel;
        end
    end

    wire [31:0] mem_rdata = bram_sel_q   ? bram_rdata   :
                            status_sel_q ? status_rdata :
                                           32'h0000_0000;

    // Procesador FemtoRV32 Quark UN IRQ (intacto de Fuente C)
    FemtoRV32 #(
        .RESET_ADDR(32'h0000_0000),
        .ADDR_WIDTH(24)
    ) u_cpu (
        .clk               (clk),
        .reset             (resetn),
        .mem_addr          (mem_addr),
        .mem_wdata         (mem_wdata),
        .mem_wmask         (mem_wmask),
        .mem_rdata         (mem_rdata),
        .mem_rstrb         (mem_rstrb),
        .mem_rbusy         (1'b0),
        .mem_wbusy         (1'b0),
        .interrupt_request (1'b0)
    );

    // Memoria BSRAM interna de 32 KiB (4 bancos x 8192 x 8 bits)
    bram_32k #(
        .MEM_WORDS    (MEM_WORDS),
        .ADDR_BITS    (ADDR_BITS),
        .INIT_FILE_B0 (INIT_FILE_B0),
        .INIT_FILE_B1 (INIT_FILE_B1),
        .INIT_FILE_B2 (INIT_FILE_B2),
        .INIT_FILE_B3 (INIT_FILE_B3)
    ) u_bram (
        .clk       (clk),
        .cs        (bram_sel),
        .mem_addr  (mem_addr),
        .mem_rstrb (mem_rstrb),
        .mem_wdata (mem_wdata),
        .mem_wmask (mem_wmask),
        .mem_rdata (bram_rdata)
    );

endmodule
