#!/usr/bin/env python3
"""Orquestador del puente UART virtual (PTY) entre simulacion RTL y visualizador.

Nota: el enlace fisico simulado GB Link entre FPGBC #1 y #2 permanece siempre a
57600 8N1. El baudrate configurable (--baud, default 921600) aplica unicamente
al canal virtual de telemetria hacia Python.
"""

import argparse
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time


def wait_for_port_file(port_file: Path, proc: subprocess.Popen, timeout_s: float = 15.0) -> str:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"El simulador RTL termino prematuramente (rc={proc.returncode})")
        if port_file.exists():
            txt = port_file.read_text(encoding="utf-8").strip()
            if txt.startswith("/dev/pts/") and Path(txt).exists():
                return txt
        time.sleep(0.02)
    raise TimeoutError("Tiempo agotado esperando el puerto UART virtual (/dev/pts/N)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim-bin", type=Path, required=True, help="Binario Verilator Vpong_sim_dual_top")
    parser.add_argument("--mode", choices=("menu", "dual", "single"), default="menu",
                        help="menu=arranca en titulo interactivo, dual=demo 2P cable, single=demo 1P IA")
    parser.add_argument("--source", type=int, choices=(0, 1), default=0, help="Fuente inicial: 0=FPGBC#1, 1=FPGBC#2")
    parser.add_argument("--fps", type=int, default=60, help="Limite de cuadros/s de simulacion (0=sin limite)")
    parser.add_argument("--baud", type=int, default=921600, help="Baudrate del canal de telemetria (default 921600)")
    parser.add_argument("--no-gui", action="store_true", help="Ejecuta solo simulador + PTY (para depuracion)")
    parser.add_argument("--no-auto", action="store_true", help="Desactiva manos virtuales automaticas")
    parser.add_argument("--screenshot", type=Path, default=None, help="Opcional: captura PNG en vivo desde la GUI")
    parser.add_argument("--screenshot-pkts", type=int, default=25, help="Paquetes STATE antes de capturar PNG")
    parser.add_argument("--auto-close-sec", type=float, default=0.0, help="Opcional: cerrar GUI tras N segundos")
    args = parser.parse_args()

    if not args.sim_bin.exists():
        print(f"ERROR: No existe el binario de simulacion {args.sim_bin}. Ejecuta 'make visual-build'.", file=sys.stderr)
        sys.exit(1)

    with tempfile.TemporaryDirectory(prefix="pong_uart_") as tmpdir:
        port_file = Path(tmpdir) / "virtual_uart.port"
        sim_cmd = [
            str(args.sim_bin),
            "--mode", args.mode,
            "--source", str(args.source),
            "--fps", str(args.fps),
            "--telem-baud", str(args.baud),
            "--port-file", str(port_file),
        ]
        if args.no_auto:
            sim_cmd.append("--no-auto")

        sim_proc = subprocess.Popen(sim_cmd)
        gui_proc = None

        def shutdown(_sig=None, _frame=None):
            if gui_proc is not None and gui_proc.poll() is None:
                gui_proc.terminate()
            if sim_proc.poll() is None:
                sim_proc.terminate()

        signal.signal(signal.SIGINT, shutdown)
        signal.signal(signal.SIGTERM, shutdown)

        try:
            port = wait_for_port_file(port_file, sim_proc)
            print(
                f"[uart_bridge] Puerto UART virtual listo: {port} "
                f"(telemetria {args.baud} 8N1 | GB Link 57600 8N1)",
                flush=True,
            )

            if args.no_gui:
                print(
                    f"[uart_bridge] Modo solo-simulador activo. Conecta el visualizador aparte con:\n"
                    f"  python3 visual/pong_viewer.py --port {port} --baud {args.baud}",
                    flush=True,
                )
                sim_proc.wait()
                return sim_proc.returncode or 0

            viewer_py = Path(__file__).resolve().parent / "pong_viewer.py"
            gui_cmd = [
                sys.executable, str(viewer_py),
                "--port", port,
                "--baud", str(args.baud),
                "--screenshot-pkts", str(args.screenshot_pkts),
            ]
            if args.screenshot is not None:
                gui_cmd.extend(["--screenshot", str(args.screenshot)])
            if args.auto_close_sec > 0.0:
                gui_cmd.extend(["--auto-close-sec", str(args.auto_close_sec)])

            gui_proc = subprocess.Popen(gui_cmd)
            gui_rc = gui_proc.wait()
            print(f"[uart_bridge] Visualizador cerrado (rc={gui_rc}); deteniendo simulacion RTL...", flush=True)
            if sim_proc.poll() is None:
                sim_proc.terminate()
                try:
                    sim_proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    sim_proc.kill()
            return gui_rc
        finally:
            if sim_proc.poll() is None:
                sim_proc.terminate()
                try:
                    sim_proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    sim_proc.kill()


if __name__ == "__main__":
    sys.exit(main())
