`timescale 1ns/1ps
// ============================================================================
// perip_i2c.v - Controlador I2C maestro adaptado al bus standalone pong_soc
//
// Target EEPROM: ST24C04 (512 bytes = 2 bloques x 256 bytes, direcciones 0x000..0x1FF)
//   - Byte de control por defecto: {4'b1010, 2'b00, reg_addr[8], rw}
//       Bloque 0 (A8=0): 0xA0 (W) / 0xA1 (R)
//       Bloque 1 (A8=1): 0xA2 (W) / 0xA3 (R)
//   - Opcionalmente permite direccion esclavo personalizada (REG_DEV) para
//     pruebas de NACK a direccion inexistente o compatibilidad futura.
//   - Salidas open-drain puras en SDA y SCL (solo conduce 1'b0 o 1'bz).
//   - Frecuencia SCL = I2C_HZ (default 100 kHz @ CLK_HZ = 40 MHz).
//   - Latencia de lectura CSR: 1 ciclo sincrono condicionado a (cs && rd).
//
// Mapa de registros CSR (base 0x0045_0000, addr[4:0]):
//   0x00 REG_CTRL (W) / REG_STATUS (R):
//        Escritura:
//          [3:0] cmd:
//                  1 = CMD_WRITE_BYTE     (START -> dev_w -> addr -> data -> STOP [+ t_WR])
//                  2 = CMD_READ_BYTE      (START -> dev_w -> addr -> rSTART -> dev_r -> rx+NACK -> STOP)
//                  3 = CMD_SEQ_READ_START (START -> dev_w -> addr -> rSTART -> dev_r -> rx+ACK -> HOLD)
//                  4 = CMD_SEQ_READ_NEXT  (desde HOLD: rx+ACK -> HOLD)
//                  5 = CMD_SEQ_READ_LAST  (desde HOLD: rx+NACK -> STOP)
//                  6 = CMD_PAGE_WR_START  (START -> dev_w -> addr -> data -> HOLD)
//                  7 = CMD_PAGE_WR_NEXT   (desde HOLD: data -> HOLD)
//                  8 = CMD_PAGE_WR_STOP   (desde HOLD: data -> STOP [+ t_WR])
//                  9 = CMD_ACK_POLL       (START -> dev_w -> STOP; detecta ACK/NACK)
//                 10 = CMD_ABORT_STOP     (desde HOLD: emite STOP y libera bus)
//          [4]   clear_err      : limpia flags sticky ack_error/timeout_error/err_stage/done
//          [5]   no_twr_wait    : si 1, omite espera interna T_WR tras STOP de escritura
//          [6]   use_custom_dev : si 1, usa REG_DEV[6:0] en lugar de {4'b1010,2'b00,addr[8]}
//        Lectura:
//          [0]    busy          : 1 mientras hay transaccion activa (incluye T_WR si aplica)
//          [1]    ack_error     : sticky, 1 si hubo NACK
//          [2]    timeout_error : sticky, 1 si el bus supero TIMEOUT_CYCLES
//          [3]    bus_held      : 1 cuando SCL permanece retenido en modo secuencial/pagina
//          [4]    done          : 1 al finalizar la ultima operacion
//          [7:5]  err_stage     : 0=ninguno, 1=dev_wr, 2=word_addr, 3=data_wr, 4=dev_rd
//          [15:8] fsm_state     : estado interno de depuracion
//   0x04 REG_ADDR  (R/W): [8:0] direccion EEPROM 0x000..0x1FF
//   0x08 REG_WDATA (R/W): [7:0] byte a escribir
//   0x0C REG_RDATA (R)  : [7:0] ultimo byte leido
//   0x10 REG_DEV   (R/W): [6:0] direccion esclavo I2C personalizada (default 7'h50)
//   0x14 REG_ID    (R)  : 32'h24C0_0100 (identificador controlador ST24C04 v1.0)
//   Otros offsets       : lectura devuelve 32'h0000_0000, escritura ignorada
//
// Politica de bus MMIO:
//   - Escrituras a REG_CTRL/ADDR/WDATA/DEV mientras busy==1 se ignoran sin
//     corromper la transferencia en curso.
//   - Si cs && rd && wr ocurren en el mismo ciclo, d_out entrega el valor
//     registrado previo al flanco y la escritura aplica en ese mismo flanco.
// ============================================================================
module perip_i2c #(
    parameter integer CLK_HZ         = 40_000_000,
    parameter integer I2C_HZ         = 100_000,
    parameter integer T_WR_CYCLES    = 400_000,   // 10 ms @ 40 MHz (configurable en sim)
    parameter integer TIMEOUT_CYCLES = 200_000    //  5 ms @ 40 MHz (configurable en sim)
) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        cs,
    input  wire [4:0]  addr,
    input  wire        rd,
    input  wire        wr,
    input  wire [31:0] d_in,
    output reg  [31:0] d_out,
    inout  wire        sda,
    inout  wire        scl
);
    // ------------------------------------------------------------------------
    // Constantes de temporizacion I2C
    // ------------------------------------------------------------------------
    localparam integer QUARTER_RAW    = CLK_HZ / (4 * I2C_HZ);
    localparam integer QUARTER_CYCLES = (QUARTER_RAW < 4) ? 4 : QUARTER_RAW;

    // Comandos REG_CTRL[3:0]
    localparam [3:0] CMD_NONE           = 4'd0,
                     CMD_WRITE_BYTE     = 4'd1,
                     CMD_READ_BYTE      = 4'd2,
                     CMD_SEQ_READ_START = 4'd3,
                     CMD_SEQ_READ_NEXT  = 4'd4,
                     CMD_SEQ_READ_LAST  = 4'd5,
                     CMD_PAGE_WR_START  = 4'd6,
                     CMD_PAGE_WR_NEXT   = 4'd7,
                     CMD_PAGE_WR_STOP   = 4'd8,
                     CMD_ACK_POLL       = 4'd9,
                     CMD_ABORT_STOP     = 4'd10;

    // Etapas de error NACK
    localparam [2:0] ERR_NONE      = 3'd0,
                     ERR_DEV_WR    = 3'd1,
                     ERR_WORD_ADDR = 3'd2,
                     ERR_DATA_WR   = 3'd3,
                     ERR_DEV_RD    = 3'd4;

    // Estados principales de la FSM
    localparam [4:0] ST_IDLE          = 5'd0,
                     ST_HOLD          = 5'd1,
                     ST_START         = 5'd2,
                     ST_RSTART        = 5'd3,
                     ST_TX_BYTE       = 5'd4,
                     ST_RX_BYTE       = 5'd5,
                     ST_STOP          = 5'd6,
                     ST_TWR_WAIT      = 5'd7;

    // Pasos de secuencia de alto nivel
    localparam [2:0] SEQ_DEV_WR    = 3'd0,
                     SEQ_WORD_ADDR = 3'd1,
                     SEQ_DATA_WR   = 3'd2,
                     SEQ_RSTART    = 3'd3,
                     SEQ_DEV_RD    = 3'd4,
                     SEQ_DATA_RD   = 3'd5,
                     SEQ_FINISH    = 3'd6;

    // ------------------------------------------------------------------------
    // Buffers open-drain puros (nunca conducen 1'b1) y sincronizadores 2-FF
    // ------------------------------------------------------------------------
    reg sda_oe; // 1 = tira SDA a 0, 0 = libera (Hi-Z)
    reg scl_oe; // 1 = tira SCL a 0, 0 = libera (Hi-Z)

    assign sda = sda_oe ? 1'b0 : 1'bz;
    assign scl = scl_oe ? 1'b0 : 1'bz;

    reg [1:0] sda_sync_r;
    reg [1:0] scl_sync_r;
    wire sda_sync = sda_sync_r[1];
    wire scl_sync = scl_sync_r[1];

    always @(posedge clk) begin
        if (!resetn) begin
            sda_sync_r <= 2'b11;
            scl_sync_r <= 2'b11;
        end else begin
            sda_sync_r <= {sda_sync_r[0], (sda === 1'b0) ? 1'b0 : 1'b1};
            scl_sync_r <= {scl_sync_r[0], (scl === 1'b0) ? 1'b0 : 1'b1};
        end
    end

    // ------------------------------------------------------------------------
    // Registros CSR
    // ------------------------------------------------------------------------
    reg [8:0]  reg_addr;
    reg [7:0]  reg_wdata;
    reg [7:0]  reg_rdata;
    reg [6:0]  reg_dev;

    reg        busy;
    reg        ack_error;
    reg        timeout_error;
    reg        bus_held;
    reg        done;
    reg [2:0]  err_stage;

    // Latches de la operacion activa
    reg [3:0]  active_cmd;
    reg        active_no_twr;
    reg        active_custom_dev;
    reg [8:0]  active_addr;
    reg [7:0]  active_wdata;
    reg [6:0]  active_dev;
    reg        do_twr_after_stop;
    reg        rx_send_nack;

    // ------------------------------------------------------------------------
    // Registros FSM e interfaz de bit
    // ------------------------------------------------------------------------
    reg [4:0]  state;
    reg [2:0]  seq_step;
    reg [1:0]  phase;
    reg [3:0]  bit_cnt;      // 0..7 datos, 8 = ACK
    reg [7:0]  shift_reg;
    reg        ack_bit_in;   // 0 = ACK, 1 = NACK
    reg [31:0] clk_cnt;
    reg [31:0] twr_cnt;
    reg [31:0] timeout_cnt;

    wire [6:0] eff_dev_addr = active_custom_dev ? active_dev : {4'b1010, 2'b00, active_addr[8]};
    wire [7:0] dev_byte_wr  = {eff_dev_addr, 1'b0};
    wire [7:0] dev_byte_rd  = {eff_dev_addr, 1'b1};

    wire [31:0] status_word = {
        16'h0000,
        3'b000, state,
        err_stage,
        done,
        bus_held,
        timeout_error,
        ack_error,
        busy
    };

    // ------------------------------------------------------------------------
    // Interfaz MMIO de lectura sincrona (1 ciclo, condicionada a cs && rd)
    // ------------------------------------------------------------------------
    always @(posedge clk) begin
        if (!resetn) begin
            d_out <= 32'h0000_0000;
        end else if (cs && rd) begin
            case (addr[4:2])
                3'h0: d_out <= status_word;
                3'h1: d_out <= {23'd0, reg_addr};
                3'h2: d_out <= {24'd0, reg_wdata};
                3'h3: d_out <= {24'd0, reg_rdata};
                3'h4: d_out <= {25'd0, reg_dev};
                3'h5: d_out <= 32'h24C0_0100;
                default: d_out <= 32'h0000_0000;
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // Logica principal: escrituras CSR + FSM I2C
    // ------------------------------------------------------------------------
    wire in_bus_active = (state == ST_START)  || (state == ST_RSTART)  ||
                         (state == ST_TX_BYTE)|| (state == ST_RX_BYTE) ||
                         (state == ST_STOP);

    // Determina si el reloj SCL liberado permite avanzar (clock stretching / bus stuck)
    wire wait_scl_high = ((state == ST_TX_BYTE || state == ST_RX_BYTE) && (phase == 2'd1)) ||
                         ((state == ST_RSTART) && (phase == 2'd1)) ||
                         ((state == ST_STOP)   && (phase == 2'd1));

    wire wait_bus_free = (state == ST_START) && (phase == 2'd0);

    wire quarter_advance =
        wait_bus_free ? ((clk_cnt < 32'd4) || (scl_sync && sda_sync)) :
        wait_scl_high ? ((clk_cnt < 32'd4) || scl_sync) :
                        1'b1;

    wire quarter_tick = quarter_advance && (clk_cnt >= (QUARTER_CYCLES - 1));

    // Helper combinacional para el siguiente paso tras completar un byte TX con ACK
    wire cmd_is_seq_rd_start = (active_cmd == CMD_SEQ_READ_START);
    wire cmd_is_rd_any       = (active_cmd == CMD_READ_BYTE) || cmd_is_seq_rd_start;
    wire cmd_is_page_start   = (active_cmd == CMD_PAGE_WR_START);
    wire cmd_is_page_next    = (active_cmd == CMD_PAGE_WR_NEXT);
    wire cmd_is_page_stop    = (active_cmd == CMD_PAGE_WR_STOP);
    wire cmd_launch          = cs && wr && !busy && (addr[4:2] == 3'h0) && (d_in[3:0] != CMD_NONE);

    always @(posedge clk) begin
        if (!resetn) begin
            reg_addr          <= 9'd0;
            reg_wdata         <= 8'd0;
            reg_rdata         <= 8'd0;
            reg_dev           <= 7'h50;

            busy              <= 1'b0;
            ack_error         <= 1'b0;
            timeout_error     <= 1'b0;
            bus_held          <= 1'b0;
            done              <= 1'b0;
            err_stage         <= ERR_NONE;

            active_cmd        <= CMD_NONE;
            active_no_twr     <= 1'b0;
            active_custom_dev <= 1'b0;
            active_addr       <= 9'd0;
            active_wdata      <= 8'd0;
            active_dev        <= 7'h50;
            do_twr_after_stop <= 1'b0;
            rx_send_nack      <= 1'b1;

            state             <= ST_IDLE;
            seq_step          <= SEQ_DEV_WR;
            phase             <= 2'd0;
            bit_cnt           <= 4'd0;
            shift_reg         <= 8'd0;
            ack_bit_in        <= 1'b0;
            clk_cnt           <= 32'd0;
            twr_cnt           <= 32'd0;
            timeout_cnt       <= 32'd0;

            sda_oe            <= 1'b0;
            scl_oe            <= 1'b0;
        end else begin
            // ----------------------------------------------------------------
            // 1. Escrituras CSR (bloqueadas si busy == 1)
            // ----------------------------------------------------------------
            if (cs && wr && !busy) begin
                case (addr[4:2])
                    3'h1: reg_addr  <= d_in[8:0];
                    3'h2: reg_wdata <= d_in[7:0];
                    3'h4: reg_dev   <= d_in[6:0];
                    3'h0: begin
                        if (d_in[4]) begin
                            ack_error     <= 1'b0;
                            timeout_error <= 1'b0;
                            err_stage     <= ERR_NONE;
                            done          <= 1'b0;
                        end
                        // Lanzamiento de comando si d_in[3:0] != 0
                        if (d_in[3:0] != CMD_NONE) begin
                            // Comandos que inician desde ST_IDLE (bus libre)
                            if (state == ST_IDLE &&
                                (d_in[3:0] == CMD_WRITE_BYTE     ||
                                 d_in[3:0] == CMD_READ_BYTE      ||
                                 d_in[3:0] == CMD_SEQ_READ_START ||
                                 d_in[3:0] == CMD_PAGE_WR_START  ||
                                 d_in[3:0] == CMD_ACK_POLL)) begin
                                busy              <= 1'b1;
                                done              <= 1'b0;
                                ack_error         <= 1'b0;
                                timeout_error     <= 1'b0;
                                err_stage         <= ERR_NONE;
                                active_cmd        <= d_in[3:0];
                                active_no_twr     <= d_in[5];
                                active_custom_dev <= d_in[6];
                                active_addr       <= reg_addr;
                                active_wdata      <= reg_wdata;
                                active_dev        <= reg_dev;
                                do_twr_after_stop <= (d_in[3:0] == CMD_WRITE_BYTE) && !d_in[5];
                                rx_send_nack      <= (d_in[3:0] == CMD_READ_BYTE);
                                seq_step          <= SEQ_DEV_WR;
                                phase             <= 2'd0;
                                clk_cnt           <= 32'd0;
                                timeout_cnt       <= 32'd0;
                                sda_oe            <= 1'b0;
                                scl_oe            <= 1'b0;
                                state             <= ST_START;
                            end
                            // Comandos de continuacion desde ST_HOLD
                            else if (state == ST_HOLD) begin
                                if (d_in[3:0] == CMD_SEQ_READ_NEXT || d_in[3:0] == CMD_SEQ_READ_LAST) begin
                                    busy              <= 1'b1;
                                    done              <= 1'b0;
                                    active_cmd        <= d_in[3:0];
                                    rx_send_nack      <= (d_in[3:0] == CMD_SEQ_READ_LAST);
                                    do_twr_after_stop <= 1'b0;
                                    seq_step          <= SEQ_DATA_RD;
                                    phase             <= 2'd0;
                                    bit_cnt           <= 4'd0;
                                    shift_reg         <= 8'd0;
                                    clk_cnt           <= 32'd0;
                                    timeout_cnt       <= 32'd0;
                                    scl_oe            <= 1'b1;
                                    sda_oe            <= 1'b0;
                                    state             <= ST_RX_BYTE;
                                end else if (d_in[3:0] == CMD_PAGE_WR_NEXT || d_in[3:0] == CMD_PAGE_WR_STOP) begin
                                    busy              <= 1'b1;
                                    done              <= 1'b0;
                                    active_cmd        <= d_in[3:0];
                                    active_no_twr     <= d_in[5];
                                    active_wdata      <= reg_wdata;
                                    do_twr_after_stop <= (d_in[3:0] == CMD_PAGE_WR_STOP) && !d_in[5];
                                    seq_step          <= SEQ_DATA_WR;
                                    phase             <= 2'd0;
                                    bit_cnt           <= 4'd0;
                                    shift_reg         <= reg_wdata;
                                    clk_cnt           <= 32'd0;
                                    timeout_cnt       <= 32'd0;
                                    scl_oe            <= 1'b1;
                                    sda_oe            <= ~reg_wdata[7];
                                    state             <= ST_TX_BYTE;
                                end else if (d_in[3:0] == CMD_ABORT_STOP) begin
                                    busy              <= 1'b1;
                                    done              <= 1'b0;
                                    active_cmd        <= CMD_ABORT_STOP;
                                    do_twr_after_stop <= 1'b0;
                                    phase             <= 2'd0;
                                    clk_cnt           <= 32'd0;
                                    timeout_cnt       <= 32'd0;
                                    scl_oe            <= 1'b1;
                                    sda_oe            <= 1'b1;
                                    state             <= ST_STOP;
                                end
                            end
                        end
                    end
                    default: ; // Offsets invalidos ignorados
                endcase
            end

            // ----------------------------------------------------------------
            // 2. Watchdog hardware contra bloqueo del bus (no corre en T_WR)
            // ----------------------------------------------------------------
            if (in_bus_active) begin
                if (timeout_cnt >= TIMEOUT_CYCLES) begin
                    timeout_error     <= 1'b1;
                    busy              <= 1'b0;
                    bus_held          <= 1'b0;
                    done              <= 1'b1;
                    do_twr_after_stop <= 1'b0;
                    sda_oe            <= 1'b0;
                    scl_oe            <= 1'b0;
                    state             <= ST_IDLE;
                    clk_cnt           <= 32'd0;
                    timeout_cnt       <= 32'd0;
                end else begin
                    timeout_cnt <= timeout_cnt + 32'd1;
                end
            end else begin
                timeout_cnt <= 32'd0;
            end

            // ----------------------------------------------------------------
            // 3. FSM I2C (si no salto timeout en este ciclo)
            // ----------------------------------------------------------------
            if (!(in_bus_active && (timeout_cnt >= TIMEOUT_CYCLES))) begin
                case (state)
                    ST_IDLE: begin
                        if (!cmd_launch) begin
                            sda_oe   <= 1'b0;
                            scl_oe   <= 1'b0;
                            bus_held <= 1'b0;
                            clk_cnt  <= 32'd0;
                        end
                    end

                    ST_HOLD: begin
                        if (!cmd_launch) begin
                            scl_oe   <= 1'b1;
                            sda_oe   <= 1'b0;
                            bus_held <= 1'b1;
                            clk_cnt  <= 32'd0;
                        end
                    end

                    // --------------------------------------------------------
                    // START: espera bus libre (SCL=1, SDA=1), baja SDA, baja SCL
                    // --------------------------------------------------------
                    ST_START: begin
                        if (quarter_tick) begin
                            clk_cnt <= 32'd0;
                            case (phase)
                                2'd0: begin
                                    // SDA cae con SCL alto -> condicion START
                                    sda_oe <= 1'b1;
                                    scl_oe <= 1'b0;
                                    phase  <= 2'd1;
                                end
                                2'd1: begin
                                    // SCL cae tras t_HD;STA
                                    scl_oe <= 1'b1;
                                    phase  <= 2'd2;
                                end
                                default: begin
                                    // Cargar byte de control escritura y arrancar TX
                                    shift_reg <= dev_byte_wr;
                                    sda_oe    <= ~dev_byte_wr[7];
                                    scl_oe    <= 1'b1;
                                    bit_cnt   <= 4'd0;
                                    phase     <= 2'd0;
                                    seq_step  <= SEQ_DEV_WR;
                                    state     <= ST_TX_BYTE;
                                end
                            endcase
                        end else if (quarter_advance) begin
                            clk_cnt <= clk_cnt + 32'd1;
                        end
                    end

                    // --------------------------------------------------------
                    // REPEATED START: SCL=0/SDA=1 -> SCL=1/SDA=1 -> SDA=0 -> SCL=0
                    // --------------------------------------------------------
                    ST_RSTART: begin
                        if (quarter_tick) begin
                            clk_cnt <= 32'd0;
                            case (phase)
                                2'd0: begin
                                    // Subir SCL con SDA liberada (alto)
                                    scl_oe <= 1'b0;
                                    sda_oe <= 1'b0;
                                    phase  <= 2'd1;
                                end
                                2'd1: begin
                                    // Bajar SDA con SCL alto -> Repeated START
                                    sda_oe <= 1'b1;
                                    scl_oe <= 1'b0;
                                    phase  <= 2'd2;
                                end
                                2'd2: begin
                                    // Bajar SCL
                                    scl_oe <= 1'b1;
                                    phase  <= 2'd3;
                                end
                                default: begin
                                    // Cargar byte de control lectura
                                    shift_reg <= dev_byte_rd;
                                    sda_oe    <= ~dev_byte_rd[7];
                                    scl_oe    <= 1'b1;
                                    bit_cnt   <= 4'd0;
                                    phase     <= 2'd0;
                                    seq_step  <= SEQ_DEV_RD;
                                    state     <= ST_TX_BYTE;
                                end
                            endcase
                        end else if (quarter_advance) begin
                            clk_cnt <= clk_cnt + 32'd1;
                        end
                    end

                    // --------------------------------------------------------
                    // TX 8 bits (MSB primero) + 1 bit ACK del esclavo
                    // --------------------------------------------------------
                    ST_TX_BYTE: begin
                        if (quarter_tick) begin
                            clk_cnt <= 32'd0;
                            case (phase)
                                2'd0: begin
                                    // Subir SCL (SDA ya estable durante Phase 0)
                                    scl_oe <= 1'b0;
                                    phase  <= 2'd1;
                                end
                                2'd1: begin
                                    // Punto medio de SCL alto: muestrear ACK si bit_cnt==8
                                    if (bit_cnt == 4'd8) begin
                                        ack_bit_in <= sda_sync;
                                    end
                                    phase <= 2'd2;
                                end
                                2'd2: begin
                                    // Bajar SCL (mantener SDA estable en Phase 3)
                                    scl_oe <= 1'b1;
                                    phase  <= 2'd3;
                                end
                                default: begin
                                    // Fin de Phase 3: avanzar bit o evaluar ACK
                                    phase <= 2'd0;
                                    if (bit_cnt < 4'd7) begin
                                        bit_cnt   <= bit_cnt + 4'd1;
                                        shift_reg <= {shift_reg[6:0], 1'b0};
                                        sda_oe    <= ~shift_reg[6];
                                    end else if (bit_cnt == 4'd7) begin
                                        // Pasar a slot ACK: liberar SDA para esclavo
                                        bit_cnt <= 4'd8;
                                        sda_oe  <= 1'b0;
                                    end else begin
                                        // Byte + ACK completados
                                        if (ack_bit_in) begin
                                            // NACK recibido: abortar con STOP limpio
                                            ack_error         <= 1'b1;
                                            do_twr_after_stop <= 1'b0;
                                            case (seq_step)
                                                SEQ_DEV_WR:    err_stage <= ERR_DEV_WR;
                                                SEQ_WORD_ADDR: err_stage <= ERR_WORD_ADDR;
                                                SEQ_DATA_WR:   err_stage <= ERR_DATA_WR;
                                                SEQ_DEV_RD:    err_stage <= ERR_DEV_RD;
                                                default:       err_stage <= ERR_DEV_WR;
                                            endcase
                                            scl_oe <= 1'b1;
                                            sda_oe <= 1'b1;
                                            state  <= ST_STOP;
                                        end else begin
                                            // ACK correcto: decidir siguiente paso
                                            case (seq_step)
                                                SEQ_DEV_WR: begin
                                                    if (active_cmd == CMD_ACK_POLL) begin
                                                        // Esclavo respondio ACK -> STOP limpio
                                                        scl_oe <= 1'b1;
                                                        sda_oe <= 1'b1;
                                                        state  <= ST_STOP;
                                                    end else begin
                                                        // Enviar direccion de byte dentro del bloque
                                                        seq_step  <= SEQ_WORD_ADDR;
                                                        shift_reg <= active_addr[7:0];
                                                        sda_oe    <= ~active_addr[7];
                                                        bit_cnt   <= 4'd0;
                                                    end
                                                end
                                                SEQ_WORD_ADDR: begin
                                                    if (cmd_is_rd_any) begin
                                                        // Emitir Repeated START para lectura
                                                        seq_step <= SEQ_RSTART;
                                                        scl_oe   <= 1'b1;
                                                        sda_oe   <= 1'b0;
                                                        state    <= ST_RSTART;
                                                    end else begin
                                                        // Enviar byte de datos a escribir
                                                        seq_step  <= SEQ_DATA_WR;
                                                        shift_reg <= active_wdata;
                                                        sda_oe    <= ~active_wdata[7];
                                                        bit_cnt   <= 4'd0;
                                                    end
                                                end
                                                SEQ_DATA_WR: begin
                                                    if (cmd_is_page_start || cmd_is_page_next) begin
                                                        // Retener bus para siguiente byte de pagina
                                                        busy     <= 1'b0;
                                                        bus_held <= 1'b1;
                                                        done     <= 1'b1;
                                                        scl_oe   <= 1'b1;
                                                        sda_oe   <= 1'b0;
                                                        state    <= ST_HOLD;
                                                    end else begin
                                                        // CMD_WRITE_BYTE o CMD_PAGE_WR_STOP -> STOP
                                                        scl_oe <= 1'b1;
                                                        sda_oe <= 1'b1;
                                                        state  <= ST_STOP;
                                                    end
                                                end
                                                SEQ_DEV_RD: begin
                                                    // Pasar a recepcion de byte
                                                    seq_step  <= SEQ_DATA_RD;
                                                    shift_reg <= 8'd0;
                                                    sda_oe    <= 1'b0;
                                                    bit_cnt   <= 4'd0;
                                                    state     <= ST_RX_BYTE;
                                                end
                                                default: begin
                                                    scl_oe <= 1'b1;
                                                    sda_oe <= 1'b1;
                                                    state  <= ST_STOP;
                                                end
                                            endcase
                                        end
                                    end
                                end
                            endcase
                        end else if (quarter_advance) begin
                            clk_cnt <= clk_cnt + 32'd1;
                        end
                    end

                    // --------------------------------------------------------
                    // RX 8 bits (MSB primero) + 1 bit ACK/NACK del maestro
                    // --------------------------------------------------------
                    ST_RX_BYTE: begin
                        if (quarter_tick) begin
                            clk_cnt <= 32'd0;
                            case (phase)
                                2'd0: begin
                                    scl_oe <= 1'b0;
                                    phase  <= 2'd1;
                                end
                                2'd1: begin
                                    if (bit_cnt < 4'd8) begin
                                        shift_reg <= {shift_reg[6:0], sda_sync};
                                    end
                                    phase <= 2'd2;
                                end
                                2'd2: begin
                                    scl_oe <= 1'b1;
                                    phase  <= 2'd3;
                                end
                                default: begin
                                    phase <= 2'd0;
                                    if (bit_cnt < 4'd7) begin
                                        bit_cnt <= bit_cnt + 4'd1;
                                        sda_oe  <= 1'b0;
                                    end else if (bit_cnt == 4'd7) begin
                                        // Guardar byte recibido y preparar ACK(0) o NACK(1)
                                        reg_rdata <= shift_reg;
                                        bit_cnt   <= 4'd8;
                                        sda_oe    <= ~rx_send_nack; // 1=drive 0 (ACK), 0=Hi-Z (NACK)
                                    end else begin
                                        // Fin del bit ACK/NACK del maestro
                                        if (!rx_send_nack) begin
                                            // Lectura secuencial continua -> retener bus
                                            busy     <= 1'b0;
                                            bus_held <= 1'b1;
                                            done     <= 1'b1;
                                            scl_oe   <= 1'b1;
                                            sda_oe   <= 1'b0;
                                            state    <= ST_HOLD;
                                        end else begin
                                            // Ultimo byte leido -> STOP
                                            scl_oe <= 1'b1;
                                            sda_oe <= 1'b1;
                                            state  <= ST_STOP;
                                        end
                                    end
                                end
                            endcase
                        end else if (quarter_advance) begin
                            clk_cnt <= clk_cnt + 32'd1;
                        end
                    end

                    // --------------------------------------------------------
                    // STOP: SCL=0/SDA=0 -> SCL=1/SDA=0 -> SCL=1/SDA=1 -> t_BUF
                    // --------------------------------------------------------
                    ST_STOP: begin
                        if (quarter_tick) begin
                            clk_cnt <= 32'd0;
                            case (phase)
                                2'd0: begin
                                    // Subir SCL con SDA baja
                                    scl_oe <= 1'b0;
                                    sda_oe <= 1'b1;
                                    phase  <= 2'd1;
                                end
                                2'd1: begin
                                    // Liberar SDA con SCL alto -> condicion STOP
                                    scl_oe <= 1'b0;
                                    sda_oe <= 1'b0;
                                    phase  <= 2'd2;
                                end
                                2'd2: begin
                                    // Tiempo libre t_BUF con ambas lineas altas
                                    scl_oe <= 1'b0;
                                    sda_oe <= 1'b0;
                                    phase  <= 2'd3;
                                end
                                default: begin
                                    bus_held <= 1'b0;
                                    if (do_twr_after_stop && (T_WR_CYCLES > 0)) begin
                                        twr_cnt <= 32'd0;
                                        state   <= ST_TWR_WAIT;
                                    end else begin
                                        busy  <= 1'b0;
                                        done  <= 1'b1;
                                        state <= ST_IDLE;
                                    end
                                end
                            endcase
                        end else if (quarter_advance) begin
                            clk_cnt <= clk_cnt + 32'd1;
                        end
                    end

                    // --------------------------------------------------------
                    // Espera interna de programacion t_WR (bus completamente libre)
                    // --------------------------------------------------------
                    ST_TWR_WAIT: begin
                        sda_oe <= 1'b0;
                        scl_oe <= 1'b0;
                        if (twr_cnt >= (T_WR_CYCLES - 1)) begin
                            twr_cnt <= 32'd0;
                            busy    <= 1'b0;
                            done    <= 1'b1;
                            state   <= ST_IDLE;
                        end else begin
                            twr_cnt <= twr_cnt + 32'd1;
                        end
                    end

                    default: begin
                        state  <= ST_IDLE;
                        busy   <= 1'b0;
                        sda_oe <= 1'b0;
                        scl_oe <= 1'b0;
                    end
                endcase
            end
        end
    end

endmodule
