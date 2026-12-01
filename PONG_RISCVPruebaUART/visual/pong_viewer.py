#!/usr/bin/env python3
"""Visualizador grafico GTK3/Cairo fiel al Pong original (hal_pc.c / tiles.c / perip_ppu).

Renderiza los 160x144 pixeles exactos a partir de la VRAM real recibida por UART 57600 8N1:
  - TILE_RAM (PKT_ID=0x11): 64 tiles de 8x8 pixeles 2bpp en formato Game Boy
  - BG_MAP   (PKT_ID=0x12): 20x18 celdas visibles con menus, cursores, paredes, red y marcador
  - OAM      (PKT_ID=0x10): sprites reales de paletas (0..3, 4..7) y pelota redonda (8)
  - Paleta original exacta de hal_pc.c: #E0F8D0, #88C070, #346856, #081820 sobre marco negro
"""

import argparse
from collections import deque
from pathlib import Path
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
    """Reconstruye el framebuffer 160x144 exacto a partir de TILE_RAM, BG_MAP y OAM recibidos."""

    def __init__(self) -> None:
        self.tile_raw: List[bytes] = [bytes(16) for _ in range(64)]
        self.tile_loaded: set = set()
        # Cache por tile: lista de 8 filas, cada fila = 32 bytes BGRA (8 pixeles x 4 bytes)
        self.tile_bgra_rows: List[List[bytes]] = [
            [PALETTE_DMG_BGRA[0] * 8 for _ in range(8)] for _ in range(64)
        ]
        # Cache de indices 0..3 por tile (para superponer sprites con transparencia en color 0)
        self.tile_idx_rows: List[List[Tuple[int, ...]]] = [
            [(0,) * 8 for _ in range(8)] for _ in range(64)
        ]
        self.bg_map: List[List[int]] = [[0] * MAP_W for _ in range(MAP_H)]
        self.bg_rows_received: set = set()
        self.fb = bytearray(SCREEN_W * SCREEN_H * 4)
        self._clear_fb()

    def _clear_fb(self) -> None:
        c0 = PALETTE_DMG_BGRA[0]
        row = c0 * SCREEN_W
        for y in range(SCREEN_H):
            off = y * SCREEN_W * 4
            self.fb[off : off + SCREEN_W * 4] = row

    def update_tile(self, tile_idx: int, raw16: bytes) -> None:
        t = tile_idx & 0x3F
        self.tile_raw[t] = raw16
        self.tile_loaded.add(t)
        bgra_rows = []
        idx_rows = []
        for py in range(8):
            lo = raw16[py * 2]
            hi = raw16[py * 2 + 1]
            row_buf = bytearray(32)
            row_idx = []
            for px in range(8):
                bit = 7 - px
                c = (((hi >> bit) & 1) << 1) | ((lo >> bit) & 1)
                row_idx.append(c)
                row_buf[px * 4 : px * 4 + 4] = PALETTE_DMG_BGRA[c]
            bgra_rows.append(bytes(row_buf))
            idx_rows.append(tuple(row_idx))
        self.tile_bgra_rows[t] = bgra_rows
        self.tile_idx_rows[t] = idx_rows

    def update_bg_row(self, row_idx: int, tiles: Tuple[int, ...]) -> None:
        if 0 <= row_idx < MAP_H:
            self.bg_map[row_idx] = list(tiles)
            self.bg_rows_received.add(row_idx)

    def render(self, pkt: Optional[PongTelemetryPacket]) -> bytearray:
        """Ejecuta el mismo algoritmo render() de hal_pc.c / perip_ppu.v sobre 160x144."""
        fb = self.fb
        stride = SCREEN_W * 4

        # 1) Fondo: 20x18 tiles exactos desde BG_MAP + TILE_RAM
        for ty in range(MAP_H):
            row_tiles = self.bg_map[ty]
            base_y = ty * 8
            for tx in range(MAP_W):
                t_rows = self.tile_bgra_rows[row_tiles[tx]]
                x_off = tx * 32
                for py in range(8):
                    off = (base_y + py) * stride + x_off
                    fb[off : off + 32] = t_rows[py]

        if pkt is None:
            return fb

        # 2) Sprites OAM: id mas bajo encima (se dibuja del 8 hacia el 0), color 0 transparente
        sprites: List[Tuple[int, int, int]] = []
        if pkt.ball_vis:
            sprites.append((pkt.ball_x, pkt.ball_y, TILE_BALL))
        if pkt.p2_vis:
            for i in range(3, -1, -1):
                sprites.append((pkt.p2_x, pkt.p2_y + i * 8, TILE_SOLID))
        if pkt.p1_vis:
            for i in range(3, -1, -1):
                sprites.append((pkt.p1_x, pkt.p1_y + i * 8, TILE_SOLID))

        for sx, sy, tile_id in sprites:
            idx_rows = self.tile_idx_rows[tile_id]
            for py in range(8):
                y = sy + py
                if y < 0 or y >= SCREEN_H:
                    continue
                row_c = idx_rows[py]
                row_off = y * stride
                for px in range(8):
                    c = row_c[px]
                    if c:
                        x = sx + px
                        if 0 <= x < SCREEN_W:
                            p_off = row_off + x * 4
                            fb[p_off : p_off + 4] = PALETTE_DMG_BGRA[c]
        return fb


