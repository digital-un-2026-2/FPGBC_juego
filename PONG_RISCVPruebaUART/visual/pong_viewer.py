#!/usr/bin/env python3
"""Visualizador grafico GTK3/Cairo fiel al Pong original (hal_pc.c / tiles.c / perip_ppu).

Renderiza los 160x144 pixeles exactos mediante composicion incremental en dos capas:
  - Capa BG  (TILE_RAM 0x11 + BG_MAP 0x12): actualiza unicamente las filas modificadas.
  - Capa OAM (PKT_ID=0x10): superpone sprites de paletas (0..3, 4..7) y pelota redonda (8)
    mediante spans opacos precalculados y transparencia exacta en color 0.
  - Paleta original exacta de hal_pc.c: #E0F8D0, #88C070, #346856, #081820 sobre marco #000000.
  - Separa las frecuencias reales de Firmware, Telemetria UART y Ventana Visual.
"""

import argparse
from collections import deque
import os
from pathlib import Path
import select
import signal
import sys
import threading
import time
from typing import Dict, List, Optional, Tuple

import cairo
import gi
gi.require_version("Gdk", "3.0")
gi.require_version("Gtk", "3.0")
from gi.repository import Gdk, GLib, Gtk  # noqa: E402
import serial  # noqa: E402

from protocol import (  # noqa: E402
    BgRowPacket,
    CMD_INJECT_NOISE,
    CMD_RESET_FPGA,
    CMD_SET_AUTO,
    CMD_SET_BTN_P1,
    CMD_SET_BTN_P2,
    CMD_SET_CABLE,
    CMD_SET_SOURCE,
    CMD_SYNC_VRAM,
    PongTelemetryPacket,
    TelemetryStreamParser,
    TileDataPacket,
    encode_control,
)

# Geometria exacta de pongv1.9 (hal_pc.c / VIDEO.md)
SCREEN_W = 160
SCREEN_H = 144
MAP_W = 20
MAP_H = 18
SCALE = 4
PANEL_W = SCREEN_W * SCALE + 32
PANEL_H = SCREEN_H * SCALE + 32

# Paleta clasica Game Boy exacta de pongv1.9/hal_pc.c (formato BGRA para Cairo ARGB32 LE)
PALETTE_DMG_BGRA = (
    bytes((208, 248, 224, 255)),  # 0: #E0F8D0 (fondo verde claro Game Boy)
    bytes((112, 192, 136, 255)),  # 1: #88C070 (verde medio claro)
    bytes(( 86, 104,  52, 255)),  # 2: #346856 (verde oscuro - paredes)
    bytes(( 32,  24,   8, 255)),  # 3: #081820 (tinta oscura - paletas, bola, red, texto, cursor)
)

# Indices de tile de sprites en pongv1.9 (firmware/common/tiles.h)
TILE_SOLID = 1
TILE_BALL = 3

# Mascaras de botones FPGBC (firmware/common/hal.h)
BTN_UP = 0x01
BTN_DOWN = 0x02
BTN_LEFT = 0x04
BTN_RIGHT = 0x08
BTN_A = 0x10
BTN_B = 0x20
BTN_START = 0x40
BTN_SELECT = 0x80


