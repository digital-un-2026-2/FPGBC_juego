"""
cartucho.py - Periferico LiteX para leer y escribir el cartucho de la FPGBC.

Envuelve el Verilog de rtl/cart_bus_wb.v (control + datapath) y lo conecta:
  * al bus Wishbone del SoC como una region de memoria de 64 KB
    (lo que la CPU ve en esa region es el bus del cartucho, byte a byte);
  * a los pines del conector del cartucho y a los level shifters.

CSRs (quedan en generated/csr.h como cart_*):
  cart_config.t_acc     ciclos de espera por byte leido (reset = t_acc)
  cart_config.invertir  1 = voltea D0..D7 (por si el cableado esta al reves)

Los pines se agregan a la plataforma con CART_IO (no hace falta tocar
FPGBC_unal_platform.py, que todavia dice "#Cartridge TODO").
"""

import os

from migen import ClockSignal, Instance, ResetSignal, TSTriple

from litex.build.generic_platform import IOStandard, Pins, Subsignal
from litex.gen import LiteXModule
from litex.soc.interconnect import wishbone
from litex.soc.interconnect.csr import CSRField, CSRStorage

RTL_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "rtl")

# Pines del cartucho en la GW2AR-LV18EQ144 (mismos de FPGBC_cartucho/cart_flash/test/gw2ar_eq144.cst,
# que es con los que corre la calculadora desde el cartucho).
CART_IO = [
    ("cartucho", 0,
        Subsignal("a",     Pins("64 65 66 67 68 69 70 71 72 76 78 79 80 82 83 84")),  # A0..A15
        Subsignal("d",     Pins("45 44 43 42 41 40 39 38")),                          # D0..D7
        Subsignal("clk",   Pins("60")),
        Subsignal("wr_n",  Pins("61")),
        Subsignal("rd_n",  Pins("62")),
        Subsignal("cs_n",  Pins("63")),
        Subsignal("ctrl_oe", Pins("48")),   # OE del YF04E (senales de control)
        Subsignal("dir",   Pins("59")),     # DIR del LJ24SA (datos): 1 = cartucho -> FPGA
        IOStandard("LVCMOS33"),
    ),
]


class Cartucho(LiteXModule):
    def __init__(self, platform, pads, t_acc=8, invertir=False):
        # Region de 64 KB, direccion por palabra (14 bits de palabra)
        self.bus = wishbone.Interface(data_width=32, address_width=32, addressing="word")

        self._config = CSRStorage(fields=[
            CSRField("t_acc", size=8, reset=t_acc,
                     description="Ciclos de espera por byte leido (25 ns c/u a 40 MHz)."),
            CSRField("invertir", size=1, reset=int(invertir),
                     description="1 = voltea el orden de D0..D7."),
        ])

        # # #

        d = TSTriple(8)
        self.specials += d.get_tristate(pads.d)

        self.specials += Instance("cart_bus_wb",
            i_clk      = ClockSignal("sys"),
            i_rst      = ResetSignal("sys"),
            i_wb_adr   = self.bus.adr[:14],
            i_wb_dat_w = self.bus.dat_w,
            o_wb_dat_r = self.bus.dat_r,
            i_wb_sel   = self.bus.sel,
            i_wb_cyc   = self.bus.cyc,
            i_wb_stb   = self.bus.stb,
            i_wb_we    = self.bus.we,
            o_wb_ack   = self.bus.ack,
            i_t_acc    = self._config.fields.t_acc,
            i_invertir = self._config.fields.invertir,
            o_cart_a   = pads.a,
            i_cart_d_i = d.i,
            o_cart_d_o = d.o,
            o_cart_d_oe = d.oe,
            o_cart_rd_n = pads.rd_n,
            o_cart_wr_n = pads.wr_n,
            o_cart_cs_n = pads.cs_n,
            o_cart_dir  = pads.dir,
        )
        # Reloj del cartucho sin usar (como en la calculadora) y shifter de control habilitado
        self.comb += [
            pads.clk.eq(0),
            pads.ctrl_oe.eq(1),
        ]
        self.comb += self.bus.err.eq(0)

        for f in ("cart_bus_wb.v", "cart_bus_control.v", "cart_bus_datapath.v"):
            platform.add_source(os.path.join(RTL_DIR, f))
