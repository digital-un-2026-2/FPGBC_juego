`timescale 1ns/1ps
// ============================================================================
// st24c04_model.v - Modelo Verilog conductual de EEPROM I2C ST24C04 (solo sim)
//
// Especificacion modelada (basada en datasheet ST24C04):
//   - Capacidad total: 512 bytes = 2 bloques x 256 bytes (0x000..0x0FF y 0x100..0x1FF).
//   - Inicializacion por defecto: toda la memoria inicia en 8'hFF (estado virgen).
//   - Persistencia: el arreglo mem[0:511] NO se borra al resetear el controlador.
//   - Byte de seleccion de dispositivo: 1010_00_A8_RW (E1=E2=0):
//       Bloque 0: 0xA0 (W) / 0xA1 (R)
//       Bloque 1: 0xA2 (W) / 0xA3 (R)
//     Cualquier otra direccion I2C recibe NACK (SDA permanece Hi-Z).
//   - Salida open-drain pura en SDA (solo conduce 1'b0 o 1'bz).
//   - Modos soportados:
//       * Escritura de 1 byte (Byte Write).
//       * Escritura multibyte / pagina:
//           mode == 1 -> Multibyte Write de 4 bytes (wrap en addr[1:0]).
//           mode == 0 -> Page Write de 8 bytes (wrap en addr[2:0]).
//       * Lectura aleatoria (dummy write + Repeated START + read).
//       * Lectura secuencial con auto-incremento de 9 bits (0x1FF -> 0x000).
//       * Ciclo interno de programacion t_WR configurable (T_WR_NS): mientras
//         busy_wr == 1, la EEPROM responde NACK a cualquier direccionamiento
//         (permite ACK polling real).
//   - Proteccion de escritura (pin PRE):
//       * Simplificacion documentada: cuando pre == 1'b1, cualquier intento de
//         escritura en el bloque superior (addr[8] == 1, 0x100..0x1FF) recibe
//         NACK en el byte de datos y no modifica la memoria.
// ============================================================================
module st24c04_model #(
    parameter integer T_WR_NS = 5000 // Tiempo t_WR simulado (real ST24C04 max 10 ms)
) (
    inout  wire sda,
    input  wire scl,
    input  wire pre,      // 1 = protege contra escritura bloque 1 (0x100..0x1FF)
    input  wire mode,     // 1 = Multibyte 4 B (pin flotante/VIH), 0 = Pagina 8 B (VIL)
    output reg  busy_wr   // Diagnostico TB: 1 durante ciclo interno t_WR
);
    // Memoria no volatil de 512 bytes (inicializada a 0xFF)
    reg [7:0] mem [0:511];

    // Buffer temporal de pagina (hasta 8 bytes) y mascara de bytes escritos
    reg [7:0] page_buf_data  [0:7];
    reg [8:0] page_buf_addr  [0:7];
    reg [7:0] page_buf_valid;
    reg       start_twr;

    // Salida open-drain en SDA
    reg sda_drive_low;
    assign sda = sda_drive_low ? 1'b0 : 1'bz;

    wire sda_in = (sda === 1'b0) ? 1'b0 : 1'b1;
    wire scl_in = (scl === 1'b0) ? 1'b0 : 1'b1;

    // Estados internos de la FSM esclava I2C
    localparam [3:0] S_IDLE           = 4'd0,
                     S_DEV            = 4'd1,
                     S_DEV_ACK        = 4'd2,
                     S_DEV_ACK_REL    = 4'd3,
                     S_WORD_ADDR      = 4'd4,
                     S_WADDR_ACK      = 4'd5,
                     S_WADDR_ACK_REL  = 4'd6,
                     S_WRITE_DATA     = 4'd7,
                     S_WDATA_ACK      = 4'd8,
                     S_WDATA_ACK_REL  = 4'd9,
                     S_READ_DATA      = 4'd10,
                     S_READ_MACK_PREP = 4'd11,
                     S_READ_MACK      = 4'd12,
                     S_READ_NEXT_PREP = 4'd13;

    reg [3:0] state;
    reg [3:0] bit_idx;
    reg [7:0] shift_in;
    reg [7:0] shift_out;
    reg [8:0] addr_ptr;
    reg       dev_rw;
    reg       ack_next;

    integer i;
    initial begin
        for (i = 0; i < 512; i = i + 1) begin
            mem[i] = 8'hFF;
        end
        state         = S_IDLE;
        bit_idx       = 4'd0;
        shift_in      = 8'd0;
        shift_out     = 8'd0;
        addr_ptr      = 9'd0;
        dev_rw        = 1'b0;
        ack_next      = 1'b0;
        sda_drive_low  = 1'b0;
        busy_wr        = 1'b0;
        page_buf_valid = 8'h00;
        start_twr      = 1'b0;
    end

    // Temporizador interno t_WR: programa los bytes del buffer y bloquea ACK
    integer k;
    always @(posedge start_twr) begin
        busy_wr = 1'b1;
        #(T_WR_NS);
        for (k = 0; k < 8; k = k + 1) begin
            if (page_buf_valid[k]) begin
                mem[page_buf_addr[k]] = page_buf_data[k];
            end
        end
        page_buf_valid = 8'h00;
        busy_wr        = 1'b0;
        start_twr      = 1'b0;
    end

    // Deteccion de condicion START / Repeated START (flanco bajada SDA con SCL alto)
    always @(negedge sda_in) begin
        if (scl_in === 1'b1) begin
            state         = S_DEV;
            bit_idx       = 4'd0;
            shift_in      = 8'd0;
            sda_drive_low = 1'b0;
            if (!busy_wr) begin
                // Repeated START cancela escritura no confirmada; si busy_wr==1,
                // la EEPROM ignora el bus y conserva el buffer interno en programacion.
                page_buf_valid = 8'h00;
            end
        end
    end

    // Deteccion de condicion STOP (flanco subida SDA con SCL alto)
    always @(posedge sda_in) begin
        if (scl_in === 1'b1) begin
            sda_drive_low = 1'b0;
            state         = S_IDLE;
            if ((page_buf_valid != 8'h00) && !busy_wr) begin
                start_twr = 1'b1;
            end
        end
    end

    // Muestreo en flanco de subida de SCL
    reg [7:0] next_byte;
    reg [2:0] page_idx;
    always @(posedge scl_in) begin
        case (state)
            S_DEV: begin
                next_byte = {shift_in[6:0], sda_in};
                shift_in  = next_byte;
                if (bit_idx == 4'd7) begin
                    bit_idx = 4'd0;
                    // Verificar prefijo 1010_00 (E2=0, E1=0) y que no este ocupada en t_WR
                    if ((next_byte[7:2] == 6'b1010_00) && !busy_wr) begin
                        dev_rw   = next_byte[0];
                        ack_next = 1'b1;
                        if (next_byte[0] == 1'b0) begin
                            // Escritura o dummy write: fija A8 del bloque destino
                            addr_ptr[8] = next_byte[1];
                        end else begin
                            // Lectura: prepara byte desde addr_ptr actual
                            shift_out = mem[addr_ptr];
                        end
                    end else begin
                        ack_next = 1'b0;
                    end
                    state = S_DEV_ACK;
                end else begin
                    bit_idx = bit_idx + 4'd1;
                end
            end

            S_WORD_ADDR: begin
                next_byte = {shift_in[6:0], sda_in};
                shift_in  = next_byte;
                if (bit_idx == 4'd7) begin
                    bit_idx        = 4'd0;
                    addr_ptr[7:0]  = next_byte;
                    page_buf_valid = 8'h00;
                    ack_next       = 1'b1;
                    state          = S_WADDR_ACK;
                end else begin
                    bit_idx = bit_idx + 4'd1;
                end
            end

            S_WRITE_DATA: begin
                next_byte = {shift_in[6:0], sda_in};
                shift_in  = next_byte;
                if (bit_idx == 4'd7) begin
                    bit_idx = 4'd0;
                    if (pre && addr_ptr[8]) begin
                        // Bloque 1 protegido por PRE=1: NACK en dato
                        ack_next = 1'b0;
                    end else begin
                        ack_next = 1'b1;
                        if (mode) begin
                            // Multibyte 4 bytes: wrap exacto dentro de addr_ptr[1:0]
                            page_idx                = {1'b0, addr_ptr[1:0]};
                            page_buf_addr[page_idx] = addr_ptr;
                            page_buf_data[page_idx] = next_byte;
                            page_buf_valid[page_idx]= 1'b1;
                            addr_ptr[1:0]           = addr_ptr[1:0] + 2'd1;
                        end else begin
                            // Page Write 8 bytes: wrap exacto dentro de addr_ptr[2:0]
                            page_idx                = addr_ptr[2:0];
                            page_buf_addr[page_idx] = addr_ptr;
                            page_buf_data[page_idx] = next_byte;
                            page_buf_valid[page_idx]= 1'b1;
                            addr_ptr[2:0]           = addr_ptr[2:0] + 3'd1;
                        end
                    end
                    state = S_WDATA_ACK;
                end else begin
                    bit_idx = bit_idx + 4'd1;
                end
            end

            S_READ_DATA: begin
                if (bit_idx == 4'd7) begin
                    bit_idx = 4'd8;
                    state   = S_READ_MACK_PREP;
                end else begin
                    bit_idx = bit_idx + 4'd1;
                end
            end

            S_READ_MACK: begin
                if (sda_in == 1'b0) begin
                    // Maestro envio ACK -> auto-incremento de 9 bits (0x1FF -> 0x000)
                    addr_ptr  = addr_ptr + 9'd1;
                    shift_out = mem[addr_ptr];
                    bit_idx   = 4'd0;
                    state     = S_READ_NEXT_PREP;
                end else begin
                    // Maestro envio NACK -> fin de lectura secuencial
                    state = S_IDLE;
                end
            end

            default: ;
        endcase
    end

    // Actualizacion de SDA en flanco de bajada de SCL
    always @(negedge scl_in) begin
        case (state)
            S_DEV_ACK: begin
                sda_drive_low = ack_next;
                state         = S_DEV_ACK_REL;
            end

            S_DEV_ACK_REL: begin
                if (!ack_next) begin
                    sda_drive_low = 1'b0;
                    state         = S_IDLE;
                end else if (dev_rw == 1'b0) begin
                    sda_drive_low = 1'b0;
                    bit_idx       = 4'd0;
                    state         = S_WORD_ADDR;
                end else begin
                    // Primer bit (MSB) del byte leido
                    sda_drive_low = ~shift_out[7];
                    bit_idx       = 4'd0;
                    state         = S_READ_DATA;
                end
            end

            S_WADDR_ACK: begin
                sda_drive_low = ack_next;
                state         = S_WADDR_ACK_REL;
            end

            S_WADDR_ACK_REL: begin
                sda_drive_low = 1'b0;
                bit_idx       = 4'd0;
                state         = ack_next ? S_WRITE_DATA : S_IDLE;
            end

            S_WDATA_ACK: begin
                sda_drive_low = ack_next;
                state         = S_WDATA_ACK_REL;
            end

            S_WDATA_ACK_REL: begin
                sda_drive_low = 1'b0;
                bit_idx       = 4'd0;
                state         = ack_next ? S_WRITE_DATA : S_IDLE;
            end

            S_READ_DATA: begin
                // Colocar siguiente bit MSB->LSB
                sda_drive_low = ~shift_out[7 - bit_idx];
            end

            S_READ_MACK_PREP: begin
                // Liberar SDA para que el maestro envie ACK/NACK
                sda_drive_low = 1'b0;
                state         = S_READ_MACK;
            end

            S_READ_NEXT_PREP: begin
                // Colocar MSB del siguiente byte secuencial
                sda_drive_low = ~shift_out[7];
                bit_idx       = 4'd0;
                state         = S_READ_DATA;
            end

            default: begin
                sda_drive_low = 1'b0;
            end
        endcase
    end

endmodule