class PpuFrameBuffer:
    """Compositor incremental 160x144 pixel a pixel desde TILE_RAM, BG_MAP y OAM reales."""

    def __init__(self) -> None:
        self.tile_raw: List[bytes] = [bytes(16) for _ in range(64)]
        self.tile_loaded: set = set()
        # Cache por tile: lista de 8 filas, cada fila = 32 bytes BGRA (8 pixeles x 4 bytes)
        self.tile_bgra_rows: List[List[bytes]] = [
            [PALETTE_DMG_BGRA[0] * 8 for _ in range(8)] for _ in range(64)
        ]
        # Spans contiguos no transparentes por fila: tuplas (x_local_0..7, bytes_BGRA)
        self.tile_opaque_spans: List[List[Tuple[Tuple[int, bytes], ...]]] = [
            [() for _ in range(8)] for _ in range(64)
        ]
        self.bg_map: List[List[int]] = [[0] * MAP_W for _ in range(MAP_H)]
        self.bg_rows_received: set = set()
        self.dirty_bg_rows: set = set(range(MAP_H))
        self.bg_fb = bytearray(SCREEN_W * SCREEN_H * 4)
        self.fb = bytearray(SCREEN_W * SCREEN_H * 4)
        self._clear_fb(self.bg_fb)
        self._clear_fb(self.fb)

    @staticmethod
    def _clear_fb(buf: bytearray) -> None:
        c0 = PALETTE_DMG_BGRA[0]
        row = c0 * SCREEN_W
        stride = SCREEN_W * 4
        for y in range(SCREEN_H):
            off = y * stride
            buf[off : off + stride] = row

    def update_tile(self, tile_idx: int, raw16: bytes) -> bool:
        t = tile_idx & 0x3F
        if t in self.tile_loaded and self.tile_raw[t] == raw16:
            return False
        self.tile_raw[t] = raw16
        self.tile_loaded.add(t)
        bgra_rows: List[bytes] = []
        opaque_rows: List[Tuple[Tuple[int, bytes], ...]] = []
        for py in range(8):
            lo = raw16[py * 2]
            hi = raw16[py * 2 + 1]
            row_buf = bytearray(32)
            row_c: List[int] = []
            for px in range(8):
                bit = 7 - px
                c = (((hi >> bit) & 1) << 1) | ((lo >> bit) & 1)
                row_c.append(c)
                row_buf[px * 4 : px * 4 + 4] = PALETTE_DMG_BGRA[c]
            bgra_rows.append(bytes(row_buf))

            # Agrupar pixeles no transparentes contiguos para blit rapido de sprites
            spans: List[Tuple[int, bytes]] = []
            px = 0
            while px < 8:
                if row_c[px] == 0:
                    px += 1
                    continue
                x0 = px
                sbuf = bytearray()
                while px < 8 and row_c[px] != 0:
                    sbuf.extend(PALETTE_DMG_BGRA[row_c[px]])
                    px += 1
                spans.append((x0, bytes(sbuf)))
            opaque_rows.append(tuple(spans))

        self.tile_bgra_rows[t] = bgra_rows
        self.tile_opaque_spans[t] = opaque_rows
        for ty in range(MAP_H):
            if t in self.bg_map[ty]:
                self.dirty_bg_rows.add(ty)
        return True

    def update_bg_row(self, row_idx: int, tiles: Tuple[int, ...]) -> bool:
        if 0 <= row_idx < MAP_H:
            new_row = list(tiles)
            if row_idx in self.bg_rows_received and self.bg_map[row_idx] == new_row:
                return False
            self.bg_map[row_idx] = new_row
            self.bg_rows_received.add(row_idx)
            self.dirty_bg_rows.add(row_idx)
            return True
        return False

    def _flush_dirty_bg(self) -> None:
        if not self.dirty_bg_rows:
            return
        bg_fb = self.bg_fb
        stride = SCREEN_W * 4
        tile_bgra = self.tile_bgra_rows
        for ty in self.dirty_bg_rows:
            row_tiles = self.bg_map[ty]
            base_y = ty * 8
            for tx in range(MAP_W):
                t_rows = tile_bgra[row_tiles[tx]]
                x_off = tx * 32
                for py in range(8):
                    off = (base_y + py) * stride + x_off
                    bg_fb[off : off + 32] = t_rows[py]
        self.dirty_bg_rows.clear()

    def render(self, pkt: Optional[PongTelemetryPacket]) -> bytearray:
        """Compone 160x144 exacto en dos capas (BG incremental + OAM real de hal_pc.c)."""
        self._flush_dirty_bg()
        fb = self.fb
        fb[:] = self.bg_fb
        if pkt is None:
            return fb

        stride = SCREEN_W * 4
        tile_spans = self.tile_opaque_spans

        # Sprites OAM: id mas bajo encima (se dibuja del 8 hacia el 0), color 0 transparente
        sprites: List[Tuple[int, int, int]] = []
        if pkt.ball_vis:
            sprites.append((pkt.ball_x, pkt.ball_y, TILE_BALL))
        if pkt.p2_vis:
            p2x, p2y = pkt.p2_x, pkt.p2_y
            for i in range(3, -1, -1):
                sprites.append((p2x, p2y + i * 8, TILE_SOLID))
        if pkt.p1_vis:
            p1x, p1y = pkt.p1_x, pkt.p1_y
            for i in range(3, -1, -1):
                sprites.append((p1x, p1y + i * 8, TILE_SOLID))

        for sx, sy, tile_id in sprites:
            spans_by_row = tile_spans[tile_id]
            for py in range(8):
                y = sy + py
                if y < 0 or y >= SCREEN_H:
                    continue
                row_spans = spans_by_row[py]
                if not row_spans:
                    continue
                row_off = y * stride
                for x0, run_bytes in row_spans:
                    gx0 = sx + x0
                    n_px = len(run_bytes) >> 2
                    gx1 = gx0 + n_px
                    if gx1 <= 0 or gx0 >= SCREEN_W:
                        continue
                    if gx0 >= 0 and gx1 <= SCREEN_W:
                        off = row_off + (gx0 << 2)
                        fb[off : off + len(run_bytes)] = run_bytes
                    else:
                        clip_l = 0 if gx0 >= 0 else -gx0
                        clip_r = n_px if gx1 <= SCREEN_W else (SCREEN_W - gx0)
                        off = row_off + ((gx0 + clip_l) << 2)
                        fb[off : off + ((clip_r - clip_l) << 2)] = run_bytes[clip_l << 2 : clip_r << 2]
        return fb


