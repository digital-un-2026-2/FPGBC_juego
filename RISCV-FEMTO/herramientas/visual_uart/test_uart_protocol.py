#!/usr/bin/env python3
"""Pruebas automatizadas de PONG-UART-TLM v2, PTY 8N1, deltas sparse, menus y Dual-FPGA."""

import argparse
import os
from pathlib import Path
import pty
import subprocess
import sys
import tempfile
import termios
import time

import cairo
import serial

from pong_viewer import PANEL_H, PANEL_W, PpuFrameBuffer, SCREEN_H, SCREEN_W
from protocol import (
    BgRowPacket,
    CMD_INJECT_NOISE,
    CMD_SET_BTN_P1,
    CMD_SET_CABLE,
    CMD_SET_SOURCE,
    CMD_SYNC_VRAM,
    PongTelemetryPacket,
    TelemetryStreamParser,
    TileDataPacket,
    crc16_ccitt,
    encode_bg_row_packet,
    encode_bg_sparse_packet,
    encode_control,
    encode_telemetry_packet,
    encode_tile_packet,
)

BTN_UP = 0x01
BTN_DOWN = 0x02
BTN_A = 0x10
BTN_START = 0x40
BTN_SELECT = 0x80


def configure_pty_8n1(fd: int, baud: int = 921600) -> None:
    baud_const = getattr(termios, f"B{baud}")
    attrs = termios.tcgetattr(fd)
    attrs[0] = 0
    attrs[1] = 0
    attrs[2] = (attrs[2] & ~termios.CSIZE) | termios.CS8 | termios.CLOCAL | termios.CREAD
    attrs[2] &= ~(termios.PARENB | termios.PARODD | termios.CSTOPB)
    attrs[3] = 0
    attrs[4] = baud_const
    attrs[5] = baud_const
    termios.tcsetattr(fd, termios.TCSANOW, attrs)


def bg_to_lines(bg_map) -> list:
    out = []
    for row in bg_map:
        chars = []
        for t in row:
            if 15 <= t <= 40:
                chars.append(chr(ord("A") + (t - 15)))
            elif 5 <= t <= 14:
                chars.append(chr(ord("0") + (t - 5)))
            elif t == 41:
                chars.append(">")
            elif t == 2:
                chars.append("=")
            elif t == 4:
                chars.append("|")
            else:
                chars.append(" ")
        out.append("".join(chars))
    return out


def save_ppu_png(path: Path, ppu: PpuFrameBuffer, pkt: PongTelemetryPacket) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fb = bytearray(ppu.render(pkt))
    src = cairo.ImageSurface.create_for_data(fb, cairo.FORMAT_ARGB32, SCREEN_W, SCREEN_H, SCREEN_W * 4)
    out = cairo.ImageSurface(cairo.FORMAT_ARGB32, PANEL_W, PANEL_H)
    cr = cairo.Context(out)
    cr.set_source_rgb(0.0, 0.0, 0.0)
    cr.rectangle(0, 0, PANEL_W, PANEL_H)
    cr.fill()
    scale = 4
    ox = (PANEL_W - SCREEN_W * scale) // 2
    oy = (PANEL_H - SCREEN_H * scale) // 2
    cr.translate(ox, oy)
    cr.scale(scale, scale)
    cr.set_source_surface(src, 0, 0)
    cr.get_source().set_filter(cairo.FILTER_NEAREST)
    cr.paint()
    out.write_to_png(str(path))


