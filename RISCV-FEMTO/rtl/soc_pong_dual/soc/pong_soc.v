`timescale 1ns/1ps
// ============================================================================
// pong_soc.v - SoC standalone RV32I en dominio de 40 MHz para PONG_RISCV
//
// Mapa de memoria:
//   0x0000_0000 .. 0x0000_7FFF : BSRAM interna 32 KiB (bram_32k)
//   0x0040_0000 .. 0x0040_FFFF : UART 57600 8N1 con FIFOs RX 64B / TX 32B
//   0x0041_0000 .. 0x0041_FFFF : Botones FPGBC (8 ch con antirrebote)
//   0x0043_0000 .. 0x0043_FFFF : Sistema, ciclos, timer y estado MIPI
//   0x0050_0000 .. 0x0050_FFFF : Bus externo hacia perip_ppu (VIDEO.md)
//   Resto                      : Lee 0, ignora escritura, activa bus_fault
//
// Notas de integracion FPGBC:
//   - CPU femtorv32_quark_un_irq.v instanciada intacta (interrupt_request=0).
//   - link_oe fijo en 1'b0 para evitar contencion en SC (Pin 30) por GB Link.
// ============================================================================
module pong_soc #(
    parameter integer CLK_HZ            = 40_000_000,
    parameter integer BAUD              = 57_600,
    parameter integer DEBOUNCE_CYCLES   = 400_000,
    parameter integer TIMER_INIT_PERIOD = 666_666,
    parameter integer MEM_WORDS         = 8192,
    parameter integer ADDR_BITS         = 13,
    parameter         INIT_FILE_B0      = "",
    parameter         INIT_FILE_B1      = "",
    parameter         INIT_FILE_B2      = "",
    parameter         INIT_FILE_B3      = ""
) (
    input  wire        clk,
    input  wire        resetn,
    // UART GB Link
    input  wire        uart_rx,
    output wire        uart_tx,
    output wire        link_oe,
    // Botones FPGBC (activos en bajo)
    input  wire [7:0]  btn_n,
    // Interfaz hacia perip_ppu (dominio 40 MHz)
    output wire        ppu_cs,
    output wire [11:0] ppu_addr,
    output wire        ppu_rd,
    output wire        ppu_wr,
    output wire [31:0] ppu_wdata,
    output wire [3:0]  ppu_wmask,
    input  wire [31:0] ppu_rdata,
    input  wire        mipi_init_done_i,
    // Diagnostico
    output wire [31:0] status_out,
    output reg         bus_fault
);
    assign link_oe = 1'b0;

    wire rst = ~resetn;

    wire [31:0] mem_addr;
    wire [31:0] mem_wdata;
    wire [3:0]  mem_wmask;
    wire        mem_rstrb;
    wire        mem_wr = |mem_wmask;

    // Decodificador de direcciones estricto
    wire bram_sel = (mem_addr[31:15] == 17'h00000); // 0x0000_0000 .. 0x0000_7FFF
    wire uart_sel = (mem_addr[31:16] == 16'h0040);  // 0x0040_xxxx
    wire btn_sel  = (mem_addr[31:16] == 16'h0041);  // 0x0041_xxxx
    wire sys_sel  = (mem_addr[31:16] == 16'h0043);  // 0x0043_xxxx
    wire ppu_sel  = (mem_addr[31:16] == 16'h0050);  // 0x0050_xxxx
    wire valid_sel = bram_sel | uart_sel | btn_sel | sys_sel | ppu_sel;

    assign ppu_cs    = ppu_sel;
    assign ppu_addr  = mem_addr[11:0];
    assign ppu_rd    = mem_rstrb;
    assign ppu_wr    = mem_wr;
    assign ppu_wdata = mem_wdata;
    assign ppu_wmask = mem_wmask;

    wire [31:0] bram_rdata;
    wire [31:0] uart_dout;
    wire [31:0] btn_dout;
    wire [31:0] sys_dout;

    // Registro de seleccion de lectura (latencia 1 ciclo alineada con BSRAM/perifericos)
    reg bram_sel_q, uart_sel_q, btn_sel_q, sys_sel_q, ppu_sel_q;
    always @(posedge clk) begin
        if (rst) begin
            bram_sel_q <= 1'b0;
            uart_sel_q <= 1'b0;
            btn_sel_q  <= 1'b0;
            sys_sel_q  <= 1'b0;
            ppu_sel_q  <= 1'b0;
            bus_fault  <= 1'b0;
        end else begin
            if (mem_rstrb) begin
                bram_sel_q <= bram_sel;
                uart_sel_q <= uart_sel;
                btn_sel_q  <= btn_sel;
                sys_sel_q  <= sys_sel;
                ppu_sel_q  <= ppu_sel;
            end
            if ((mem_rstrb || mem_wr) && !valid_sel) begin
                bus_fault <= 1'b1;
            end
        end
    end

    wire [31:0] mem_rdata =
        bram_sel_q ? bram_rdata :
        uart_sel_q ? uart_dout  :
        btn_sel_q  ? btn_dout   :
        sys_sel_q  ? sys_dout   :
        ppu_sel_q  ? ppu_rdata  :
                     32'h0000_0000;

    // CPU FemtoRV32 Quark UN IRQ (archivo fuente intacto)
    FemtoRV32 #(
        .RESET_ADDR (32'h0000_0000),
        .ADDR_WIDTH (24)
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

    // BSRAM interna 32 KiB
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

    // Periferico UART 57600 8N1 con FIFOs
    perip_uart #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (BAUD)
    ) u_uart (
        .clk     (clk),
        .rst     (rst),
        .cs      (uart_sel),
        .addr    (mem_addr[4:0]),
        .rd      (mem_rstrb),
        .wr      (mem_wr),
        .d_in    (mem_wdata),
        .d_out   (uart_dout),
        .uart_rx (uart_rx),
        .uart_tx (uart_tx)
    );

    // Periferico de 8 botones con antirrebote
    perip_buttons #(
        .ACTIVE_LOW      (1),
        .DEBOUNCE_CYCLES (DEBOUNCE_CYCLES)
    ) u_buttons (
        .clk   (clk),
        .rst   (rst),
        .cs    (btn_sel),
        .addr  (mem_addr[4:0]),
        .rd    (mem_rstrb),
        .btn_i (btn_n),
        .d_out (btn_dout)
    );

    // Periferico de sistema y temporizador
    perip_timer_sys #(
        .TIMER_INIT_PERIOD (TIMER_INIT_PERIOD)
    ) u_timer_sys (
        .clk              (clk),
        .rst              (rst),
        .cs               (sys_sel),
        .addr             (mem_addr[4:0]),
        .rd               (mem_rstrb),
        .wr               (mem_wr),
        .d_in             (mem_wdata),
        .wmask            (mem_wmask),
        .d_out            (sys_dout),
        .mipi_init_done_i (mipi_init_done_i),
        .status_o         (status_out)
    );

endmodule
