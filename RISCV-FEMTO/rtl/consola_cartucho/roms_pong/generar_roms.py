#!/usr/bin/env python3
"""
generar_roms.py - Genera las ROMs graficas del Pong para el motor video_scene.

  python3 generar_roms.py            (escribe los .hex en esta carpeta)

consola_target.py copia estos archivos encima de los de FPGBC_pantalla al
sintetizar, asi el submodulo de pantalla queda intacto.

  sprite_pattern.hex        patron 0 = raqueta (2 px x 8 -> 4 x 16 logicos)
  sprite_fixed_pattern.hex  patron 1 = pelota  (2 x 2   -> 4 x 4 logicos)
  sprite_cannon.hex         patron 2 = raqueta tambien (libre para otro juego)
  hud_font.hex              fuente del HUD con A-Z, 0-9 y : > - ! .
                            (la original solo trae 0-9 : N O P S T U)
  background_rgb.hex        fondo 24x24: cancha con paredes y red

Geometria (debe coincidir con hal_scene.c): el juego trabaja en 160x144 y se
dibuja a la mitad, desplazado (OFS_X, OFS_Y) = (20, 28) en la rejilla de 120x120.
Cada pixel del fondo mide 5x5 logicos.
"""
import os

AQUI = os.path.dirname(os.path.abspath(__file__))

# Glifos 8x8 (bit 7 = izquierda), los mismos de pongv2/tiles.c
DIGITOS = [
    "3C666E7666663C00", "1838181818187E00", "3C66060C18307E00", "3C66061C06663C00",
    "0C1C3C6C7E0C0C00", "7E607C0606663C00", "1C30607C66663C00", "7E660C1818181800",
    "3C66663C66663C00", "3C66663E060C3800",
]
LETRAS = [
    "3C66667E66666600", "7C66667C66667C00", "3C66606060663C00", "786C6666666C7800",
    "7E60607C60607E00", "7E60607C60606000", "3C66606E66663E00", "6666667E66666600",
    "7E18181818187E00", "1E06060666663C00", "666C7870786C6600", "6060606060607E00",
    "C6EEFED6C6C6C600", "66767E7E6E666600", "3C66666666663C00", "7C66667C60606000",
    "3C6666666E6C3600", "7C66667C786C6600", "3C66603C06663C00",
    "7E18181818181800", "6666666666663C00", "66666666663C1800", "C6C6C6D6FEEEC600",
    "66663C183C666600", "6666663C18181800", "7E060C1830607E00",
]
EXTRA = {
    ":": "0018180000181800",
    ">": "60787E7F7E786000",   # cursor del menu (TILE_CURSOR)
    "-": "0000007E00000000",
    "!": "1818181818001800",
    ".": "0000000000181800",
}


def escribir_font():
    font = [[0] * 8 for _ in range(128)]
    for i, g in enumerate(DIGITOS):
        font[ord("0") + i] = list(bytes.fromhex(g))
    for i, g in enumerate(LETRAS):
        font[ord("A") + i] = list(bytes.fromhex(g))
    for c, g in EXTRA.items():
        font[ord(c)] = list(bytes.fromhex(g))
    lineas = ["// Generado por generar_roms.py: ASCII * 8 + fila, bit 7 a la izquierda."]
    for base in range(0, 128, 2):
        lineas.append(" ".join(f"{b:02x}" for b in font[base] + font[base + 1]))
    open(os.path.join(AQUI, "hud_font.hex"), "w").write("\n".join(lineas) + "\n")


def escribir_patron(nombre, filas):
    open(os.path.join(AQUI, nombre), "w").write("\n".join(f"{b:02x}" for b in filas) + "\n")


def escribir_fondo():
    NEGRO = "000000"
    CANCHA = "0a2a18"      # verde oscuro
    PARED = "c8c8c8"       # gris claro
    RED = "3c6a4c"         # verde claro (punteada)
    px = []
    for fila in range(24):
        for col in range(24):
            c = NEGRO
            if 4 <= col <= 19 and 7 <= fila <= 19:
                c = CANCHA
                if fila in (7, 19):
                    c = PARED
                elif col == 11 and fila % 2 == 0:
                    c = RED
            px.append(c)
    open(os.path.join(AQUI, "background_rgb.hex"), "w").write("\n".join(px) + "\n")


if __name__ == "__main__":
    escribir_font()
    raqueta = [0xC0] * 8
    pelota = [0xC0, 0xC0, 0, 0, 0, 0, 0, 0]
    escribir_patron("sprite_pattern.hex", raqueta)
    escribir_patron("sprite_fixed_pattern.hex", pelota)
    escribir_patron("sprite_cannon.hex", raqueta)
    escribir_fondo()
    print("ROMs generadas en", AQUI)
