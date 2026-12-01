`timescale 1ns/1ps
// ============================================================================
// perip_buttons.v - Periferico de 8 botones FPGBC con sincronizador y antirrebote
//
// Orden de bits alineado 1:1 con firmware/common/hal.h:
//   bit 0: UP     (Pin 101)
//   bit 1: DOWN   (Pin 100)
//   bit 2: LEFT   (Pin 102)
//   bit 3: RIGHT  (Pin 99)
//   bit 4: A      (Pin 51)
//   bit 5: B      (Pin 50)
//   bit 6: START  (Pin 97)
//   bit 7: SELECT (Pin 98)
//
// Mapa de registros (Base 0x0041_0000):
//   +0x00 BTN_STATE : [7:0] estado filtrado con antirrebote (1 = presionado)
//   +0x04 BTN_RAW   : [7:0] estado sincronizado sin antirrebote (diagnostico)
// ============================================================================
module perip_buttons #(
    parameter integer ACTIVE_LOW      = 1,
    parameter integer DEBOUNCE_CYCLES = 400_000  // 10 ms a 40 MHz
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        cs,
    input  wire [4:0]  addr,
    input  wire        rd,
    input  wire [7:0]  btn_i,
    output reg  [31:0] d_out
);
    localparam integer CNT_W = (DEBOUNCE_CYCLES > 1) ? $clog2(DEBOUNCE_CYCLES) : 1;
    localparam [4:0]   A_STATE = 5'h00,
                       A_RAW   = 5'h04;

    wire [7:0] idle_level = ACTIVE_LOW ? 8'hFF : 8'h00;

    // Sincronizador 2-FF
    reg [7:0] sync1;
    reg [7:0] sync2;
    always @(posedge clk) begin
        if (rst) begin
            sync1 <= idle_level;
            sync2 <= idle_level;
        end else begin
            sync1 <= btn_i;
            sync2 <= sync1;
        end
    end

    wire [7:0] raw_pressed = ACTIVE_LOW ? ~sync2 : sync2;

    // Filtro antirrebote independiente por canal
    reg [7:0]         debounced;
    reg [CNT_W-1:0]   db_cnt [0:7];

    integer i;
    always @(posedge clk) begin
        if (rst) begin
            debounced <= 8'h00;
            for (i = 0; i < 8; i = i + 1)
                db_cnt[i] <= {CNT_W{1'b0}};
        end else begin
            for (i = 0; i < 8; i = i + 1) begin
                if (raw_pressed[i] != debounced[i]) begin
                    if (DEBOUNCE_CYCLES <= 1 || db_cnt[i] >= (DEBOUNCE_CYCLES - 1)) begin
                        debounced[i] <= raw_pressed[i];
                        db_cnt[i]    <= {CNT_W{1'b0}};
                    end else begin
                        db_cnt[i] <= db_cnt[i] + 1'b1;
                    end
                end else begin
                    db_cnt[i] <= {CNT_W{1'b0}};
                end
            end
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            d_out <= 32'd0;
        end else if (cs && rd) begin
            case (addr)
                A_STATE: d_out <= {24'b0, debounced};
                A_RAW:   d_out <= {24'b0, raw_pressed};
                default: d_out <= 32'd0;
            endcase
        end
    end

endmodule
