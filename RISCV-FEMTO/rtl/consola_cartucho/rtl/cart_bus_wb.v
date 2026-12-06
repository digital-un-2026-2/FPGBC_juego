`timescale 1ns/1ps
// cart_bus_wb.v - Periferico "cartucho" para el SoC LiteX de la FPGBC.
//
// Caja negra:
//   Entrada: bus Wishbone de 32 bits (lo maneja la FemtoRV a traves de LiteX).
//   Salida : bus del cartucho Game Boy (A0-A15, D0-D7, /RD, /WR, /CS) y las
//            senales de los level shifters (DIR del LJ24SA).
//
// La CPU ve los 64 KB del bus del cartucho como memoria normal:
//   lw/lb en 0x0000-0x7FFF  -> ROM (banco 0 + banco elegido en el MBC5)
//   sb en 0x2000            -> registro de banco del MBC5
//   lw/sw en 0xA000-0xBFFF  -> RAM/FRAM del cartucho (/CS = 0)
//
// Solo cablea la unidad de control y el camino de datos (metodologia del curso).
module cart_bus_wb #(
    parameter [7:0] T_SETUP = 8'd2,   // ciclos con el dato puesto antes de /WR
    parameter [7:0] T_WR    = 8'd6,   // ancho del pulso /WR (6 x 25 ns = 150 ns)
    parameter [7:0] T_HOLD  = 8'd2    // ciclos con el dato despues de /WR
) (
    input  wire        clk,
    input  wire        rst,
    // Wishbone (direccion de palabra)
    input  wire [13:0] wb_adr,
    input  wire [31:0] wb_dat_w,
    output wire [31:0] wb_dat_r,
    input  wire [3:0]  wb_sel,
    input  wire        wb_cyc,
    input  wire        wb_stb,
    input  wire        wb_we,
    output wire        wb_ack,
    // Configuracion
    input  wire [7:0]  t_acc,         // ciclos de espera por byte leido
    input  wire        invertir,      // voltea D0..D7
    // Cartucho
    output wire [15:0] cart_a,
    input  wire [7:0]  cart_d_i,
    output wire [7:0]  cart_d_o,
    output wire        cart_d_oe,
    output wire        cart_rd_n,
    output wire        cart_wr_n,
    output wire        cart_cs_n,
    output wire        cart_dir
);
    wire z_espera, ultimo_byte, sel_byte;
    wire cargar, inc_byte, ld_acc, ld_setup, ld_wr, ld_hold, dec_espera, tomar_byte;
    wire rd_n_c, wr_n_c, acceso_c, dir_lectura_c, oe_dato_c;

    cart_bus_control control (
        .clk(clk), .rst(rst),
        .pedido(wb_cyc & wb_stb), .escribir(wb_we),
        .z_espera(z_espera), .ultimo_byte(ultimo_byte), .sel_byte(sel_byte),
        .cargar(cargar), .inc_byte(inc_byte), .ld_acc(ld_acc), .ld_setup(ld_setup),
        .ld_wr(ld_wr), .ld_hold(ld_hold), .dec_espera(dec_espera), .tomar_byte(tomar_byte),
        .rd_n(rd_n_c), .wr_n(wr_n_c), .acceso(acceso_c), .dir_lectura(dir_lectura_c),
        .oe_dato(oe_dato_c), .ack(wb_ack)
    );

    cart_bus_datapath #(.T_SETUP(T_SETUP), .T_WR(T_WR), .T_HOLD(T_HOLD)) datapath (
        .clk(clk), .rst(rst),
        .wb_adr(wb_adr), .wb_dat_w(wb_dat_w), .wb_sel(wb_sel), .wb_dat_r(wb_dat_r),
        .t_acc(t_acc), .invertir(invertir),
        .cargar(cargar), .inc_byte(inc_byte), .ld_acc(ld_acc), .ld_setup(ld_setup),
        .ld_wr(ld_wr), .ld_hold(ld_hold), .dec_espera(dec_espera), .tomar_byte(tomar_byte),
        .rd_n_c(rd_n_c), .wr_n_c(wr_n_c), .acceso_c(acceso_c),
        .dir_lectura_c(dir_lectura_c), .oe_dato_c(oe_dato_c),
        .z_espera(z_espera), .ultimo_byte(ultimo_byte), .sel_byte(sel_byte),
        .cart_a(cart_a), .cart_d_i(cart_d_i), .cart_d_o(cart_d_o), .cart_d_oe(cart_d_oe),
        .cart_rd_n(cart_rd_n), .cart_wr_n(cart_wr_n), .cart_cs_n(cart_cs_n),
        .cart_dir(cart_dir)
    );
endmodule