class SerialTelemetryReader(threading.Thread):
    """Hilo dedicado para leer el puerto serie virtual a 57600 8N1 con pyserial."""

    def __init__(self, port: str, baudrate: int = 57600) -> None:
        super().__init__(daemon=True)
        self.port = port
        self.baudrate = baudrate
        self.parser = TelemetryStreamParser()
        self.ppu = PpuFrameBuffer()
        self.lock = threading.Lock()
        self.stop_event = threading.Event()
        self.latest_packet: Optional[PongTelemetryPacket] = None
        self.last_rx_time: float = 0.0
        self.rx_timestamps: deque = deque(maxlen=120)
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

    def run(self) -> None:
        while not self.stop_event.is_set():
            try:
                ser = serial.Serial(
                    port=self.port,
                    baudrate=self.baudrate,
                    bytesize=serial.EIGHTBITS,
                    parity=serial.PARITY_NONE,
                    stopbits=serial.STOPBITS_ONE,
                    timeout=0.02,
                )
                with self._tx_lock:
                    self._ser = ser
                with self.lock:
                    self.serial_error = ""

                # Solicitar sincronizacion inicial de TILE_RAM + BG_MAP al abrir el puerto
                self.send_control(CMD_SYNC_VRAM, 1)

                while not self.stop_event.is_set():
                    data = ser.read(512)
                    if data:
                        now = time.monotonic()
                        pkts = self.parser.feed(data)
                        if pkts:
                            with self.lock:
                                self.last_rx_time = now
                                for pkt in pkts:
                                    if isinstance(pkt, TileDataPacket):
                                        self.ppu.update_tile(pkt.tile_idx, pkt.data)
                                    elif isinstance(pkt, BgRowPacket):
                                        self.ppu.update_bg_row(pkt.row_idx, pkt.tiles)
                                    elif isinstance(pkt, PongTelemetryPacket):
                                        self.latest_packet = pkt
                                        self.rx_timestamps.append(now)
            except (serial.SerialException, OSError, TypeError) as exc:
                if self.stop_event.is_set():
                    break
                with self.lock:
                    self.serial_error = str(exc)
                time.sleep(0.25)
            finally:
                with self._tx_lock:
                    if self._ser is not None:
                        try:
                            self._ser.close()
                        except Exception:
                            pass
                        self._ser = None

    def snapshot_and_render(self):
        now = time.monotonic()
        with self.lock:
            pkt = self.latest_packet
            age = (now - self.last_rx_time) if self.last_rx_time > 0 else 999.0
            while self.rx_timestamps and (now - self.rx_timestamps[0]) > 1.5:
                self.rx_timestamps.popleft()
            if len(self.rx_timestamps) >= 2:
                span = self.rx_timestamps[-1] - self.rx_timestamps[0]
                fps = (len(self.rx_timestamps) - 1) / span if span > 0.05 else 0.0
            else:
                fps = 0.0
            fb_copy = bytes(self.ppu.render(pkt))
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
                "loss_pct": self.parser.loss_percent,
                "bytes": self.parser.bytes_received,
                "fps": fps,
                "age": age,
                "err": self.serial_error,
            }
        return pkt, stats, fb_copy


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
        super().__init__(title=f"PONG FPGBC (RISC-V) — Pantalla Original 160x144 vía UART 57600 8N1 [{port_name}]")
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
        self._last_fb = bytes(SCREEN_W * SCREEN_H * 4)
        self._last_pkt: Optional[PongTelemetryPacket] = None
        self._last_stats: dict = {"age": 999.0, "tiles_loaded": 0, "valid": 0}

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

        GLib.timeout_add(16, self.on_ui_tick)
        if auto_close_sec > 0.0:
            GLib.timeout_add(int(auto_close_sec * 1000), self.on_auto_close)

    def on_auto_close(self):
        self.close()
        return False

    def on_destroy(self, _widget):
        self.reader.stop()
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
        # J1 / FPGBC #1 (fiel a hal_pc.c: flechas/WASD, Z=A, X=B, Enter/Space=START, Esc/BackSpace=SELECT)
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

        # J2 / FPGBC #2 manual en modo 1 VS 1 CABLE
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

    def on_ui_tick(self):
        pkt, stats, fb_bytes = self.reader.snapshot_and_render()
        self._last_pkt = pkt
        self._last_stats = stats
        self._last_fb = fb_bytes

        connected = stats["age"] < 1.5 and stats["valid"] > 0
        if pkt is not None:
            self.cur_source = pkt.source_node
            self.cur_cable = pkt.cable_ok
            self.btn_src.set_label(f"Fuente: FPGBC #{pkt.source_node + 1}")
            self.btn_cable.set_label(f"Cable GB Link: {'ON' if pkt.cable_ok else 'OFF'}")
            if not pkt.auto_play and self.demo_mode != 0:
                self.demo_mode = 0
                self.btn_demo.set_label("Auto-Demo: OFF")

            status_txt = "CONECTADO" if connected else "PERDIDA DE SENAL UART"
            color = "#1f9d55" if connected else "#d63031"
            self.lbl_top.set_markup(
                f"<b>UART Virtual:</b> <span foreground='{color}'><b>{status_txt}</b></span> "
                f"({self.port_name} @ 57600 8N1)  |  "
                f"<b>Fuente:</b> FPGBC #{pkt.source_node + 1} ({pkt.role_name})  |  "
                f"<b>Estado:</b> {pkt.state_name}  |  "
                f"<b>FPS:</b> {stats['fps']:.1f} Hz"
            )
            hw_ok = "OK" if (not pkt.bus_fault and not pkt.link_oe_err) else "ALERTA HW"
            self.lbl_stats.set_markup(
                f"<b>VRAM PPU:</b> {stats['tiles_loaded']}/42 tiles, {stats['bg_rows']}/18 filas | "
                f"<b>Pkts:</b> {stats['valid']} OK (CRC Err: {stats['crc_err']}, Perdida: {stats['loss_pct']:.2f}%) | "
                f"<b>Frame FW:</b> #{pkt.frame_seq} | "
                f"<b>GB Link:</b> TX={pkt.link_tx_cnt} RX={pkt.link_rx_cnt} | "
                f"<b>HW:</b> {hw_ok}"
            )
        else:
            err = f" ({stats['err']})" if stats["err"] else ""
            self.lbl_top.set_markup(
                f"<b>UART Virtual:</b> <span foreground='#e67e22'><b>SINCRONIZANDO VRAM PPU</b></span> "
                f"({self.port_name} @ 57600 8N1){err}"
            )
            self.lbl_stats.set_text(
                f"Tiles PPU recibidos: {stats['tiles_loaded']}/42 | Filas BG_MAP: {stats['bg_rows']}/18 | "
                f"Bytes RX: {stats['bytes']} | CRC Err: {stats['crc_err']}"
            )

        self.canvas.queue_draw()

        if (
            self.screenshot_path is not None
            and not self.screenshot_done
            and pkt is not None
            and stats["tiles_loaded"] >= 42
            and stats["state_pkts"] >= self.screenshot_after_pkts
        ):
            self._save_surface_png(self.screenshot_path, fb_bytes, pkt, stats)
            self.screenshot_done = True

        return True

    def _draw_fb(self, cr: cairo.Context, width: int, height: int, fb_bytes: bytes, stats: dict):
        # Fondo negro puro alrededor del panel 160x144 (exacto a ClearBackground(BLACK) de hal_pc.c)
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
            msg = f"SINCRONIZANDO PPU POR UART 57600 ({stats.get('tiles_loaded', 0)}/42)..."
            ext = cr.text_extents(msg)
            cr.move_to(ox + (draw_w - ext.width) / 2, oy + draw_h / 2)
            cr.show_text(msg)
            return

        buf = bytearray(fb_bytes)
        src_surf = cairo.ImageSurface.create_for_data(buf, cairo.FORMAT_ARGB32, SCREEN_W, SCREEN_H, SCREEN_W * 4)
        cr.save()
        cr.translate(ox, oy)
        cr.scale(scale, scale)
        cr.set_source_surface(src_surf, 0, 0)
        cr.get_source().set_filter(cairo.FILTER_NEAREST)
        cr.paint()
        cr.restore()

        # Aviso discreto solo si se pierde comunicacion UART real > 1.5 s
        if stats.get("valid", 0) > 0 and stats.get("age", 999.0) >= 1.5:
            cr.set_source_rgba(0.0, 0.0, 0.0, 0.78)
            cr.rectangle(ox + 24, oy + draw_h // 2 - 28, draw_w - 48, 56)
            cr.fill()
            cr.set_source_rgb(1.0, 0.35, 0.35)
            cr.select_font_face("monospace", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
            cr.set_font_size(18)
            msg = "PERDIDA DE COMUNICACION UART 57600"
            ext = cr.text_extents(msg)
            cr.move_to(ox + (draw_w - ext.width) / 2, oy + draw_h // 2 + 6)
            cr.show_text(msg)

    def on_draw(self, widget: Gtk.Widget, cr: cairo.Context):
        alloc = widget.get_allocation()
        self._draw_fb(cr, alloc.width, alloc.height, self._last_fb, self._last_stats)
        return False

    def _save_surface_png(self, path: Path, fb_bytes: bytes, pkt: PongTelemetryPacket, stats: dict):
        path.parent.mkdir(parents=True, exist_ok=True)
        surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, PANEL_W, PANEL_H)
        cr = cairo.Context(surf)
        self._draw_fb(cr, PANEL_W, PANEL_H, fb_bytes, stats)
        surf.write_to_png(str(path))
        print(
            f"[pong_viewer] Captura original guardada en {path} "
            f"(frame=#{pkt.frame_seq}, estado={pkt.state_name}, tiles={stats['tiles_loaded']}/42, "
            f"ball=({pkt.ball_x},{pkt.ball_y}), score={pkt.score1}-{pkt.score2}, fps={stats['fps']:.1f})",
            flush=True,
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", required=True, help="Ruta al puerto serie virtual (/dev/pts/N)")
    parser.add_argument("--baud", type=int, default=57600, help="Baudrate (default 57600)")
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
