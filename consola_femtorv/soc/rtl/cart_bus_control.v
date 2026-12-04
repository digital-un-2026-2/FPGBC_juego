`timescale 1ns/1ps
// cart_bus_control.v - Unidad de control (maquina de Moore) del puente
// Wishbone -> bus del cartucho.
//
// Una transferencia Wishbone de 32 bits se parte en 4 accesos de 1 byte al
// cartucho (direccion de byte = {palabra, cnt}), en orden little-endian.
//
//  Lectura (por cada byte):  R_DIR -> R_ESPERA (T_ACC ciclos) -> R_TOMA -> R_SUBE
//  Escritura (solo bytes con sel=1):
//      W_GIRO (DIR=0, la FPGA aun no maneja el bus)
//      W_PREP (la FPGA pone el dato, T_SETUP ciclos)
//      W_PULSO (/WR=0, T_WR ciclos)
//      W_SOSTEN (/WR=1, dato sostenido T_HOLD ciclos)
//      W_SUELTA (la FPGA suelta el bus antes de devolver DIR=1)
//  ACK: un ciclo de wb_ack y vuelta a REPOSO.
//
// Todas las salidas dependen solo del estado (Moore). El datapath las pasa
// por registros antes de llegar a los pines, asi que no hay glitches.
module cart_bus_control (
    input  wire clk,
    input  wire rst,
    // Peticion Wishbone
    input  wire pedido,        // wb_cyc & wb_stb
    input  wire escribir,      // wb_we (se mira solo en CARGA)
    // Banderas del datapath
    input  wire z_espera,      // contador de espera llego a 0
    input  wire ultimo_byte,   // cnt == 3
    input  wire sel_byte,      // sel[cnt] (escrituras)
    // Ordenes al datapath
    output reg  cargar,        // guarda direccion, dato y sel; cnt = 0
    output reg  inc_byte,      // cnt = cnt + 1
    output reg  ld_acc,        // espera = T_ACC
    output reg  ld_setup,      // espera = T_SETUP
    output reg  ld_wr,         // espera = T_WR
    output reg  ld_hold,       // espera = T_HOLD
    output reg  dec_espera,    // espera = espera - 1
    output reg  tomar_byte,    // guarda el byte leido en su carril
    // Senales del bus (antes del registro de salida)
    output reg  rd_n,
    output reg  wr_n,
    output reg  acceso,        // hay direccion valida en el bus (para /CS)
    output reg  dir_lectura,   // 1 = cartucho -> FPGA (DIR del LJ24SA)
    output reg  oe_dato,       // 1 = la FPGA maneja D0..D7
    output reg  ack
);
    localparam [3:0]
        REPOSO   = 4'd0,
        CARGA    = 4'd1,
        R_DIR    = 4'd2,
        R_ESPERA = 4'd3,
        R_TOMA   = 4'd4,
        R_SUBE   = 4'd5,
        W_MIRA   = 4'd6,
        W_GIRO   = 4'd7,
        W_PREP   = 4'd8,
        W_PULSO  = 4'd9,
        W_SOSTEN = 4'd10,
        W_SUELTA = 4'd11,
        W_SIG    = 4'd12,
        ACK      = 4'd13;

    reg [3:0] estado, siguiente;

    always @(posedge clk) begin
        if (rst) estado <= REPOSO;
        else     estado <= siguiente;
    end

    always @* begin
        // Valores por defecto: bus en reposo, leyendo
        cargar = 0; inc_byte = 0; ld_acc = 0; ld_setup = 0; ld_wr = 0;
        ld_hold = 0; dec_espera = 0; tomar_byte = 0;
        rd_n = 1; wr_n = 1; acceso = 0; dir_lectura = 1; oe_dato = 0; ack = 0;
        siguiente = REPOSO;

        case (estado)
            REPOSO:
                siguiente = pedido ? CARGA : REPOSO;

            CARGA: begin
                cargar = 1;
                siguiente = escribir ? W_MIRA : R_DIR;
            end

            // ---------------- Lectura ----------------
            R_DIR: begin                 // direccion estable, /RD baja
                acceso = 1; rd_n = 0; ld_acc = 1;
                siguiente = R_ESPERA;
            end
            R_ESPERA: begin              // tiempo de acceso de la flash
                acceso = 1; rd_n = 0; dec_espera = 1;
                siguiente = z_espera ? R_TOMA : R_ESPERA;
            end
            R_TOMA: begin                // el dato ya es valido: guardarlo
                acceso = 1; rd_n = 0; tomar_byte = 1;
                siguiente = R_SUBE;
            end
            R_SUBE: begin                // /RD sube entre bytes
                acceso = 1;
                if (ultimo_byte) siguiente = ACK;
                else begin inc_byte = 1; siguiente = R_DIR; end
            end

            // ---------------- Escritura ----------------
            W_MIRA:                      // solo se escriben los bytes con sel=1
                siguiente = sel_byte ? W_GIRO : W_SIG;
            W_GIRO: begin                // gira el LJ24SA; la FPGA aun no maneja
                acceso = 1; dir_lectura = 0; ld_setup = 1;
                siguiente = W_PREP;
            end
            W_PREP: begin                // dato en el bus antes de /WR
                acceso = 1; dir_lectura = 0; oe_dato = 1; dec_espera = 1;
                if (z_espera) begin ld_wr = 1; siguiente = W_PULSO; end
                else siguiente = W_PREP;
            end
            W_PULSO: begin               // pulso de escritura
                acceso = 1; dir_lectura = 0; oe_dato = 1; wr_n = 0; dec_espera = 1;
                if (z_espera) begin ld_hold = 1; siguiente = W_SOSTEN; end
                else siguiente = W_PULSO;
            end
            W_SOSTEN: begin              // dato sostenido despues de /WR
                acceso = 1; dir_lectura = 0; oe_dato = 1; dec_espera = 1;
                siguiente = z_espera ? W_SUELTA : W_SOSTEN;
            end
            W_SUELTA: begin              // la FPGA suelta el bus; DIR aun en 0
                acceso = 1; dir_lectura = 0;
                siguiente = W_SIG;
            end
            W_SIG: begin
                if (ultimo_byte) siguiente = ACK;
                else begin inc_byte = 1; siguiente = W_MIRA; end
            end

            ACK: begin
                ack = 1;
                siguiente = REPOSO;
            end

            default: siguiente = REPOSO;
        endcase
    end
endmodule
