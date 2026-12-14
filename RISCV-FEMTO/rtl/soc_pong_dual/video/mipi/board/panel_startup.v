// Prearranque del LCD. PANEL_CTRL es el pulso de arranque activo alto;
// el TOP lo conecta al pin 26. No presupone la función en el LCD.
module panel_startup #(
    parameter integer INITIAL_TICKS = 15_474_682, // 281,358 ms a 55 MHz
    parameter integer FINAL_TICKS = 5_500_000     // 100 ms a 55 MHz
) (
    input CLK_REF, CLK_BYTE, CUT,
    input LP_DRIVEN, READY, LOCK,
    output reg [5:0] PRE_LP_PN, // {CLK_PN, D1_PN, D0_PN}, P primero en cada par
    output PRE_LP_ACTIVE, INIT_ENABLE,
    output reg PANEL_CTRL
);
  localparam [2:0] WAIT_LP = 0, INITIAL_IDLE = 1, EARLY_LP = 2, GUARD = 3,
                   WAIT_RECOVERY = 4, PREAMBLE = 5, FINAL_IDLE = 6, HANDOFF = 7;
  localparam [1:0] WAIT_REQUEST = 0, PULSE = 1, RECOVER = 2, RELEASED = 3;

  wire RST_REF;
  reg [2:0] BYTE_STATE, SYMBOL_INDEX;
  reg [23:0] BYTE_LEFT;
  reg [1:0] REF_STATE;
  reg [12:0] REF_LEFT;
  reg PULSE_REQ, PRE_LP_REQ;
  reg INIT_GRANT;
  (* async_reg = "true" *) reg [1:0] PULSE_SYNC, PRE_LP_SYNC;

  phy_supervisor_reset_sync ref_reset (
      .CLK(CLK_REF), .RESET_IN(CUT), .RESET_OUT(RST_REF)
  );

  // CUT se afirma sin relojes. El supervisor y el PHY Gowin lo liberan
  // después del rearme de byte en ↓, antes del siguiente ↑ de esta FSM.
  always @(posedge CLK_BYTE or posedge CUT) begin
    if (CUT) PRE_LP_SYNC <= 0;
    else PRE_LP_SYNC <= {PRE_LP_SYNC[0], PRE_LP_REQ};
  end

  always @(posedge CLK_REF or posedge RST_REF) begin
    if (RST_REF) PULSE_SYNC <= 0;
    else PULSE_SYNC <= {PULSE_SYNC[0], PULSE_REQ};
  end

  function [5:0] symbol_ticks(input [2:0] index);
    case (index)
      0, 2, 4: symbol_ticks = 6;
      1:       symbol_ticks = 5;
      3:       symbol_ticks = 33;
      default: symbol_ticks = 1;
    endcase
  endfunction

  assign PRE_LP_ACTIVE = !CUT && BYTE_STATE != HANDOFF;
  assign INIT_ENABLE = !CUT && BYTE_STATE == HANDOFF && INIT_GRANT;

  // La concesión cambia en el mismo ↓ que entrega la selección de pads
  // al transmisor. El siguiente ↑ es la primera posible admisión LPDT.
  // CUT y el estado ya cancelan la concesión incluso sin un ↓.
  always @(negedge CLK_BYTE) INIT_GRANT <= BYTE_STATE == HANDOFF;

  always @* begin
    PRE_LP_PN = 6'b11_11_11;
    if (BYTE_STATE == EARLY_LP) PRE_LP_PN = 6'b01_01_01; // evento idealizado
    else if (BYTE_STATE == PREAMBLE) begin
      case (SYMBOL_INDEX)
        0, 4: PRE_LP_PN[1:0] = 2'b10;
        2:    PRE_LP_PN[1:0] = 2'b01;
        default: PRE_LP_PN[1:0] = 2'b00;
      endcase
    end
  end

  // Las fases cambian en ↑ y el PHY presenta los símbolos en el siguiente ↓.
  // Desde ese ↓, cada carga N-1 mantiene una fase de N ciclos.
  always @(posedge CLK_BYTE or posedge CUT) begin
    if (CUT) begin
      BYTE_STATE <= WAIT_LP;
      SYMBOL_INDEX <= 0;
      BYTE_LEFT <= 0;
      PULSE_REQ <= 0;
    end else if (BYTE_LEFT != 0) BYTE_LEFT <= BYTE_LEFT - 1'b1;
    else begin
      case (BYTE_STATE)
        WAIT_LP: if (LP_DRIVEN) begin
          BYTE_STATE <= INITIAL_IDLE;
          // LP_DRIVEN se publicó en el ↓ anterior. Este primer ↑ ya
          // consume el ciclo que termina en el siguiente ↓.
          BYTE_LEFT <= INITIAL_TICKS - 2;
        end
        INITIAL_IDLE: if (READY && LOCK) begin
          BYTE_STATE <= EARLY_LP;
          BYTE_LEFT <= 24'd420;
        end
        EARLY_LP: begin
          BYTE_STATE <= GUARD;
          BYTE_LEFT <= 24'd20280;
        end
        GUARD: begin
          BYTE_STATE <= WAIT_RECOVERY;
          PULSE_REQ <= 1'b1;
        end
        WAIT_RECOVERY: if (PRE_LP_SYNC[1] && READY && LOCK) begin
          BYTE_STATE <= PREAMBLE;
          SYMBOL_INDEX <= 0;
          BYTE_LEFT <= symbol_ticks(0) - 1'b1;
        end
        PREAMBLE: begin
          if (SYMBOL_INDEX == 4) begin
            BYTE_STATE <= FINAL_IDLE;
            BYTE_LEFT <= FINAL_TICKS - 1;
          end else begin
            SYMBOL_INDEX <= SYMBOL_INDEX + 1'b1;
            BYTE_LEFT <= symbol_ticks(SYMBOL_INDEX + 1'b1) - 1'b1;
          end
        end
        FINAL_IDLE: if (READY && LOCK) BYTE_STATE <= HANDOFF;
        HANDOFF: begin end
      endcase
    end
  end

  always @(posedge CLK_REF or posedge RST_REF) begin
    if (RST_REF) begin
      REF_STATE <= WAIT_REQUEST;
      REF_LEFT <= 0;
      PANEL_CTRL <= 0;
      PRE_LP_REQ <= 0;
    end else if (REF_LEFT != 0) REF_LEFT <= REF_LEFT - 1'b1;
    else begin
      case (REF_STATE)
        WAIT_REQUEST: if (PULSE_SYNC[1]) begin
          REF_STATE <= PULSE;
          REF_LEFT <= 13'd7999;
          PANEL_CTRL <= 1'b1;
        end
        PULSE: begin
          REF_STATE <= RECOVER;
          REF_LEFT <= 13'd8011;
          PANEL_CTRL <= 1'b0;
        end
        RECOVER: begin
          REF_STATE <= RELEASED;
          PRE_LP_REQ <= 1'b1;
        end
        RELEASED: begin end
      endcase
    end
  end

`ifndef SYNTHESIS
  initial if (INITIAL_TICKS < 2 || INITIAL_TICKS > 16_777_216 ||
              FINAL_TICKS < 1 || FINAL_TICKS > 16_777_216)
    $fatal(1, "PANEL_STARTUP: las esperas deben caber en el contador de byte");
`endif
endmodule
