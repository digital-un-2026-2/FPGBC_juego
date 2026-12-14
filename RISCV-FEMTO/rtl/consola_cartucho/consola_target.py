#!/usr/bin/env python3
"""
consola_target.py - SoC de la consola FPGBC para el equipo de juego.

Es el SoC OFICIAL de FPGBC_digital_UN (soc/FPGBC_unal_target.py: FemtoRV
"intermissum" con interrupciones, pantalla MIPI con video_scene, 8 botones,
UART por el GB Link) MAS lo que todavia le falta para ser una consola:

  1. El CARTUCHO como memoria: region de 64 KB en 0x2000_0000 (cartucho.py).
  2. ARRANQUE DESDE EL CARTUCHO: la BIOS de LiteX primero espera unos
     instantes por litex_term (serialboot) y, si no llega nada, salta a
     0x2000_0000 (ROM_BOOT_ADDRESS). Alli esta cart_boot, que copia el juego
     del cartucho a la RAM y lo ejecuta (rapido, sin XIP).
  3. Las ROMs graficas del juego (raqueta, pelota, fuente completa, cancha)
     encima de las del submodulo FPGBC_pantalla, sin modificarlo.

No se modifica ningun archivo de FPGBC_digital_UN: este script lo importa.

Uso (dentro de "pixi shell" de FPGBC_digital_UN):

  python3 soc/consola_target.py --build --load
  python3 soc/consola_target.py --build --load --integrated-main-ram-size 0   # 4 MB de PSRAM
  python3 soc/consola_target.py --build --cart-invertir                        # si D0..D7 estan al reves

Variables:
  FPGBC_DIGITAL_UN  ruta del repositorio de arquitectura
                    (por defecto: ../../../FPGBC_digital_UN, repos lado a lado)
"""

import os
import shutil
import sys
from pathlib import Path

AQUI = Path(__file__).resolve().parent
DIGITAL_UN = Path(os.environ.get("FPGBC_DIGITAL_UN", AQUI / ".." / ".." / ".." / "FPGBC_digital_UN")).resolve()
if not (DIGITAL_UN / "soc" / "FPGBC_unal_target.py").exists():
    sys.exit(f"No encuentro FPGBC_digital_UN en {DIGITAL_UN}. Define FPGBC_DIGITAL_UN=/ruta/al/repo")
sys.path.insert(0, str(DIGITAL_UN / "soc"))
sys.path.insert(0, str(AQUI))

from litex.soc.integration.builder import Builder  # noqa: E402
from litex.soc.integration.soc import SoCRegion    # noqa: E402

import FPGBC_unal_platform                          # noqa: E402
from FPGBC_unal_target import BaseSoC               # noqa: E402  (SoC oficial)
from cartucho import CART_IO, Cartucho              # noqa: E402

CART_BASE = 0x2000_0000
CART_SIZE = 0x0001_0000          # 64 KB: todo el bus del cartucho
ROMS_GRAFICAS = ("hud_font.hex", "sprite_pattern.hex", "sprite_fixed_pattern.hex",
                 "sprite_cannon.hex", "background_rgb.hex")


class ConsolaSoC(BaseSoC):
    def __init__(self, con_cartucho=True, arranque_cartucho=True, cart_t_acc=8,
                 cart_invertir=False, roms=None, rom_dir=None, **kwargs):
        BaseSoC.__init__(self, rom_dir=rom_dir, **kwargs)

        # ROMs graficas del juego (se copian DESPUES de que video_scene puso las suyas)
        if roms is not None and rom_dir is not None:
            for nombre in ROMS_GRAFICAS:
                origen = Path(roms) / nombre
                if origen.exists():
                    shutil.copyfile(origen, Path(rom_dir) / nombre)

        if con_cartucho:
            self.platform.add_extension(CART_IO)
            self.cart = Cartucho(self.platform, self.platform.request("cartucho"),
                                 t_acc=cart_t_acc, invertir=cart_invertir)
            self.bus.add_slave("cart", self.cart.bus,
                               SoCRegion(origin=CART_BASE, size=CART_SIZE, mode="rwx"))
            if arranque_cartucho:
                # La BIOS salta aqui si nadie carga un programa por litex_term
                self.add_constant("ROM_BOOT_ADDRESS", CART_BASE)


def main():
    from litex.build.parser import LiteXArgumentParser

    parser = LiteXArgumentParser(platform=FPGBC_unal_platform.Platform,
                                 description="Consola FPGBC: SoC oficial + cartucho.")
    parser.add_target_argument("--sys-clk-freq", default=40e6, type=float, help="Reloj del sistema.")
    parser.add_target_argument("--sin-cartucho", action="store_true", help="No agregar el cartucho.")
    parser.add_target_argument("--sin-arranque-cartucho", action="store_true",
                               help="La BIOS no salta al cartucho (solo litex_term).")
    parser.add_target_argument("--cart-t-acc", default=8, type=int,
                               help="Ciclos de espera por byte leido del cartucho (25 ns c/u).")
    parser.add_target_argument("--cart-invertir", action="store_true",
                               help="Voltear D0..D7 (usar si cart_test dice que estan al reves).")
    parser.add_target_argument("--roms", default=str(AQUI / "roms_pong"),
                               help="Carpeta con las ROMs graficas del juego ('' = las de FPGBC_pantalla).")
    parser.add_argument("--video", choices=("framebuffer", "colorbars", "terminal", "scene"), default="scene")
    parser.set_defaults(
        cpu_type="femtorv",
        cpu_variant="intermissum",
        toolchain="apicula",
        integrated_main_ram_size=0x4000,
        output_dir=str(AQUI.parent / "build" / "consola"),
    )
    args = parser.parse_args()
    output_dir = Path(parser.builder_argdict.get("output_dir"))

    soc = ConsolaSoC(
        toolchain=args.toolchain,
        sys_clk_freq=args.sys_clk_freq,
        with_game_buttons=True,
        video=args.video,
        rom_dir=output_dir / "gateware",
        con_cartucho=not args.sin_cartucho,
        arranque_cartucho=not args.sin_arranque_cartucho,
        cart_t_acc=args.cart_t_acc,
        cart_invertir=args.cart_invertir,
        roms=args.roms or None,
        **parser.soc_argdict,
    )

    builder = Builder(soc, **parser.builder_argdict)
    builder.add_software_package(name="lib_unal", src_dir=str(DIGITAL_UN / "firmware" / "lib_unal"))
    builder.add_software_library(name="lib_unal")
    builder.build(**parser.toolchain_argdict, run=args.build)

    if args.load:
        prog = soc.platform.create_programmer()
        prog.load_bitstream(builder.get_bitstream_filename(mode="sram"))


if __name__ == "__main__":
    main()