class SerialTelemetryReader(threading.Thread):
    """Hilo dedicado no bloqueante (select + os.read) sobre el PTY virtual de telemetria."""

    def __init__(self, port: str, baudrate: int = 921600) -> None:
        super().__init__(daemon=True)
        self.port = port
        self.baudrate = baudrate
        self.parser = TelemetryStreamParser()
        self.ppu = PpuFrameBuffer()
        self.lock = threading.Lock()
        self.stop_event = threading.Event()
        self.latest_packet: Optional[PongTelemetryPacket] = None
        self.last_rx_time: float = 0.0
        self.render_rev: int = 0
        self.rx_state_samples: deque = deque(maxlen=240)  # (t, frame_seq, source_node)
        self.rx_pkt_samples: deque = deque(maxlen=600)    # t
        self.rx_byte_samples: deque = deque(maxlen=600)   # (t, len)
        self.serial_error: str = ""
        self._ser: Optional[serial.Serial] = None
        self._tx_lock = threading.Lock()

    def send_control(self, cmd: int, arg: int = 0) -> None:
        frame = encode_control(cmd, arg)
        with self._tx_lock:
            if self._ser is not None and self._ser.is_open:
                try:
                    self._ser.write(frame)
                    self._ser.flush()
                except (serial.SerialException, OSError):
                    pass

    def stop(self) -> None:
        self.stop_event.set()

    def _consume_chunk(self, data: bytes, now: float) -> None:
        pkts = self.parser.feed(data)
        with self.lock:
            self.rx_byte_samples.append((now, len(data)))
            if not pkts:
                return
            self.last_rx_time = now
            changed = False
            for pkt in pkts:
                self.rx_pkt_samples.append(now)
                if isinstance(pkt, TileDataPacket):
                    if self.ppu.update_tile(pkt.tile_idx, pkt.data):
                        changed = True
                elif isinstance(pkt, BgRowPacket):
                    if self.ppu.update_bg_row(pkt.row_idx, pkt.tiles):
                        changed = True
                elif isinstance(pkt, PongTelemetryPacket):
                    self.latest_packet = pkt
                    self.rx_state_samples.append((now, pkt.frame_seq, pkt.source_node))
                    changed = True
            if changed:
                self.render_rev += 1

    def run(self) -> None:
        while not self.stop_event.is_set():
            try:
                ser = serial.Serial(
                    port=self.port,
                    baudrate=self.baudrate,
                    bytesize=serial.EIGHTBITS,
                    parity=serial.PARITY_NONE,
                    stopbits=serial.STOPBITS_ONE,
                    timeout=0,
                    write_timeout=0.05,
                )
                with self._tx_lock:
                    self._ser = ser
                with self.lock:
                    self.serial_error = ""

                fd = ser.fileno()
                # Drenar datos ya encolados en PTY antes de decidir si hace falta Sync VRAM
                t_probe_end = time.monotonic() + 0.12
                while not self.stop_event.is_set() and time.monotonic() < t_probe_end:
                    rlist, _, _ = select.select([fd], [], [], 0.02)
                    if not rlist:
                        if self.latest_packet is not None:
                            break
                        continue
                    data = os.read(fd, 4096)
                    if data:
                        self._consume_chunk(data, time.monotonic())

                with self.lock:
                    need_sync = (len(self.ppu.tile_loaded) < 42) or (len(self.ppu.bg_rows_received) < 18)
                if need_sync:
                    self.send_control(CMD_SYNC_VRAM, 1)

                while not self.stop_event.is_set():
                    rlist, _, _ = select.select([fd], [], [], 0.02)
                    if not rlist:
                        continue
                    data = os.read(fd, 4096)
                    if data:
                        self._consume_chunk(data, time.monotonic())
            except (serial.SerialException, OSError, TypeError, ValueError) as exc:
                if self.stop_event.is_set():
                    break
                with self.lock:
                    self.serial_error = str(exc)
                time.sleep(0.20)
            finally:
                with self._tx_lock:
                    if self._ser is not None:
                        try:
                            self._ser.close()
                        except Exception:
                            pass
                        self._ser = None

    def snapshot(self, last_rev: int) -> Tuple[bool, int, Optional[PongTelemetryPacket], dict, Optional[bytes]]:
        now = time.monotonic()
        with self.lock:
            pkt = self.latest_packet
            rev = self.render_rev
            age = (now - self.last_rx_time) if self.last_rx_time > 0 else 999.0

            while self.rx_state_samples and (now - self.rx_state_samples[0][0]) > 1.5:
                self.rx_state_samples.popleft()
            while self.rx_pkt_samples and (now - self.rx_pkt_samples[0]) > 1.5:
                self.rx_pkt_samples.popleft()
            while self.rx_byte_samples and (now - self.rx_byte_samples[0][0]) > 1.5:
                self.rx_byte_samples.popleft()

            uart_state_fps = 0.0
            fw_fps = 0.0
            n_st = len(self.rx_state_samples)
            if n_st >= 2:
                span = self.rx_state_samples[-1][0] - self.rx_state_samples[0][0]
                if span > 0.05:
                    uart_state_fps = (n_st - 1) / span
                    # Tasa real de cuadros del firmware (descartando conmutaciones de fuente)
                    fw_frames = 0
                    prev_t, prev_seq, prev_src = self.rx_state_samples[0]
                    t0_fw = prev_t
                    t1_fw = prev_t
                    for cur_t, cur_seq, cur_src in list(self.rx_state_samples)[1:]:
                        if cur_src == prev_src:
                            d = (cur_seq - prev_seq) & 0xFFFF
                            if 0 < d < 120:
                                fw_frames += d
                                t1_fw = cur_t
                        else:
                            fw_frames = 0
                            t0_fw = cur_t
                            t1_fw = cur_t
                        prev_t, prev_seq, prev_src = cur_t, cur_seq, cur_src
                    fw_span = t1_fw - t0_fw
                    if fw_span > 0.05:
                        fw_fps = fw_frames / fw_span

            uart_pkt_s = 0.0
            if len(self.rx_pkt_samples) >= 2:
                pspan = self.rx_pkt_samples[-1] - self.rx_pkt_samples[0]
                if pspan > 0.05:
                    uart_pkt_s = (len(self.rx_pkt_samples) - 1) / pspan

            uart_bps = 0.0
            if len(self.rx_byte_samples) >= 2:
                bspan = self.rx_byte_samples[-1][0] - self.rx_byte_samples[0][0]
                if bspan > 0.05:
                    total_b = sum(item[1] for item in list(self.rx_byte_samples)[1:])
                    uart_bps = total_b / bspan

            changed = (rev != last_rev)
            fb_copy = bytes(self.ppu.render(pkt)) if changed else None
            stats = {
                "valid": self.parser.valid_packets,
                "state_pkts": self.parser.state_packets,
                "tile_pkts": self.parser.tile_packets,
                "bg_pkts": self.parser.bg_packets,
                "tiles_loaded": len(self.ppu.tile_loaded),
                "bg_rows": len(self.ppu.bg_rows_received),
                "crc_err": self.parser.crc_errors,
                "hdr_err": self.parser.header_errors,
                "resync": self.parser.resync_bytes,
                "seq_gaps": self.parser.seq_gaps,
                "loss_pct": self.parser.loss_percent,
                "bytes": self.parser.bytes_received,
                "uart_state_fps": uart_state_fps,
                "fw_fps": fw_fps,
                "uart_pkt_s": uart_pkt_s,
                "uart_bps": uart_bps,
                "age": age,
                "err": self.serial_error,
            }
        return changed, rev, pkt, stats, fb_copy


