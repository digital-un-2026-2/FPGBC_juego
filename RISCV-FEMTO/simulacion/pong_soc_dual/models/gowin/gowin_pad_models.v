// Modelos funcionales de prueba, NO modelos eléctricos ni bibliotecas Gowin.
`timescale 1ns/1ps
module IBUF(input I, output O);
  assign O = I;
endmodule

module OBUF(input I, output O);
  assign O = I;
endmodule
