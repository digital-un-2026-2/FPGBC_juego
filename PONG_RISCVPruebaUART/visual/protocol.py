#!/usr/bin/env python3
"""Protocolo binario PONG-UART-TLM v2 (STATE 0x10, TILE_RAM 0x11, BG_ROW 0x12)."""

from dataclasses import dataclass
import struct
from typing import Iterable, List, Optional, Tuple, Union

SYNC0 = 0xAA
SYNC1 = 0x55
PKT_ID_STATE = 0x10
PKT_ID_TILE = 0x11
PKT_ID_BGROW = 0x12
PROTO_VERSION = 0x02

VALID_LENS = {
    PKT_ID_STATE: (15,),
    PKT_ID_TILE: (17,),
    PKT_ID_BGROW: (1, 3, 5, 7, 9, 11, 13, 21),
}

CTRL_SYNC = 0xC3
CMD_SET_BTN_P1 = 0x01
CMD_SET_BTN_P2 = 0x02
CMD_SET_AUTO = 0x03
CMD_SET_SOURCE = 0x04
CMD_SET_CABLE = 0x05
CMD_INJECT_NOISE = 0x06
CMD_RESET_FPGA = 0x07
CMD_SYNC_VRAM = 0x08

STATE_NAMES = {
    0: "TITULO / MENU",
    1: "SAQUE",
    2: "JUGANDO",
    3: "PAUSA",
    4: "FIN PARTIDA",
    5: "CONECTANDO",
    6: "SIN CONEXION",
}

ROLE_NAMES = {
    0: "1P vs IA",
    1: "1 VS 1 LOCAL",
    2: "MAESTRO (J1)",
    3: "ESCLAVO (J2)",
}

OVER_NAMES = {
    0: "",
    1: "GANASTE",
    2: "PERDISTE",
    3: "GANA J1",
    4: "GANA J2",
}


def _build_crc16_table() -> Tuple[int, ...]:
    tbl: List[int] = []
    for byte in range(256):
        crc = byte << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ 0x1021) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
        tbl.append(crc)
    return tuple(tbl)


CRC16_TABLE = _build_crc16_table()


def crc16_ccitt(data: bytes, init: int = 0xFFFF) -> int:
    """CRC-16/CCITT-FALSE (poly=0x1021, init=0xFFFF, sin reflexion ni xorout)."""
    crc = init
    table = CRC16_TABLE
    for byte in data:
        crc = ((crc << 8) ^ table[((crc >> 8) ^ byte) & 0xFF]) & 0xFFFF
    return crc


@dataclass
class PongTelemetryPacket:
    source_node: int
    role: int
    link_active: bool
    link_oe_err: bool
    bus_fault: bool
    auto_play: bool
    cable_ok: bool
    game_state: int
    p1_vis: bool
    p2_vis: bool
    ball_vis: bool
    p1_shake: bool
    p2_shake: bool
    over_result: int
    p1_x: int
    p1_y: int
    p2_x: int
    p2_y: int
    ball_x: int
    ball_y: int
    paddle_w: int
    paddle_h: int
    ball_s: int
    score1: int
    score2: int
    frame_seq: int
    link_rx_cnt: int
    link_tx_cnt: int

    @property
    def state_name(self) -> str:
        return STATE_NAMES.get(self.game_state, f"ST_{self.game_state}")

    @property
    def role_name(self) -> str:
        return ROLE_NAMES.get(self.role, f"ROL_{self.role}")

    @property
    def over_text(self) -> str:
        return OVER_NAMES.get(self.over_result, "")


@dataclass
class TileDataPacket:
    tile_idx: int
    data: bytes  # 16 bytes 2bpp formato Game Boy


@dataclass
class BgRowPacket:
    row_idx: int
    tiles: Tuple[int, ...]  # 20 indices de tile (0..63)


AnyTelemetryPacket = Union[PongTelemetryPacket, TileDataPacket, BgRowPacket]

_STATE_STRUCT = struct.Struct("<BBBBBBBBBBBHBB")
_CRC_STRUCT = struct.Struct("<H")


def _wrap_frame(pkt_id: int, payload: bytes) -> bytes:
    body = bytes([pkt_id, PROTO_VERSION, len(payload)]) + payload
    crc = crc16_ccitt(body)
    return bytes([SYNC0, SYNC1]) + body + _CRC_STRUCT.pack(crc)


