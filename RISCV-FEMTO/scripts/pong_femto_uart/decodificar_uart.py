#!/usr/bin/env python3
"""Reconstruye Pong exclusivamente desde TXD del VCD y los tiles de tiles.c."""
import argparse
import re
import struct
import zlib
from bisect import bisect_right
from pathlib import Path

W, H = 160, 144
MAP_W, MAP_H = 20, 18
SPRITES = 16
FRAME_SIZE = 446
PALETTE = [(224, 248, 208), (136, 192, 112), (52, 104, 86), (8, 24, 32)]


def read_vcd(path):
    times, levels = [], []
    t = 0
    with path.open() as f:
        header = []
        for line in f:
            header.append(line)
            if '$enddefinitions' in line:
                break
        header = ''.join(header)
        scale = re.search(r'\$timescale\s+(\d+)\s*(s|ms|us|ns|ps|fs)\s+\$end', header)
        if not scale:
            raise ValueError('No se encontro timescale del VCD')
        seconds = int(scale[1]) * {'s': 1, 'ms': 1e-3, 'us': 1e-6, 'ns': 1e-9, 'ps': 1e-12, 'fs': 1e-15}[scale[2]]
        ids = set(re.findall(r'\$var\s+\S+\s+1\s+(\S+)\s+TXD\s+\$end', header))
        if len(ids) != 1:
            raise ValueError(f'Se esperaba una señal TXD de un bit; encontradas: {ids}')
        code = ids.pop()
        for line in f:
            line = line.strip()
            if line.startswith('#'):
                t = int(line[1:])
            elif line and line[0] in '01xXzZ' and line[1:] == code:
                level = line[0].lower()
                if times and times[-1] == t:
                    levels[-1] = level
                elif not levels or levels[-1] != level:
                    times.append(t)
                    levels.append(level)
    return times, levels, t, seconds


def decode_uart(times, levels, end, bit_ticks):
    def sample(t):
        i = bisect_right(times, t) - 1
        return levels[i] if i >= 0 else 'x'
    data = bytearray()
    errors = 0
    next_start = 0
    for i in range(1, len(times)):
        t = times[i]
        if t < next_start or levels[i-1] != '1' or levels[i] != '0':
            continue
        if t + 9.5 * bit_ticks > end:
            break
        if sample(t + .5 * bit_ticks) != '0':
            continue
        bits = [sample(t + (1.5 + j) * bit_ticks) for j in range(8)]
        if sample(t + 9.5 * bit_ticks) != '1' or any(b not in '01' for b in bits):
            errors += 1
            continue
        data.append(sum(int(b) << j for j, b in enumerate(bits)))
        next_start = t + 9.5 * bit_ticks
    return bytes(data), errors


def read_tiles(path):
    text = re.sub(r'/\*.*?\*/|//[^\n]*', '', path.read_text(), flags=re.S)
    match = re.search(r'\bgame_tiles\s*\[[^\]]*\]\s*=\s*\{(.*?)\}', text, re.S)
    if not match:
        raise ValueError('No se encontro el arreglo game_tiles en tiles.c')
    rows = []
    for color, value in re.findall(r'\bC([123])\s*\(\s*(0[xX][0-9a-fA-F]+|\d+)\s*\)', match[1]):
        color, value = int(color), int(value, 0)
        rows.append([color if value & (1 << (7-x)) else 0 for x in range(8)])
    if len(rows) != 43 * 8:
        raise ValueError(f'Se esperaban 344 filas de tiles, se leyeron {len(rows)}')
    return [rows[i:i+8] for i in range(0, len(rows), 8)]


def find_frames(data, tile_count):
    pos = 0
    while True:
        pos = data.find(b'\xaa\x55', pos)
        if pos < 0 or pos + FRAME_SIZE > len(data):
            break
        packet = data[pos:pos+FRAME_SIZE]
        bg = packet[4:364]
        sprites = list(struct.iter_unpack('<Bhh', packet[364:444]))
        if (packet[-2:] == b'\x55\xaa' and max(bg) < tile_count
                and all(s[0] in (0, 1) for s in sprites)):
            yield int.from_bytes(packet[2:4], 'little'), bg, sprites
            pos += FRAME_SIZE
        else:
            pos += 1


def render(bg, sprites, tiles):
    pixels = bytearray(W*H)
    def draw(tile, x, y, transparent=False):
        for j, row in enumerate(tiles[tile]):
            for i, c in enumerate(row):
                if 0 <= x+i < W and 0 <= y+j < H and (c or not transparent):
                    pixels[(y+j)*W+x+i] = c
    for i, tile in enumerate(bg):
        draw(tile, (i % MAP_W)*8, (i // MAP_W)*8)
    # El protocolo no manda ID de tile de sprite: Pong usa 0..7=SOLID, 8=BALL.
    for i in range(8, -1, -1):
        visible, x, y = sprites[i]
        if visible:
            draw(3 if i == 8 else 1, x, y, True)
    return pixels


def save_png(path, pixels):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    raw = b''.join(b'\x00' + bytes(c for index in pixels[y*W:(y+1)*W] for c in PALETTE[index]) for y in range(H))
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W,H,8,2,0,0,0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('vcd', type=Path)
    p.add_argument('--tiles', required=True, type=Path)
    p.add_argument('--frames', type=int, default=2)
    p.add_argument('--bit-us', type=float, default=17.2)
    p.add_argument('--out', type=Path, default=Path('capturas'))
    args = p.parse_args()
    if args.frames < 1 or args.bit_us <= 0:
        p.error('--frames y --bit-us deben ser positivos')
    times, levels, end, seconds = read_vcd(args.vcd)
    data, errors = decode_uart(times, levels, end, args.bit_us*1e-6/seconds)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out/'uart_bytes.bin').write_bytes(data)
    print(f'Transiciones TXD: {len(times)}; tiempo VCD: {end*seconds*1000:.3f} ms')
    print(f'Bytes UART: {len(data)}; errores de trama detectados: {errors}')
    print('Primeros 24 bytes:', data[:24].hex(' '))
    tiles = read_tiles(args.tiles)
    count = 0
    for number, bg, sprites in find_frames(data, len(tiles)):
        path = args.out / f'frame_{count:03d}.png'
        save_png(path, render(bg, sprites, tiles))
        print(f'Frame {number} -> {path}')
        count += 1
        if count >= args.frames:
            break
    print(f'Frames completos reconstruidos: {count}')
    if count < args.frames:
        print('No hay suficientes paquetes completos validos en esta captura.')


if __name__ == '__main__':
    main()