def test_protocol_unit() -> None:
    sample = PongTelemetryPacket(
        source_node=0, role=2, link_active=True, link_oe_err=False, bus_fault=False,
        auto_play=False, cable_ok=True, game_state=2, p1_vis=True, p2_vis=True,
        ball_vis=True, p1_shake=False, p2_shake=True, over_result=0,
        p1_x=8, p1_y=52, p2_x=145, p2_y=60, ball_x=92, ball_y=70,
        paddle_w=8, paddle_h=32, ball_s=8, score1=3, score2=2,
        frame_seq=1234, link_rx_cnt=77, link_tx_cnt=88,
    )
    raw_state = encode_telemetry_packet(sample)
    raw_tile = encode_tile_packet(3, bytes.fromhex("3c3c7e7effffffffffffffff7e7e3c3c"))
    raw_bg_full = encode_bg_row_packet(2, tuple([0] * 6 + [30, 0, 29, 0, 28, 0, 21] + [0] * 7))
    raw_bg_empty = encode_bg_row_packet(5, (0,) * 20)
    raw_bg_sparse1 = encode_bg_sparse_packet(1, [(6, 7), (13, 8)])
    raw_bg_sparse2 = encode_bg_sparse_packet(1, [(6, 9)])

    assert len(raw_state) == 22
    assert len(raw_tile) == 24
    assert len(raw_bg_full) == 28
    assert len(raw_bg_empty) == 8
    assert len(raw_bg_sparse1) == 12
    assert len(raw_bg_sparse2) == 10
    assert crc16_ccitt(raw_state[2:20]) == (raw_state[20] | (raw_state[21] << 8))

    bad = bytearray(raw_state)
    bad[10] ^= 0xFF
    parser = TelemetryStreamParser()
    stream = (
        b"\x00\xFF\xAA\x00"
        + bytes(bad)
        + raw_tile[:10]
        + raw_tile
        + raw_bg_full
        + raw_bg_empty
        + raw_bg_sparse1
        + raw_bg_sparse2
        + raw_state
    )
    pkts = parser.feed(stream)
    assert len(pkts) == 6, f"Esperados 6 paquetes validos, got {len(pkts)}"
    assert isinstance(pkts[0], TileDataPacket) and pkts[0].tile_idx == 3
    assert isinstance(pkts[1], BgRowPacket) and pkts[1].row_idx == 2 and pkts[1].tiles[6] == 30
    assert isinstance(pkts[2], BgRowPacket) and pkts[2].row_idx == 5 and all(t == 0 for t in pkts[2].tiles)
    assert isinstance(pkts[3], BgRowPacket) and pkts[3].tiles[6] == 7 and pkts[3].tiles[13] == 8
    assert isinstance(pkts[4], BgRowPacket) and pkts[4].tiles[6] == 9 and pkts[4].tiles[13] == 8
    assert isinstance(pkts[5], PongTelemetryPacket) and pkts[5] == sample
    assert parser.crc_errors >= 1 and parser.resync_bytes > 0
    print("PASS [test_protocol_unit]: PONG-UART-TLM v2 (STATE 22B, TILE 24B, BG 28B/10-20B sparse/8B, CRC16 y resync)")


def test_pty_loopback(baud: int = 921600) -> None:
    master_fd, slave_fd = pty.openpty()
    slave_name = os.ttyname(slave_fd)
    configure_pty_8n1(master_fd, baud)
    configure_pty_8n1(slave_fd, baud)
    try:
        with serial.Serial(slave_name, baudrate=baud, bytesize=8, parity="N", stopbits=1, timeout=0.5) as ser:
            assert ser.baudrate == baud and ser.bytesize == 8 and ser.parity == "N" and ser.stopbits == 1
            parser = TelemetryStreamParser()
            raw_tile = encode_tile_packet(3, bytes.fromhex("3c3c7e7effffffffffffffff7e7e3c3c"))
            raw_row = encode_bg_row_packet(1, (0,) * 6 + (8,) + (0,) * 6 + (7,) + (0,) * 6)
            raw_sp = encode_bg_sparse_packet(1, [(6, 9)])
            os.write(master_fd, raw_tile)
            os.write(master_fd, raw_row)
            bad = bytearray(raw_row)
            bad[8] ^= 0x55
            os.write(master_fd, bytes(bad))
            os.write(master_fd, raw_sp)

            deadline = time.monotonic() + 2.0
            got = []
            while len(got) < 3 and time.monotonic() < deadline:
                chunk = ser.read(512)
                if chunk:
                    got.extend(parser.feed(chunk))
            assert len(got) == 3 and parser.crc_errors == 1
            assert isinstance(got[2], BgRowPacket) and got[2].tiles[6] == 9 and got[2].tiles[13] == 7
            print(f"PASS [test_pty_loopback]: {slave_name} @ {baud} 8N1 (3 OK incl. sparse, 1 CRC rechazado)")
    finally:
        os.close(master_fd)
        os.close(slave_fd)


