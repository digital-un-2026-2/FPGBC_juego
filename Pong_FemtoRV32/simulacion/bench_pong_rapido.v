`timescale 1ns/1ps

module bench;

    reg CLK = 0;
    reg RESET = 0;
    reg RXD = 1;

    wire TXD;
    wire LEDS;

    // Periodo efectivo del bit UART: 1.6 us
    parameter BIT_PERIOD = 1600;

    always #12.5 CLK = ~CLK;

    SOC uut (
        .clk(CLK),
        .resetn(RESET),
        .LEDS(LEDS),
        .RXD(RXD),
        .TXD(TXD),
        .interrupt_request(1'b0)
    );

    // Cambiar el baud rate solamente en esta simulacion
    defparam uut.per_uart.baud = 576000;

    task UART_WRITE_BYTE;
        input [7:0] data;
        integer i;

        begin

            RXD = 0;
            #(BIT_PERIOD);

            for (i = 0; i < 8; i = i + 1)
            begin
                RXD = data[i];
                #(BIT_PERIOD);
            end

            RXD = 1;
            #(BIT_PERIOD);

        end
    endtask

    initial begin

        $dumpfile("build/sim_pong_rapido/pong.vcd");

        $dumpvars(0, TXD);
        $dumpvars(0, RXD);
        $dumpvars(0, RESET);

        #200;
        RESET = 1;

        $display("Iniciando Pong - UART rapido");

        #4000000;
        UART_WRITE_BYTE(8'h40);
        $display("START");

        #15000000;
        UART_WRITE_BYTE(8'h00);

        #15000000;
        UART_WRITE_BYTE(8'h10);
        $display("Saque");

        #15000000;
        UART_WRITE_BYTE(8'h00);

        #15000000;
        UART_WRITE_BYTE(8'h01);
        $display("Mover raqueta hacia arriba");

        #30000000;
        UART_WRITE_BYTE(8'h02);
        $display("Mover raqueta hacia abajo");

        #15000000;
        UART_WRITE_BYTE(8'h00);

    end

    initial begin

        #130000000;

        $display("Simulacion finalizada");

        $finish;

    end

endmodule
