`timescale 1ns/1ps
// ============================================================================
// tb_buttons.v - Testbench unitario para perip_buttons.v (antirrebote 8 ch)
//
// Verifica:
//   1. Estado inicial en reposo (btn_i = 8'hFF activo bajo -> BTN_STATE = 0x00).
//   2. Rechazo de glitches/rebotes menores a DEBOUNCE_CYCLES (16 ciclos en TB).
//   3. Aceptacion tras DEBOUNCE_CYCLES estables en los 8 canales individuales.
//   4. Rechazo de rebote al soltar y retorno limpio a 0 al estabilizarse.
// ============================================================================
module tb_buttons;
    localparam integer DB_CYC = 16;

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #12.5 clk = ~clk;

    reg        cs = 0, rd = 0;
    reg [4:0]  addr = 0;
    reg [7:0]  btn_n = 8'hFF;
    wire [31:0] d_out;

    perip_buttons #(
        .ACTIVE_LOW      (1),
        .DEBOUNCE_CYCLES (DB_CYC)
    ) dut (
        .clk(clk), .rst(rst), .cs(cs), .addr(addr), .rd(rd),
        .btn_i(btn_n), .d_out(d_out)
    );

    task read_reg(input [4:0] a, output [31:0] v);
        begin
            @(negedge clk);
            cs = 1'b1; rd = 1'b1; addr = a;
            @(posedge clk); #1;
            v = d_out;
            @(negedge clk);
            cs = 1'b0; rd = 1'b0;
        end
    endtask

    reg [31:0] val, raw;
    integer ch;

    initial begin
        $dumpfile("simulation/results/tb_buttons.vcd");
        $dumpvars(0, tb_buttons);

        rst = 1'b1;
        btn_n = 8'hFF;
        repeat (6) @(negedge clk);
        rst = 1'b0;
        repeat (4) @(negedge clk);

        read_reg(5'h00, val);
        if (val !== 32'h0000_0000) $fatal(1, "FAIL reposo inicial: %h", val);

        // 1. Glitch de 6 ciclos en START (bit 6) -> NO debe cambiar BTN_STATE
        btn_n[6] = 1'b0;
        repeat (6) @(negedge clk);
        btn_n[6] = 1'b1;
        repeat (6) @(negedge clk);
        read_reg(5'h00, val);
        if (val !== 32'h0000_0000) $fatal(1, "FAIL: glitch corto paso el antirrebote (%h)", val);

        // 2. Probar los 8 canales uno por uno con pulsacion estable (> DB_CYC + sync)
        for (ch = 0; ch < 8; ch = ch + 1) begin
            btn_n = ~(8'h01 << ch);
            repeat (DB_CYC + 4) @(negedge clk);
            read_reg(5'h00, val);
            read_reg(5'h04, raw);
            if (val[7:0] !== (8'h01 << ch) || raw[7:0] !== (8'h01 << ch))
                $fatal(1, "FAIL canal %0d: state=%h raw=%h", ch, val, raw);
        end

        // 3. Rebote al soltar: bajar todo a reposo 5 ciclos, rebotar 4 ciclos, luego reposo estable
        btn_n = 8'hFF;
        repeat (5) @(negedge clk);
        btn_n = 8'h7F; // rebote canal 7
        repeat (4) @(negedge clk);
        read_reg(5'h00, val);
        if (val[7] !== 1'b1) $fatal(1, "FAIL: rebote al soltar cambio estado prematuramente (%h)", val);

        btn_n = 8'hFF;
        repeat (DB_CYC + 4) @(negedge clk);
        read_reg(5'h00, val);
        if (val !== 32'h0000_0000) $fatal(1, "FAIL: no volvio a reposo tras soltar (%h)", val);

        $display("PASS [tb_buttons]: 8 canales, rechazo de rebotes y estado estable verificados.");
        $finish;
    end
endmodule