def _start_sim(sim_bin: Path, mode: str, max_frames: int, baud: int = 921600):
    tmpdir = tempfile.TemporaryDirectory(prefix="pong_v2_")
    port_file = Path(tmpdir.name) / "uart.port"
    proc = subprocess.Popen(
        [
            str(sim_bin),
            "--mode", mode,
            "--fps", "0",
            "--telem-baud", str(baud),
            "--max-frames", str(max_frames),
            "--port-file", str(port_file),
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    deadline = time.monotonic() + 15.0
    port = ""
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            out = proc.stdout.read() if proc.stdout else ""
            tmpdir.cleanup()
            raise RuntimeError(f"Simulador fallo:\n{out}")
        if port_file.exists():
            port = port_file.read_text(encoding="utf-8").strip()
            if port.startswith("/dev/pts/"):
                break
        time.sleep(0.02)
    assert port, "No se creo puerto PTY"
    return tmpdir, proc, port


def test_rtl_menus_and_modes(sim_bin: Path, baud: int = 921600) -> None:
    """Verifica todos los menus originales, dificultades, LOCAL y CABLE desde la PPU real via UART."""
    tmpdir, proc, port = _start_sim(sim_bin, "menu", max_frames=500, baud=baud)
    try:
        parser = TelemetryStreamParser()
        ppu = PpuFrameBuffer()
        latest = [None]

        def pump(ser, state_steps: int, timeout: float = 15.0):
            start_s = parser.state_packets
            end_t = time.monotonic() + timeout
            while parser.state_packets - start_s < state_steps and time.monotonic() < end_t:
                chunk = ser.read(2048)
                if not chunk:
                    continue
                for pkt in parser.feed(chunk):
                    if isinstance(pkt, TileDataPacket):
                        ppu.update_tile(pkt.tile_idx, pkt.data)
                    elif isinstance(pkt, BgRowPacket):
                        ppu.update_bg_row(pkt.row_idx, pkt.tiles)
                    elif isinstance(pkt, PongTelemetryPacket):
                        assert not pkt.bus_fault and not pkt.link_oe_err
                        latest[0] = pkt

        def tap(ser, mask: int, hold: int = 3, settle: int = 4):
            ser.write(encode_control(CMD_SET_BTN_P1, mask))
            ser.flush()
            pump(ser, hold)
            ser.write(encode_control(CMD_SET_BTN_P1, 0))
            ser.flush()
            pump(ser, settle)

        with serial.Serial(port, baudrate=baud, bytesize=8, parity="N", stopbits=1, timeout=0.02) as ser:
            ser.write(encode_control(CMD_SYNC_VRAM, 1))
            ser.flush()
            deadline = time.monotonic() + 20.0
            while (len(ppu.tile_loaded) < 42 or parser.state_packets < 6) and time.monotonic() < deadline:
                pump(ser, 1, timeout=2.0)

            assert len(ppu.tile_loaded) >= 42, f"Solo llegaron {len(ppu.tile_loaded)}/42 tiles"
            assert ppu.tile_raw[3] == bytes.fromhex("3c3c7e7effffffffffffffff7e7e3c3c"), "TILE_BALL no coincide con tiles.c"
            lines = "\n".join(bg_to_lines(ppu.bg_map))
            assert "P O N G" in lines and "CONTRA IA" in lines and "1 VS 1" in lines and "PULSA START" in lines, lines
            save_ppu_png(Path("simulation/results/screen_01_menu_principal.png"), ppu, latest[0])

            # 2. CONTRA LA IA -> FACIL / NORMAL / DIFICIL y mover cursor
            tap(ser, BTN_START)
            lines = "\n".join(bg_to_lines(ppu.bg_map))
            assert "CONTRA LA IA" in lines and "FACIL" in lines and "NORMAL" in lines and "DIFICIL" in lines, lines
            tap(ser, BTN_DOWN)
            lines = "\n".join(bg_to_lines(ppu.bg_map))
            assert "> DIFICIL" in lines, lines
            save_ppu_png(Path("simulation/results/screen_02_menu_ia_dificil.png"), ppu, latest[0])

            # 3. Iniciar partida CONTRA IA (DIFICIL), sacar y pausar
            tap(ser, BTN_START)
            tap(ser, BTN_START, settle=10)
            assert latest[0].game_state == 2, f"Esperado ST_PLAY, got {latest[0].game_state}"
            save_ppu_png(Path("simulation/results/screen_03_partida_1p_ia.png"), ppu, latest[0])
            tap(ser, BTN_START)
            lines = "\n".join(bg_to_lines(ppu.bg_map))
            assert "PAUSA" in lines and "SELECT MENU" in lines, lines
            save_ppu_png(Path("simulation/results/screen_04_pausa.png"), ppu, latest[0])
            tap(ser, BTN_SELECT)

            # 4. Entrar a 1 VS 1 -> LOCAL / CABLE
            tap(ser, BTN_DOWN)
            tap(ser, BTN_START)
            lines = "\n".join(bg_to_lines(ppu.bg_map))
            assert "1 VS 1" in lines and "LOCAL" in lines and "CABLE" in lines, lines
            save_ppu_png(Path("simulation/results/screen_05_menu_1vs1.png"), ppu, latest[0])

            # 5. Entrar a 1 VS 1 LOCAL -> J1 / J2 y control J2 con BTN_A
            tap(ser, BTN_START)
            lines = "\n".join(bg_to_lines(ppu.bg_map))
            assert "J1" in lines and "J2" in lines, lines
            p2y_before = latest[0].p2_y
            tap(ser, BTN_A, hold=6, settle=3)
            assert latest[0].p2_y < p2y_before, f"J2 no subio con BTN_A ({p2y_before} -> {latest[0].p2_y})"
            tap(ser, BTN_START, settle=8)
            save_ppu_png(Path("simulation/results/screen_06_1vs1_local.png"), ppu, latest[0])
            tap(ser, BTN_START)
            tap(ser, BTN_SELECT)

            # 6. Entrar a 1 VS 1 -> CABLE (CONECTANDO -> handshake real -> JUGANDO)
            tap(ser, BTN_DOWN)
            tap(ser, BTN_START)
            tap(ser, BTN_DOWN)
            tap(ser, BTN_START, settle=2)
            saw_connect = "CONECTANDO" in "\n".join(bg_to_lines(ppu.bg_map))
            if saw_connect:
                save_ppu_png(Path("simulation/results/screen_07_conectando.png"), ppu, latest[0])
            deadline = time.monotonic() + 15.0
            while latest[0].role not in (2, 3) and time.monotonic() < deadline:
                pump(ser, 2, timeout=2.0)
            assert latest[0].role in (2, 3), f"No negocio rol Maestro/Esclavo en CABLE (rol={latest[0].role})"
            lines = "\n".join(bg_to_lines(ppu.bg_map))
            assert "TU" in lines, lines
            tap(ser, BTN_START, settle=12)
            save_ppu_png(Path("simulation/results/screen_08_1vs1_cable.png"), ppu, latest[0])

        proc.terminate()
        proc.communicate(timeout=5)
        print(
            f"PASS [test_rtl_menus_and_modes]: 42/42 tiles originales | menu principal, CONTRA IA (DIFICIL), "
            f"PAUSA, 1 VS 1 LOCAL (J1/J2+BTN_A) y 1 VS 1 CABLE (handshake rol={latest[0].role_name}) @ {baud} 8N1 "
            f"+ 8 capturas PNG fieles en simulation/results/"
        )
    finally:
        if proc.poll() is None:
            proc.kill()
        tmpdir.cleanup()


def test_rtl_dual_fpga_live(sim_bin: Path, target_frames: int = 560, baud: int = 921600) -> None:
    tmpdir, proc, port = _start_sim(sim_bin, "dual", max_frames=target_frames + 260, baud=baud)
    try:
        parser = TelemetryStreamParser()
        ppu = PpuFrameBuffer()
        states_seen = set()
        roles_seen = set()
        sources_seen = set()
        ball_positions = set()
        p1_ys = set()
        p2_ys = set()
        max_score_sum = 0
        link_rx_vals = set()
        link_tx_vals = set()
        x_reversals = 0
        y_reversals = 0
        prev_bx = prev_by = None
        prev_dx = prev_dy = 0
        noise_sent = source_switched = cable_cut_sent = lost_seen = False
        lost_saved = False
        t0 = time.monotonic()

        with serial.Serial(port, baudrate=baud, bytesize=8, parity="N", stopbits=1, timeout=0.02) as ser:
            end_time = time.monotonic() + 60.0
            while time.monotonic() < end_time and parser.state_packets < target_frames:
                try:
                    chunk = ser.read(2048)
                except serial.SerialException:
                    if proc.poll() is not None:
                        break
                    raise
                if not chunk:
                    if proc.poll() is not None:
                        break
                    continue
                for pkt in parser.feed(chunk):
                    if isinstance(pkt, TileDataPacket):
                        ppu.update_tile(pkt.tile_idx, pkt.data)
                        continue
                    if isinstance(pkt, BgRowPacket):
                        ppu.update_bg_row(pkt.row_idx, pkt.tiles)
                        continue
                    assert not pkt.bus_fault, "bus_fault detectado en RTL"
                    assert not pkt.link_oe_err, "link_oe!=0 detectado en RTL"
                    assert pkt.paddle_w == 8 and pkt.paddle_h == 32 and pkt.ball_s == 8
                    states_seen.add(pkt.game_state)
                    roles_seen.add(pkt.role)
                    sources_seen.add(pkt.source_node)
                    link_rx_vals.add(pkt.link_rx_cnt)
                    link_tx_vals.add(pkt.link_tx_cnt)
                    if pkt.game_state == 2:
                        ball_positions.add((pkt.ball_x, pkt.ball_y))
                        p1_ys.add(pkt.p1_y)
                        p2_ys.add(pkt.p2_y)
                        if prev_bx is not None and prev_by is not None:
                            dx = pkt.ball_x - prev_bx
                            dy = pkt.ball_y - prev_by
                            if 0 < abs(dx) < 12:
                                if prev_dx != 0 and (dx > 0) != (prev_dx > 0):
                                    x_reversals += 1
                                prev_dx = dx
                            if 0 < abs(dy) < 12:
                                if prev_dy != 0 and (dy > 0) != (prev_dy > 0):
                                    y_reversals += 1
                                prev_dy = dy
                        prev_bx, prev_by = pkt.ball_x, pkt.ball_y
                    else:
                        prev_bx = prev_by = None
                        prev_dx = prev_dy = 0
                    max_score_sum = max(max_score_sum, pkt.score1 + pkt.score2)

                    if not source_switched and parser.state_packets >= 120:
                        ser.write(encode_control(CMD_SET_SOURCE, 1))
                        ser.flush()
                        source_switched = True
                    if not noise_sent and parser.state_packets >= 200:
                        ser.write(encode_control(CMD_INJECT_NOISE, 3))
                        ser.flush()
                        noise_sent = True
                    if not cable_cut_sent and parser.state_packets >= 350:
                        ser.write(encode_control(CMD_SET_CABLE, 0))
                        ser.flush()
                        cable_cut_sent = True
                    if pkt.game_state == 6:
                        lost_seen = True
                        if not lost_saved and len(ppu.tile_loaded) >= 42:
                            save_ppu_png(Path("simulation/results/screen_09_sin_conexion.png"), ppu, pkt)
                            lost_saved = True

        elapsed = time.monotonic() - t0
        eff_fps = parser.state_packets / elapsed if elapsed > 0 else 0.0

        proc.terminate()
        sim_out, _ = proc.communicate(timeout=5)

        assert parser.state_packets >= target_frames - 20
        assert 2 in states_seen
        assert ({2, 3} & roles_seen)
        assert sources_seen == {0, 1}
        assert len(ball_positions) >= 40
        assert (x_reversals + y_reversals) >= 2
        assert len(p1_ys) >= 4 and len(p2_ys) >= 4
        assert max_score_sum >= 1
        assert len(link_rx_vals) >= 10 and len(link_tx_vals) >= 10
        assert parser.crc_errors >= 1
        assert lost_seen

        print(
            f"PASS [test_rtl_dual_fpga_live]: {parser.state_packets} cuadros STATE ({parser.valid_packets} pkts v2) "
            f"en {elapsed:.2f}s ({eff_fps:.1f} FPS) @ {baud} 8N1 | tiles={len(ppu.tile_loaded)}/42 | "
            f"fuentes={sorted(sources_seen)} | roles={sorted(roles_seen)} | "
            f"ball_pos={len(ball_positions)} | rebotes(X/Y)={x_reversals}/{y_reversals} | "
            f"p1_y={len(p1_ys)} p2_y={len(p2_ys)} | max_score_sum={max_score_sum} | "
            f"crc_err={parser.crc_errors} (recuperado) | SIN_CONEXION={lost_seen}"
        )
        for line in sim_out.splitlines():
            if line.startswith(("VIRTUAL_UART_PORT", "SIM_CONFIG", "SIM_SUMMARY")):
                print("  [RTL]", line)
    finally:
        if proc.poll() is None:
            proc.kill()
        tmpdir.cleanup()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim-bin", type=Path, default=Path("build/visual/Vpong_sim_dual_top"))
    parser.add_argument("--baud", type=int, default=921600)
    parser.add_argument("--skip-rtl", action="store_true")
    args = parser.parse_args()

    test_protocol_unit()
    test_pty_loopback(args.baud)
    if not args.skip_rtl:
        test_rtl_menus_and_modes(args.sim_bin, args.baud)
        test_rtl_dual_fpga_live(args.sim_bin, baud=args.baud)
    print("=== TODAS LAS PRUEBAS PONG-UART-TLM v2, MENUS ORIGINALES Y DUAL-FPGA SUPERADAS ===")


if __name__ == "__main__":
    main()
