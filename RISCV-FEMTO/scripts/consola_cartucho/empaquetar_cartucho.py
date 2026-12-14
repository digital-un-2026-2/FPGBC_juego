#!/usr/bin/env python3
"""
empaquetar_cartucho.py - Arma la imagen del cartucho con el juego para la FemtoRV.

  python3 empaquetar_cartucho.py cart_boot.bin pong.bin pong_cartucho.gb \
          --destino 0x40000000 --titulo "PONG RISCV"

  cart_boot.bin : arranque (cart_boot.S), va en 0x0000
  pong.bin      : el juego, EXACTAMENTE el mismo .bin que se carga con
                  "litex_term --kernel=pong.bin" (enlazado para main_ram)
  --destino     : donde lo copia cart_boot (MAIN_RAM_BASE de generated/mem.h)
  --entrada     : donde salta al terminar (por defecto = destino)

Imagen resultante:
  0x0000  cart_boot          0x0100  cabecera estilo Game Boy
  0x0150  descriptor FRV1    0x0200  juego
Se rellena con 0xFF (flash borrada) hasta la siguiente potencia de 2 >= 32 KB.
La extension .gb es solo para el quemador (Quemador/pc/fpgbc_cart.py) y
FlashGBX: por dentro es codigo RISC-V, no un juego de Game Boy.
"""
import argparse
import struct
import sys

DESC = 0x150
PAYLOAD = 0x200
MAGIC = b"FRV1"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("arranque")
    ap.add_argument("juego")
    ap.add_argument("salida")
    ap.add_argument("--destino", type=lambda s: int(s, 0), default=0x40000000)
    ap.add_argument("--entrada", type=lambda s: int(s, 0), default=None)
    ap.add_argument("--titulo", default="FEMTORV GAME")
    ap.add_argument("--ram", type=lambda s: int(s, 0), default=None,
                    help="tamano de main_ram, para avisar si el juego no cabe")
    a = ap.parse_args()

    boot = open(a.arranque, "rb").read()
    juego = open(a.juego, "rb").read()
    if len(boot) > 0x100:
        sys.exit(f"ERROR: cart_boot ocupa {len(boot)} bytes (maximo 256)")
    if a.ram is not None and len(juego) > a.ram:
        sys.exit(f"ERROR: el juego ({len(juego)} B) no cabe en main_ram ({a.ram} B)")
    juego += bytes((-len(juego)) % 4)              # palabras completas
    entrada = a.destino if a.entrada is None else a.entrada

    total = PAYLOAD + len(juego)
    tam = 0x8000
    while tam < total:
        tam *= 2
    if tam > 8 * 1024 * 1024:
        sys.exit("ERROR: no cabe en la flash de 8 MB del cartucho")

    img = bytearray(b"\xFF" * tam)
    img[0:len(boot)] = boot
    img[0x100:0x150] = bytes(0x50)
    titulo = a.titulo.upper().encode("ascii")[:15]
    img[0x134:0x134 + len(titulo)] = titulo
    img[0x147] = 0x19                                  # MBC5
    img[0x148] = {0x8000 << i: i for i in range(9)}[tam]  # tamano de ROM
    img[0x149] = 0x00
    img[0x14A] = 0x01
    suma = 0
    for b in img[0x134:0x14D]:
        suma = (suma - b - 1) & 0xFF
    img[0x14D] = suma
    img[DESC:DESC + 16] = MAGIC + struct.pack("<III", len(juego), a.destino, entrada)
    img[DESC + 16:PAYLOAD] = bytes(PAYLOAD - DESC - 16)
    img[PAYLOAD:PAYLOAD + len(juego)] = juego

    open(a.salida, "wb").write(img)
    print(f"{a.salida}: juego de {len(juego)} bytes -> RAM 0x{a.destino:08X}, "
          f"imagen de {tam // 1024} KB")


if __name__ == "__main__":
    main()
