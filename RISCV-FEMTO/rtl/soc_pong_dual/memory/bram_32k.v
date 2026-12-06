`timescale 1ns/1ps
// ============================================================================
// bram_32k.v - Memoria BSRAM interna de 32 KiB (8192 x 32 bits)
//
// Organizacion:
//   - 4 bancos independientes de 8 bits (8192 x 8 bits cada uno) para
//     garantizar inferencia de bloques BSRAM reales (primitiva SP de Gowin)
//     en Yosys (synth_gowin -family gw2a) soportando escritura por byte
//     (mem_wmask[3:0]) y evitando sintesis en LUTs o flip-flops.
//   - Rango direccionado: 0x0000_0000 .. 0x0000_7FFF (32,768 bytes).
//   - Latencia de lectura: 1 ciclo sincrono (compatible con FemtoRV32).
//   - Inicializacion: 4 archivos .hex por banco de byte generados por
//     scripts/bin2hex.py (--lanes-prefix).
// ============================================================================
module bram_32k #(
    parameter integer MEM_WORDS    = 8192,
    parameter integer ADDR_BITS    = 13,
    parameter         INIT_FILE_B0 = "",
    parameter         INIT_FILE_B1 = "",
    parameter         INIT_FILE_B2 = "",
    parameter         INIT_FILE_B3 = ""
) (
    input  wire        clk,
    input  wire        cs,
    input  wire [31:0] mem_addr,
    input  wire        mem_rstrb,
    input  wire [31:0] mem_wdata,
    input  wire [3:0]  mem_wmask,
    output wire [31:0] mem_rdata
);
    wire [ADDR_BITS-1:0] word_addr = mem_addr[ADDR_BITS+1:2];

    wire [3:0] we = {4{cs}} & mem_wmask;
    wire       en = cs & (mem_rstrb | (|mem_wmask));

    reg [7:0] mem0 [0:MEM_WORDS-1];
    reg [7:0] mem1 [0:MEM_WORDS-1];
    reg [7:0] mem2 [0:MEM_WORDS-1];
    reg [7:0] mem3 [0:MEM_WORDS-1];

    reg [7:0] rdata0;
    reg [7:0] rdata1;
    reg [7:0] rdata2;
    reg [7:0] rdata3;

    initial begin
        if (INIT_FILE_B0 != "") $readmemh(INIT_FILE_B0, mem0);
        if (INIT_FILE_B1 != "") $readmemh(INIT_FILE_B1, mem1);
        if (INIT_FILE_B2 != "") $readmemh(INIT_FILE_B2, mem2);
        if (INIT_FILE_B3 != "") $readmemh(INIT_FILE_B3, mem3);
    end

    // Banco 0: bits [7:0]
    always @(posedge clk) begin
        if (en) begin
            if (we[0])
                mem0[word_addr] <= mem_wdata[7:0];
            rdata0 <= mem0[word_addr];
        end
    end

    // Banco 1: bits [15:8]
    always @(posedge clk) begin
        if (en) begin
            if (we[1])
                mem1[word_addr] <= mem_wdata[15:8];
            rdata1 <= mem1[word_addr];
        end
    end

    // Banco 2: bits [23:16]
    always @(posedge clk) begin
        if (en) begin
            if (we[2])
                mem2[word_addr] <= mem_wdata[23:16];
            rdata2 <= mem2[word_addr];
        end
    end

    // Banco 3: bits [31:24]
    always @(posedge clk) begin
        if (en) begin
            if (we[3])
                mem3[word_addr] <= mem_wdata[31:24];
            rdata3 <= mem3[word_addr];
        end
    end

    assign mem_rdata = {rdata3, rdata2, rdata1, rdata0};

endmodule