class PongViewerWindow(Gtk.Window):
    """Ventana grafica Ubuntu que reproduce pixel a pixel la PPU original del Pong FPGBC."""

    def __init__(
        self,
        reader: SerialTelemetryReader,
        port_name: str,
        screenshot_path: Optional[Path] = None,
        screenshot_after_pkts: int = 25,
        auto_close_sec: float = 0.0,
    ) -> None:
        super().__init__(
            title=f"PONG FPGBC (RISC-V) — Pantalla Original 160x144 vía UART {reader.baudrate} 8N1 [{port_name}]"
        )
        self.reader = reader
        self.port_name = port_name
        self.screenshot_path = screenshot_path
        self.screenshot_after_pkts = screenshot_after_pkts
        self.screenshot_done = False

        self.set_default_size(PANEL_W + 24, PANEL_H + 165)
        self.set_resizable(True)
        self.connect("destroy", self.on_destroy)
        self.connect("key-press-event", self.on_key_press)
        self.connect("key-release-event", self.on_key_release)

        self.keys_down = set()
        self.cur_source = 0
        self.demo_mode = 0  # 0=Manual/Menu, 1=Demo Dual-FPGA, 2=Demo 1P IA
        self.cur_cable = True

        self._last_rev = -1
        self._last_lost = False
        self._last_label_t = 0.0
        self._last_ui_sig: Optional[Tuple] = None
        self._fb_buf = bytearray(SCREEN_W * SCREEN_H * 4)
        self._cairo_src = cairo.ImageSurface.create_for_data(
            self._fb_buf, cairo.FORMAT_ARGB32, SCREEN_W, SCREEN_H, SCREEN_W * 4
        )
        self._last_pkt: Optional[PongTelemetryPacket] = None
        self._last_stats: dict = {"age": 999.0, "tiles_loaded": 0, "valid": 0}
        self._draw_times: deque = deque(maxlen=180)
        self._ui_tick_times: deque = deque(maxlen=180)
        self.vis_fps: float = 0.0

        vbox = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        vbox.set_border_width(8)
        self.add(vbox)

        # Barra superior de estado
        self.lbl_top = Gtk.Label(label="Conectando al puerto serie virtual...")
        self.lbl_top.set_xalign(0.0)
        vbox.pack_start(self.lbl_top, False, False, 0)

        # Lienzo principal Cairo (160x144 escalado entero 4x = 640x576, sin difuminado)
        self.canvas = Gtk.DrawingArea()
        self.canvas.set_size_request(PANEL_W, PANEL_H)
        self.canvas.connect("draw", self.on_draw)
        vbox.pack_start(self.canvas, True, True, 0)

        # Barra de metricas de telemetria PPU + UART
        self.lbl_stats = Gtk.Label(label="")
        self.lbl_stats.set_xalign(0.0)
        vbox.pack_start(self.lbl_stats, False, False, 0)

        # Controles de depuracion y modos
        ctrl_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        vbox.pack_start(ctrl_box, False, False, 0)

        self.btn_src = Gtk.Button(label="Fuente: FPGBC #1")
        self.btn_src.connect("clicked", self.on_toggle_source)
        ctrl_box.pack_start(self.btn_src, False, False, 0)

        self.btn_demo = Gtk.Button(label="Auto-Demo: OFF")
        self.btn_demo.connect("clicked", self.on_cycle_demo)
        ctrl_box.pack_start(self.btn_demo, False, False, 0)

        self.btn_cable = Gtk.Button(label="Cable GB Link: ON")
        self.btn_cable.connect("clicked", self.on_toggle_cable)
        ctrl_box.pack_start(self.btn_cable, False, False, 0)

        btn_noise = Gtk.Button(label="Inyectar Error CRC")
        btn_noise.connect("clicked", lambda _w: self.reader.send_control(CMD_INJECT_NOISE, 3))
        ctrl_box.pack_start(btn_noise, False, False, 0)

        btn_sync = Gtk.Button(label="Sync VRAM")
        btn_sync.connect("clicked", lambda _w: self.reader.send_control(CMD_SYNC_VRAM, 1))
        ctrl_box.pack_start(btn_sync, False, False, 0)

        btn_rst = Gtk.Button(label="Reset")
        btn_rst.connect("clicked", self.on_reset)
        ctrl_box.pack_start(btn_rst, False, False, 0)

        lbl_help = Gtk.Label(
            label="Controles FPGBC: ↑/↓ o W/S=Cruceta | Enter/Espacio=START | Esc=SELECT | Z/X=J2(Local) | I/K=FPGBC#2"
        )
        lbl_help.set_xalign(0.0)
        vbox.pack_start(lbl_help, False, False, 0)

        # Reloj visual a ~60 Hz (solo dispara redibujo cuando hay datos nuevos reales)
        GLib.timeout_add(16, self.on_ui_tick)
        if auto_close_sec > 0.0:
            GLib.timeout_add(int(auto_close_sec * 1000), self.on_auto_close)

    def on_auto_close(self):
        self.close()
        return False

    def on_destroy(self, _widget):
        self.reader.stop()
        if Gtk.main_level() > 0:
            Gtk.main_quit()

    def on_toggle_source(self, _w):
        self.cur_source = 1 - self.cur_source
        self.reader.send_control(CMD_SET_SOURCE, self.cur_source)

    def on_cycle_demo(self, _w):
        self.demo_mode = (self.demo_mode + 1) % 3
        self.reader.send_control(CMD_SET_AUTO, self.demo_mode)
        labels = ("Auto-Demo: OFF", "Auto-Demo: Dual", "Auto-Demo: 1P IA")
        self.btn_demo.set_label(labels[self.demo_mode])

    def on_toggle_cable(self, _w):
        self.cur_cable = not self.cur_cable
        self.reader.send_control(CMD_SET_CABLE, 1 if self.cur_cable else 0)

    def on_reset(self, _w):
        self.reader.send_control(CMD_RESET_FPGA, 1)

    def _push_manual_keys(self):
        b1 = 0
        b2 = 0
        if "w" in self.keys_down or "Up" in self.keys_down:
            b1 |= BTN_UP
        if "s" in self.keys_down or "Down" in self.keys_down:
            b1 |= BTN_DOWN
        if "a" in self.keys_down or "Left" in self.keys_down:
            b1 |= BTN_LEFT
        if "d" in self.keys_down or "Right" in self.keys_down:
            b1 |= BTN_RIGHT
        if "z" in self.keys_down:
            b1 |= BTN_A
        if "x" in self.keys_down:
            b1 |= BTN_B
        if "Return" in self.keys_down or "space" in self.keys_down:
            b1 |= BTN_START
        if "Escape" in self.keys_down or "BackSpace" in self.keys_down or "Shift_R" in self.keys_down:
            b1 |= BTN_SELECT

        if "i" in self.keys_down:
            b2 |= BTN_UP
        if "k" in self.keys_down:
            b2 |= BTN_DOWN
        if "o" in self.keys_down:
            b2 |= BTN_START
        if "u" in self.keys_down:
            b2 |= BTN_SELECT

        self.reader.send_control(CMD_SET_BTN_P1, b1)
        self.reader.send_control(CMD_SET_BTN_P2, b2)

    def on_key_press(self, _widget, event):
        name = Gdk.keyval_name(event.keyval)
        if not name:
            return False
        if name in ("1", "2"):
            self.cur_source = 0 if name == "1" else 1
            self.reader.send_control(CMD_SET_SOURCE, self.cur_source)
            return True
        norm = name.lower() if len(name) == 1 else name
        if norm in (
            "w", "a", "s", "d", "z", "x", "i", "k", "o", "u",
            "Up", "Down", "Left", "Right", "Return", "space", "Escape", "BackSpace", "Shift_R",
        ):
            if norm not in self.keys_down:
                self.keys_down.add(norm)
                self._push_manual_keys()
            return True
        return False

    def on_key_release(self, _widget, event):
        name = Gdk.keyval_name(event.keyval)
        if not name:
            return False
        norm = name.lower() if len(name) == 1 else name
        if norm in self.keys_down:
            self.keys_down.discard(norm)
            self._push_manual_keys()
            return True
        return False

    def _compute_vis_fps(self, now: float) -> float:
        while self._draw_times and (now - self._draw_times[0]) > 1.5:
            self._draw_times.popleft()
        if len(self._draw_times) >= 2:
            span = self._draw_times[-1] - self._draw_times[0]
            if span > 0.05:
                return (len(self._draw_times) - 1) / span
        return 0.0

    def on_ui_tick(self):
        now = time.monotonic()
        self._ui_tick_times.append(now)

        changed, rev, pkt, stats, fb_bytes = self.reader.snapshot(self._last_rev)
        self._last_pkt = pkt
        self._last_stats = stats

        connected = stats["age"] < 1.5 and stats["valid"] > 0
        lost_now = stats["valid"] > 0 and stats["age"] >= 1.5

        if changed and fb_bytes is not None:
            self._last_rev = rev
            self._fb_buf[:] = fb_bytes
            self._cairo_src.mark_dirty()
            self.canvas.queue_draw()
        elif lost_now != self._last_lost:
            self.canvas.queue_draw()
        self._last_lost = lost_now

        ui_sig = (
            connected,
            pkt.source_node if pkt else -1,
            pkt.game_state if pkt else -1,
            pkt.cable_ok if pkt else True,
            pkt.auto_play if pkt else False,
            stats["tiles_loaded"] >= 42,
        )
        if ui_sig != self._last_ui_sig or (now - self._last_label_t) >= 0.20:
            self._last_ui_sig = ui_sig
            self._last_label_t = now
            self.vis_fps = self._compute_vis_fps(now)

            if pkt is not None:
                if self.cur_source != pkt.source_node:
                    self.cur_source = pkt.source_node
                    self.btn_src.set_label(f"Fuente: FPGBC #{pkt.source_node + 1}")
                if self.cur_cable != pkt.cable_ok:
                    self.cur_cable = pkt.cable_ok
                    self.btn_cable.set_label(f"Cable GB Link: {'ON' if pkt.cable_ok else 'OFF'}")
                if not pkt.auto_play and self.demo_mode != 0:
                    self.demo_mode = 0
                    self.btn_demo.set_label("Auto-Demo: OFF")

                status_txt = "CONECTADO" if connected else "PERDIDA DE SENAL UART"
                color = "#1f9d55" if connected else "#d63031"
                self.lbl_top.set_markup(
                    f"<b>UART:</b> <span foreground='{color}'><b>{status_txt}</b></span> "
                    f"({self.reader.baudrate} 8N1)  |  "
                    f"<b>Fuente:</b> FPGBC #{pkt.source_node + 1} ({pkt.role_name})  |  "
                    f"<b>Estado:</b> {pkt.state_name}  |  "
                    f"<b>Vis:</b> {self.vis_fps:.1f} FPS  |  <b>FW/UART:</b> {stats['uart_state_fps']:.1f} Hz"
                )
                hw_ok = "OK" if (not pkt.bus_fault and not pkt.link_oe_err) else "ALERTA HW"
                self.lbl_stats.set_markup(
                    f"<b>VRAM:</b> {stats['tiles_loaded']}/42 tiles, {stats['bg_rows']}/18 filas | "
                    f"<b>Canal:</b> {stats['uart_bps']:.0f} B/s ({stats['uart_pkt_s']:.1f} pkt/s, CRC Err: {stats['crc_err']}, Huecos: {stats['seq_gaps']}) | "
                    f"<b>Frame:</b> #{pkt.frame_seq} | "
                    f"<b>GB Link (57600):</b> TX={pkt.link_tx_cnt} RX={pkt.link_rx_cnt} | <b>HW:</b> {hw_ok}"
                )
            else:
                err = f" ({stats['err']})" if stats["err"] else ""
                self.lbl_top.set_markup(
                    f"<b>UART:</b> <span foreground='#e67e22'><b>SINCRONIZANDO VRAM PPU</b></span> "
                    f"({self.port_name} @ {self.reader.baudrate} 8N1){err}"
                )
                self.lbl_stats.set_text(
                    f"Tiles PPU recibidos: {stats['tiles_loaded']}/42 | Filas BG_MAP: {stats['bg_rows']}/18 | "
                    f"Bytes RX: {stats['bytes']} | CRC Err: {stats['crc_err']}"
                )

        if (
            self.screenshot_path is not None
            and not self.screenshot_done
            and pkt is not None
            and stats["tiles_loaded"] >= 42
            and stats["state_pkts"] >= self.screenshot_after_pkts
        ):
            self.vis_fps = self._compute_vis_fps(now)
            self._save_surface_png(self.screenshot_path, pkt, stats)
            self.screenshot_done = True

        return True

    def _draw_current(self, cr: cairo.Context, width: int, height: int, stats: dict) -> None:
        cr.set_source_rgb(0.0, 0.0, 0.0)
        cr.rectangle(0, 0, width, height)
        cr.fill()

        scale = max(1, min(width // SCREEN_W, height // SCREEN_H))
        draw_w = SCREEN_W * scale
        draw_h = SCREEN_H * scale
        ox = (width - draw_w) // 2
        oy = (height - draw_h) // 2

        if stats.get("tiles_loaded", 0) == 0:
            cr.set_source_rgb(224 / 255.0, 248 / 255.0, 208 / 255.0)
            cr.rectangle(ox, oy, draw_w, draw_h)
            cr.fill()
            cr.set_source_rgb(8 / 255.0, 24 / 255.0, 32 / 255.0)
            cr.select_font_face("monospace", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
            cr.set_font_size(18)
            msg = f"SINCRONIZANDO PPU POR UART {self.reader.baudrate} ({stats.get('tiles_loaded', 0)}/42)..."
            ext = cr.text_extents(msg)
            cr.move_to(ox + (draw_w - ext.width) / 2, oy + draw_h / 2)
            cr.show_text(msg)
            return

        cr.save()
        cr.translate(ox, oy)
        cr.scale(scale, scale)
        cr.set_source_surface(self._cairo_src, 0, 0)
        cr.get_source().set_filter(cairo.FILTER_NEAREST)
        cr.paint()
        cr.restore()

        if stats.get("valid", 0) > 0 and stats.get("age", 999.0) >= 1.5:
            cr.set_source_rgba(0.0, 0.0, 0.0, 0.78)
            cr.rectangle(ox + 24, oy + draw_h // 2 - 28, draw_w - 48, 56)
            cr.fill()
            cr.set_source_rgb(1.0, 0.35, 0.35)
            cr.select_font_face("monospace", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
            cr.set_font_size(18)
            msg = f"PERDIDA DE COMUNICACION UART {self.reader.baudrate}"
            ext = cr.text_extents(msg)
            cr.move_to(ox + (draw_w - ext.width) / 2, oy + draw_h // 2 + 6)
            cr.show_text(msg)

    def _draw_fb(self, cr: cairo.Context, width: int, height: int, fb_bytes: bytes, stats: dict):
        """Helper compatible con benchmarks/capturas usando un buffer explicito."""
        self._fb_buf[:] = fb_bytes
        self._cairo_src.mark_dirty()
        self._draw_current(cr, width, height, stats)

    def on_draw(self, widget: Gtk.Widget, cr: cairo.Context):
        self._draw_times.append(time.monotonic())
        alloc = widget.get_allocation()
        self._draw_current(cr, alloc.width, alloc.height, self._last_stats)
        return False

    def _save_surface_png(self, path: Path, pkt: PongTelemetryPacket, stats: dict):
        path.parent.mkdir(parents=True, exist_ok=True)
        surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, PANEL_W, PANEL_H)
        cr = cairo.Context(surf)
        self._draw_current(cr, PANEL_W, PANEL_H, stats)
        surf.write_to_png(str(path))
        print(
            f"[pong_viewer] Captura original guardada en {path} "
            f"(frame=#{pkt.frame_seq}, estado={pkt.state_name}, tiles={stats['tiles_loaded']}/42, "
            f"ball=({pkt.ball_x},{pkt.ball_y}), score={pkt.score1}-{pkt.score2}, "
            f"vis_fps={self.vis_fps:.1f}, uart_fps={stats['uart_state_fps']:.1f})",
            flush=True,
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", required=True, help="Ruta al puerto serie virtual (/dev/pts/N)")
    parser.add_argument("--baud", type=int, default=921600, help="Baudrate (default 921600)")
    parser.add_argument("--screenshot", type=Path, default=None, help="Opcional: guarda captura PNG en vivo")
    parser.add_argument("--screenshot-pkts", type=int, default=25, help="Paquetes STATE antes de capturar PNG")
    parser.add_argument("--auto-close-sec", type=float, default=0.0, help="Opcional: cerrar ventana tras N segundos")
    args = parser.parse_args()

    signal.signal(signal.SIGINT, signal.SIG_DFL)

    reader = SerialTelemetryReader(args.port, args.baud)
    reader.start()

    win = PongViewerWindow(
        reader=reader,
        port_name=args.port,
        screenshot_path=args.screenshot,
        screenshot_after_pkts=args.screenshot_pkts,
        auto_close_sec=args.auto_close_sec,
    )
    win.show_all()
    Gtk.main()
    reader.stop()


if __name__ == "__main__":
    main()
