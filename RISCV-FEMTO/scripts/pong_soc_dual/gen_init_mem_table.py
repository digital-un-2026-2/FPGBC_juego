"""Genera la tabla LP del panel o de la regresión capturada."""

import argparse
import hashlib
from pathlib import Path

ROM_SHA256 = "e68a62c8b9499de10a6034a9701137fc5b76478890022f9f310abd36689ea7b4"
ROM_WORDS = 223

# LT031MDZ4000: jdi_panel_init() y jdi_panel_on() (ver README raíz).
# Comando DCS con sus parámetros en hex, seguido de la espera en ms.
PANEL_INIT = (
    ("01", 20),
    ("B0 00", 5),
    ("E4 00 00 00 00 08", 0),
    ("D0 45 45 71", 0),
    ("6F 01", 0),
    ("11", 120),
    ("D0 52 4A 71", 0),
    ("BE FF 0F 00 18 04 04 00 5D", 0),
    ("BB 2F", 0),
    ("B0 2F", 20),
    ("29", 120),
)


def dcs_packet(command: bytes) -> bytes:
    if len(command) <= 2:
        header = bytes([0x05 if len(command) == 1 else 0x15]) + command.ljust(2, b"\0")
        tail = b""
    else:
        header = bytes([0x39]) + len(command).to_bytes(2, "little")
        crc = 0xFFFF
        for value in command:
            crc ^= value
            for _ in range(8):
                crc = (crc >> 1) ^ (0x8408 if crc & 1 else 0)
        tail = command + crc.to_bytes(2, "little")

    # Las seis máscaras de paridad DSI cubren los 24 bits de cabecera.
    masks = (0xF12CB7, 0xF2555B, 0x749A6D, 0xB8E38E, 0xDF03F0, 0xEFFC00)
    data = int.from_bytes(header, "little")
    ecc = sum(((data & mask).bit_count() % 2) << bit for bit, mask in enumerate(masks))
    return header + bytes([ecc]) + tail


def panel_words() -> list[int]:
    words = []
    for command, delay_ms in PANEL_INIT:
        words.extend(dcs_packet(bytes.fromhex(command)))
        words.append(0x300 | delay_ms)  # WAIT también delimita un paquete sin pausa.
    words.append(0x400)  # END
    return words


def captured_words(image: Path) -> list[int]:
    data = image.read_bytes()
    actual_sha = hashlib.sha256(data).hexdigest()
    if actual_sha != ROM_SHA256:
        raise ValueError(f"{image}: SHA-256 {actual_sha}; se esperaba {ROM_SHA256}")

    words = [int(line, 16) for line in data.decode("ascii").splitlines()]
    if len(words) != ROM_WORDS or any(not 0 <= word < (1 << 11) for word in words):
        raise ValueError(f"{image}: se requieren {ROM_WORDS} palabras de 11 bits")

    return words


def rom_case(words: list[int]) -> str:
    return "// Generado por gen_init_mem_table.py; no editar.\n" + "".join(
        f"      8'd{addr}: WORD = 11'h{word:03X};\n" for addr, word in enumerate(words)
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--capture", type=Path)
    source.add_argument("--panel", action="store_true")
    args = parser.parse_args()

    try:
        words = panel_words() if args.panel else captured_words(args.capture)
        args.output.write_text(rom_case(words), encoding="ascii", newline="\n")
    except (OSError, ValueError) as exc:
        parser.exit(1, f"{exc}\n")


if __name__ == "__main__":
    main()
