#!/usr/bin/env python3
"""
bin2hex.py - Convierte un binario plano RV32I (.bin) a archivos .hex para $readmemh().

Soporta:
  - Salida de palabras de 32 bits little-endian (--out firmware.hex)
  - Salida opcional en 4 bancos de 8 bits (--lanes-prefix firmware_b) para inferencia
    limpia de BSRAM por byte-enable en Yosys/Gowin (firmware_b0.hex .. firmware_b3.hex).

Verifica estrictamente que el binario no exceda la capacidad configurada de BRAM
(por defecto 8192 palabras = 32 KiB) ni el limite opcional de codigo (--max-bytes).
"""

import argparse
import os
import struct
import sys


def convert_bin_to_hex(
    in_path: str,
    out_path: str,
    words: int = 8192,
    max_bytes: int | None = None,
    lanes_prefix: str | None = None,
) -> tuple[int, int]:
    with open(in_path, "rb") as f:
        data = f.read()

    ram_bytes = words * 4
    limit = ram_bytes if max_bytes is None else min(ram_bytes, max_bytes)

    if len(data) > limit:
        raise ValueError(
            f"Firmware excede el limite permitido: {len(data)} bytes > {limit} bytes "
            f"(BRAM configurada: {ram_bytes} bytes = {words} palabras)"
        )

    padded = data + bytes(ram_bytes - len(data))

    out_dir = os.path.dirname(os.path.abspath(out_path))
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)

    with open(out_path, "w", encoding="ascii") as out_f:
        for i in range(0, ram_bytes, 4):
            word = struct.unpack_from("<I", padded, i)[0]
            out_f.write(f"{word:08x}\n")

    if lanes_prefix:
        lane_dir = os.path.dirname(os.path.abspath(lanes_prefix))
        if lane_dir:
            os.makedirs(lane_dir, exist_ok=True)
        lane_files = [
            open(f"{lanes_prefix}{b}.hex", "w", encoding="ascii") for b in range(4)
        ]
        try:
            for i in range(0, ram_bytes, 4):
                for b in range(4):
                    lane_files[b].write(f"{padded[i + b]:02x}\n")
        finally:
            for lf in lane_files:
                lf.close()

    return len(data), ram_bytes


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Convierte binario RV32I a .hex (32-bit y opcionalmente 4 bancos de 8-bit)."
    )
    parser.add_argument("input_bin", help="Archivo binario plano generado por objcopy -O binary")
    parser.add_argument("-o", "--out", required=True, help="Archivo .hex de palabras de 32 bits")
    parser.add_argument(
        "--words",
        type=int,
        default=8192,
        help="Capacidad total de BRAM en palabras de 32 bits (default: 8192 = 32 KiB)",
    )
    parser.add_argument(
        "--max-bytes",
        type=int,
        default=None,
        help="Limite maximo de bytes para reservar margen de pila",
    )
    parser.add_argument(
        "--lanes-prefix",
        default=None,
        help="Prefijo para generar 4 archivos de 8 bits (<prefijo>0.hex .. <prefijo>3.hex)",
    )
    args = parser.parse_args()

    try:
        used, total = convert_bin_to_hex(
            args.input_bin,
            args.out,
            words=args.words,
            max_bytes=args.max_bytes,
            lanes_prefix=args.lanes_prefix,
        )
    except (OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    pct = (used * 100.0) / total if total else 0.0
    print(
        f"[bin2hex] OK: {used} B / {total} B ({pct:.1f}%) -> {args.out}"
        + (f" + {args.lanes_prefix}[0..3].hex" if args.lanes_prefix else "")
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
