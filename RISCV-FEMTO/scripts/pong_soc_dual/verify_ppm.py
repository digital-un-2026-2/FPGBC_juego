#!/usr/bin/env python3
"""Verifica el frame RGB888 720x720 decodificado desde los pines MIPI HS de Pong."""

import argparse
from pathlib import Path
import sys


BORDER_RGB = (0x08, 0x0C, 0x18)
BG_RGB = (0x0C, 0x12, 0x20)
MID_RGB = (0x48, 0x70, 0xA0)
WALL_RGB = (0x70, 0xB0, 0xE0)
WHITE_RGB = (0xF8, 0xFC, 0xFF)
VALID_PPU_RGBS = {BG_RGB, MID_RGB, WALL_RGB, WHITE_RGB}


def load_ppm(path: Path):
    data = path.read_bytes()
    header_end = 0
    tokens = []
    idx = 0
    while len(tokens) < 4 and idx < len(data):
        while idx < len(data) and data[idx:idx + 1] in b" \t\r\n":
            idx += 1
        if idx < len(data) and data[idx:idx + 1] == b"#":
            while idx < len(data) and data[idx:idx + 1] != b"\n":
                idx += 1
            continue
        start = idx
        while idx < len(data) and data[idx:idx + 1] not in b" \t\r\n":
            idx += 1
        tokens.append(data[start:idx].decode("ascii"))
    if tokens != ["P6", "720", "720", "255"]:
        raise ValueError(f"Cabecera PPM inesperada: {tokens}")
    header_end = idx + 1  # salto de linea tras 255
    payload = data[header_end:]
    expected_len = 720 * 720 * 3
    if len(payload) != expected_len:
        raise ValueError(f"Tamano payload={len(payload)}, esperado={expected_len}")
    return payload


def pixel(buf: bytes, x: int, y: int):
    off = (y * 720 + x) * 3
    return (buf[off], buf[off + 1], buf[off + 2])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ppm", type=Path, help="Ruta a pong_title_mipi_720x720.ppm")
    args = parser.parse_args()

    buf = load_ppm(args.ppm)

    # 1. Verificar marco exterior uniforme (40px izq/der, 72px sup/inf)
    border_errors = 0
    for y in range(720):
        for x in range(720):
            px = pixel(buf, x, y)
            in_active = (40 <= x < 680) and (72 <= y < 648)
            if not in_active:
                if px != BORDER_RGB:
                    border_errors += 1
            else:
                if px not in VALID_PPU_RGBS:
                    raise AssertionError(
                        f"Color fuera de paleta PPU en ({x},{y}): {px}"
                    )
    if border_errors:
        raise AssertionError(f"Se encontraron {border_errors} pixeles corruptos en el marco exterior")

    # 2. Verificar replicacion entera exacta 4x4 en ventana activa 640x576
    top_banner_white = 0
    menu_white = 0
    palette_hist = {c: 0 for c in VALID_PPU_RGBS}

    for gy in range(144):
        for gx in range(160):
            ref = pixel(buf, 40 + gx * 4, 72 + gy * 4)
            palette_hist[ref] += 1
            for dy in range(4):
                for dx in range(4):
                    got = pixel(buf, 40 + gx * 4 + dx, 72 + gy * 4 + dy)
                    if got != ref:
                        raise AssertionError(
                            f"Bloque 4x4 roto en logica ({gx},{gy}) sub ({dx},{dy}): {got} != {ref}"
                        )
            if ref == WHITE_RGB:
                if 8 <= gy <= 35:
                    top_banner_white += 1
                elif 48 <= gy <= 125:
                    menu_white += 1

    if top_banner_white < 40 or menu_white < 40:
        raise AssertionError(
            f"Contenido Pong insuficiente: banner_white={top_banner_white}, menu_white={menu_white}"
        )

    print(
        f"PASS [verify_ppm]: 720x720 valido | marco 40px/72px uniforme | "
        f"160x144 escalado 4x4 exacto | titulo_px={top_banner_white}, menu_px={menu_white}, "
        f"paleta={ {k: v for k, v in palette_hist.items() if v > 0} }"
    )


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"FAIL [verify_ppm]: {exc}", file=sys.stderr)
        sys.exit(1)
