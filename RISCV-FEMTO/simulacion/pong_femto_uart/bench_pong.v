`timescale 1ns/1ps

module bench;

    reg CLK = 0;
    reg RESET = 0;
    reg RXD = 1;

    wire TXD;
    wire LEDS;

    // Periodo real de un bit UART en ns
    parameter BIT_PERIOD = 17200;

    // Reloj de 40 MHz
    always #12.5 CLK = ~CLK;

    SOC uut (
        .clk(CLK),
        .resetn(RESET),
        .LEDS(LEDS),
        .RXD(RXD),
        .TXD(TXD),
        .interrupt_request(1'b0)
    );

    // Transmitir un byte hacia el FemtoRV32
    task UART_WRITE_BYTE;
        input [7:0] data;
        integer i;

        begin

            // Bit de inicio
            RXD = 0;
            #(BIT_PERIOD);

            // Ocho bits de datos, LSB primero
            for (i = 0; i < 8; i = i + 1)
            begin
                RXD = data[i];
                #(BIT_PERIOD);
            end

            // Bit de parada
            RXD = 1;
            #(BIT_PERIOD);

        end
    endtask

    initial begin

        $dumpfile("build/sim_pong/pong.vcd");

        $dumpvars(0, TXD);
        $dumpvars(0, RXD);
        $dumpvars(0, RESET);

        #200;
        RESET = 1;

        $display("Iniciando simulacion de Pong");

        // Esperar aproximadamente 20 ms
        #20000000;

        // Pulsar START
        $display("Boton START");
        UART_WRITE_BYTE(8'h40);

        // Esperar 90 ms
        #90000000;

        // Liberar START
        $display("Liberar botones");
        UART_WRITE_BYTE(8'h00);

        // Esperar 90 ms
        #90000000;

        // Pulsar A para sacar la pelota
        $display("Boton A - Saque");
        UART_WRITE_BYTE(8'h10);

        // Esperar 90 ms
        #90000000;

        // Liberar A
        $display("Liberar botones");
        UART_WRITE_BYTE(8'h00);

    end

    initial begin

        // Duracion total: 420 ms
        #420000000;

        $display("Simulacion finalizada");

        $finish;

    end

endmodule
