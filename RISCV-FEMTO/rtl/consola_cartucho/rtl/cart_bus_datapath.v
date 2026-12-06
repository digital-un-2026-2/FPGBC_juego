`timescale 1ns/1ps
// cart_bus_datapath.v - Camino de datos del puente Wishbone -> cartucho.
//
//  - reg_palabra : direccion de palabra (14 bits = 64 KB del bus del cartucho)
//  - cnt         : contador de byte 0..3 (bits bajos de la direccion)
//  - espera      : contador descendente de ciclos de espera
//  - reg_wdata/reg_sel : dato y mascara de bytes a escribir
//  - reg_rdata   : palabra leida; cada byte entra en su carril (little-endian)
//  - registro de salida: todas las senales que van a pines salen de flip-flops
//
// 'invertir' voltea el orden de los bits D0..D7 (por si el cableado real del
// LJ24SA quedo al reves; ver INSTRUCCIONES.md). Se aplica al leer y al escribir.
module cart_bus_datapath #(
    parameter [7:0] T_SETUP = 8'd2,
    parameter [7:0] T_WR    = 8'd6,
    parameter [7:0] T_HOLD  = 8'd2
) (
    input  wire        clk,
    input  wire        rst,
    // Wishbone
    input  wire [13:0] wb_adr,
    input  wire [31:0] wb_dat_w,
    input  wire [3:0]  wb_sel,
    output wire [31:0] wb_dat_r,
    // Configuracion (CSR)
    input  wire [7:0]  t_acc,
    input  wire        invertir,
    // Ordenes de la unidad de control
    input  wire cargar, inc_byte, ld_acc, ld_setup, ld_wr, ld_hold,
    input  wire dec_espera, tomar_byte,
    input  wire rd_n_c, wr_n_c, acceso_c, dir_lectura_c, oe_dato_c,
    // Banderas
    output wire z_espera,
    output wire ultimo_byte,
    output wire sel_byte,
    // Pines del cartucho
    output reg  [15:0] cart_a,
    input  wire [7:0]  cart_d_i,
    output reg  [7:0]  cart_d_o,
    output reg         cart_d_oe,
    output reg         cart_rd_n,
    output reg         cart_wr_n,
    output reg         cart_cs_n,
    output reg         cart_dir
);
    reg [13:0] reg_palabra;
    reg [1:0]  cnt;
    reg [7:0]  espera;
    reg [31:0] reg_wdata;
    reg [3:0]  reg_sel;
    reg [31:0] reg_rdata;

    function [7:0] voltear(input [7:0] b);
        voltear = {b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]};
    endfunction

    // Banderas para la unidad de control
    assign z_espera    = (espera == 8'd0);
    assign ultimo_byte = (cnt == 2'd3);
    assign sel_byte    = reg_sel[cnt];
    assign wb_dat_r    = reg_rdata;

    // Byte a escribir segun cnt
    wire [7:0] byte_w = cnt == 2'd0 ? reg_wdata[7:0]   :
                        cnt == 2'd1 ? reg_wdata[15:8]  :
                        cnt == 2'd2 ? reg_wdata[23:16] : reg_wdata[31:24];
    wire [15:0] dir_byte = {reg_palabra, cnt};
    // /CS del conector: activo en 0xA000-0xBFFF (RAM/FRAM del cartucho)
    wire cs_ram = (dir_byte[15:13] == 3'b101);
    // Dato de entrada sincronizado (los pines vienen de otro chip)
    reg [7:0] d_sinc;

    always @(posedge clk) begin
        if (rst) begin
            reg_palabra <= 0; cnt <= 0; espera <= 0;
            reg_wdata <= 0; reg_sel <= 0; reg_rdata <= 0;
        end else begin
            if (cargar) begin
                reg_palabra <= wb_adr;
                reg_wdata   <= wb_dat_w;
                reg_sel     <= wb_sel;
                cnt         <= 2'd0;
            end else if (inc_byte)
                cnt <= cnt + 2'd1;

            if      (ld_acc)     espera <= t_acc;
            else if (ld_setup)   espera <= T_SETUP;
            else if (ld_wr)      espera <= T_WR;
            else if (ld_hold)    espera <= T_HOLD;
            else if (dec_espera && espera != 0) espera <= espera - 8'd1;

            if (tomar_byte) begin
                case (cnt)
                    2'd0: reg_rdata[7:0]   <= invertir ? voltear(d_sinc) : d_sinc;
                    2'd1: reg_rdata[15:8]  <= invertir ? voltear(d_sinc) : d_sinc;
                    2'd2: reg_rdata[23:16] <= invertir ? voltear(d_sinc) : d_sinc;
                    2'd3: reg_rdata[31:24] <= invertir ? voltear(d_sinc) : d_sinc;
                endcase
            end
        end
    end

    // Registro de entrada y de salida (pines)
    always @(posedge clk) begin
        d_sinc <= cart_d_i;
        if (rst) begin
            cart_a <= 16'h0000; cart_d_o <= 8'h00; cart_d_oe <= 1'b0;
            cart_rd_n <= 1'b1;  cart_wr_n <= 1'b1; cart_cs_n <= 1'b1;
            cart_dir <= 1'b1;
        end else begin
            cart_a    <= dir_byte;
            cart_d_o  <= invertir ? voltear(byte_w) : byte_w;
            cart_d_oe <= oe_dato_c;
            cart_rd_n <= rd_n_c;
            cart_wr_n <= wr_n_c;
            cart_cs_n <= ~(acceso_c & cs_ram);
            cart_dir  <= dir_lectura_c;
        end
    end
endmodule