def encode_telemetry_packet(pkt: PongTelemetryPacket) -> bytes:
    """Codifica un paquete STATE/OAM (PKT_ID=0x10, 22 bytes)."""
    src_flags = (
        (pkt.source_node & 1)
        | ((pkt.role & 3) << 1)
        | ((1 if pkt.link_active else 0) << 3)
        | ((1 if pkt.link_oe_err else 0) << 4)
        | ((1 if pkt.bus_fault else 0) << 5)
        | ((1 if pkt.auto_play else 0) << 6)
        | ((1 if pkt.cable_ok else 0) << 7)
    )
    vis_flags = (
        (1 if pkt.p1_vis else 0)
        | ((1 if pkt.p2_vis else 0) << 1)
        | ((1 if pkt.ball_vis else 0) << 2)
        | ((1 if pkt.p1_shake else 0) << 3)
        | ((1 if pkt.p2_shake else 0) << 4)
        | ((pkt.over_result & 7) << 5)
    )
    dims_pack = (
        (((pkt.paddle_h // 4) & 0xF) << 4)
        | (((pkt.paddle_w // 4) & 0x3) << 2)
        | ((pkt.ball_s // 4) & 0x3)
    )
    scores = ((pkt.score1 & 0xF) << 4) | (pkt.score2 & 0xF)
    payload = _STATE_STRUCT.pack(
        src_flags,
        pkt.game_state & 0xFF,
        vis_flags,
        pkt.p1_x & 0xFF,
        pkt.p1_y & 0xFF,
        pkt.p2_x & 0xFF,
        pkt.p2_y & 0xFF,
        (pkt.ball_x + 32) & 0xFF,
        (pkt.ball_y + 32) & 0xFF,
        dims_pack,
        scores,
        pkt.frame_seq & 0xFFFF,
        pkt.link_rx_cnt & 0xFF,
        pkt.link_tx_cnt & 0xFF,
    )
    return _wrap_frame(PKT_ID_STATE, payload)


def encode_tile_packet(tile_idx: int, tile_bytes: bytes) -> bytes:
    """Codifica un paquete TILE_RAM (PKT_ID=0x11, 24 bytes)."""
    if len(tile_bytes) != 16:
        raise ValueError("Cada tile requiere exactamente 16 bytes 2bpp")
    return _wrap_frame(PKT_ID_TILE, bytes([tile_idx & 0x3F]) + tile_bytes)


def encode_bg_row_packet(row_idx: int, tiles: Iterable[int]) -> bytes:
    """Codifica una fila BG_MAP (PKT_ID=0x12, 8B si vacia o 28B si tiene tiles)."""
    tiles_t = tuple(tiles)
    if len(tiles_t) != 20:
        raise ValueError("Cada fila BG_MAP tiene exactamente 20 celdas visibles")
    if all(t == 0 for t in tiles_t):
        return _wrap_frame(PKT_ID_BGROW, bytes([(row_idx & 0x1F) | 0x80]))
    return _wrap_frame(PKT_ID_BGROW, bytes([row_idx & 0x1F]) + bytes(t & 0x3F for t in tiles_t))


def encode_bg_sparse_packet(row_idx: int, changes: Iterable[Tuple[int, int]]) -> bytes:
    """Codifica delta sparse agrupado para 1..6 celdas cambiadas en una fila (10..20B)."""
    pairs = list(changes)
    if not (1 <= len(pairs) <= 6):
        raise ValueError("El paquete BG sparse admite entre 1 y 6 pares (col, tile)")
    buf = bytearray([((row_idx & 0x1F) | 0x40)])
    for col, tile in pairs:
        buf.append(col & 0x1F)
        buf.append(tile & 0x3F)
    return _wrap_frame(PKT_ID_BGROW, bytes(buf))


def encode_control(cmd: int, arg: int = 0) -> bytes:
    """Codifica un comando de control GUI -> simulador (4 bytes)."""
    c = cmd & 0xFF
    a = arg & 0xFF
    chk = (c ^ a ^ 0x5A) & 0xFF
    return bytes([CTRL_SYNC, c, a, chk])


def decode_body(
    pkt_id: int,
    version: int,
    payload: bytes,
    bg_shadow: Optional[List[List[int]]] = None,
) -> AnyTelemetryPacket:
    if version != PROTO_VERSION:
        raise ValueError(f"Version no soportada: {version}")

    if pkt_id == PKT_ID_STATE:
        (
            src_flags,
            game_state,
            vis_flags,
            p1_x,
            p1_y,
            p2_x,
            p2_y,
            ball_x_b32,
            ball_y_b32,
            dims_pack,
            scores,
            frame_seq,
            link_rx_cnt,
            link_tx_cnt,
        ) = _STATE_STRUCT.unpack(payload)
        return PongTelemetryPacket(
            source_node=src_flags & 1,
            role=(src_flags >> 1) & 3,
            link_active=bool((src_flags >> 3) & 1),
            link_oe_err=bool((src_flags >> 4) & 1),
            bus_fault=bool((src_flags >> 5) & 1),
            auto_play=bool((src_flags >> 6) & 1),
            cable_ok=bool((src_flags >> 7) & 1),
            game_state=game_state,
            p1_vis=bool(vis_flags & 1),
            p2_vis=bool((vis_flags >> 1) & 1),
            ball_vis=bool((vis_flags >> 2) & 1),
            p1_shake=bool((vis_flags >> 3) & 1),
            p2_shake=bool((vis_flags >> 4) & 1),
            over_result=(vis_flags >> 5) & 7,
            p1_x=p1_x,
            p1_y=p1_y,
            p2_x=p2_x,
            p2_y=p2_y,
            ball_x=ball_x_b32 - 32,
            ball_y=ball_y_b32 - 32,
            paddle_h=((dims_pack >> 4) & 0xF) * 4,
            paddle_w=((dims_pack >> 2) & 0x3) * 4,
            ball_s=(dims_pack & 0x3) * 4,
            score1=(scores >> 4) & 0xF,
            score2=scores & 0xF,
            frame_seq=frame_seq,
            link_rx_cnt=link_rx_cnt,
            link_tx_cnt=link_tx_cnt,
        )

    if pkt_id == PKT_ID_TILE:
        return TileDataPacket(tile_idx=payload[0] & 0x3F, data=bytes(payload[1:17]))

    if pkt_id == PKT_ID_BGROW:
        hdr = payload[0]
        row = hdr & 0x1F
        if len(payload) == 1 and (hdr & 0x80):
            if bg_shadow is not None and 0 <= row < 18:
                bg_shadow[row] = [0] * 20
            return BgRowPacket(row_idx=row, tiles=(0,) * 20)
        if (hdr & 0x40) and (len(payload) & 1) == 1:
            row_tiles = bg_shadow[row] if (bg_shadow is not None and 0 <= row < 18) else [0] * 20
            for i in range(1, len(payload), 2):
                col = payload[i] & 0x1F
                val = payload[i + 1] & 0x3F
                if col < 20:
                    row_tiles[col] = val
            return BgRowPacket(row_idx=row, tiles=tuple(row_tiles))
        if len(payload) == 21:
            row_list = [b & 0x3F for b in payload[1:21]]
            if bg_shadow is not None and 0 <= row < 18:
                bg_shadow[row] = row_list
            return BgRowPacket(row_idx=row, tiles=tuple(row_list))
        raise ValueError(f"Longitud BG_ROW invalida: len={len(payload)} hdr={hdr:#x}")

    raise ValueError(f"PKT_ID desconocido: {pkt_id:#x}")


class TelemetryStreamParser:
    """Parser multi-paquete PONG-UART-TLM v2 con CRC-16, deltas sparse y resincronizacion."""

    def __init__(self) -> None:
        self._buf = bytearray()
        self._bg_shadow: List[List[int]] = [[0] * 20 for _ in range(18)]
        self.valid_packets = 0
        self.state_packets = 0
        self.tile_packets = 0
        self.bg_packets = 0
        self.crc_errors = 0
        self.header_errors = 0
        self.resync_bytes = 0
        self.seq_gaps = 0
        self.bytes_received = 0
        self._last_seq: Optional[int] = None
        self._last_src: Optional[int] = None

    def feed(self, chunk: bytes) -> List[AnyTelemetryPacket]:
        packets: List[AnyTelemetryPacket] = []
        if not chunk:
            return packets
        self.bytes_received += len(chunk)
        buf = self._buf
        buf.extend(chunk)
        n = len(buf)
        pos = 0
        table = CRC16_TABLE
        mv = memoryview(buf)
        try:
            while n - pos >= 2:
                if buf[pos] != SYNC0:
                    pos += 1
                    self.resync_bytes += 1
                    continue
                if buf[pos + 1] != SYNC1:
                    pos += 1
                    self.resync_bytes += 1
                    continue
                if n - pos < 5:
                    break

                pkt_id = buf[pos + 2]
                version = buf[pos + 3]
                plen = buf[pos + 4]
                allowed_lens = VALID_LENS.get(pkt_id)
                if version != PROTO_VERSION or allowed_lens is None or plen not in allowed_lens:
                    self.header_errors += 1
                    pos += 1
                    self.resync_bytes += 1
                    continue

                total = 5 + plen + 2
                if n - pos < total:
                    break

                got_crc = buf[pos + 5 + plen] | (buf[pos + 6 + plen] << 8)
                crc = 0xFFFF
                for b in mv[pos + 2 : pos + 5 + plen]:
                    crc = ((crc << 8) ^ table[((crc >> 8) ^ b) & 0xFF]) & 0xFFFF
                if got_crc != crc:
                    self.crc_errors += 1
                    pos += 1
                    self.resync_bytes += 1
                    continue

                pkt = decode_body(pkt_id, version, bytes(mv[pos + 5 : pos + 5 + plen]), self._bg_shadow)
                pos += total
                self.valid_packets += 1

                if isinstance(pkt, PongTelemetryPacket):
                    self.state_packets += 1
                    if self._last_seq is not None and self._last_src == pkt.source_node:
                        delta = (pkt.frame_seq - self._last_seq) & 0xFFFF
                        if 1 < delta < 1000:
                            self.seq_gaps += delta - 1
                    self._last_seq = pkt.frame_seq
                    self._last_src = pkt.source_node
                elif isinstance(pkt, TileDataPacket):
                    self.tile_packets += 1
                elif isinstance(pkt, BgRowPacket):
                    self.bg_packets += 1

                packets.append(pkt)
        finally:
            mv.release()
            if pos:
                del buf[:pos]

        return packets

    @property
    def loss_percent(self) -> float:
        total = self.valid_packets + self.crc_errors + self.header_errors
        if total == 0:
            return 0.0
        return 100.0 * (self.crc_errors + self.header_errors) / total
