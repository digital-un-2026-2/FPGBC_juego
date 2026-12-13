#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# flash_fpgbc.sh - Programa FPGBC (GW2AR-18C) por openFPGALoader + FT232RL
# Uso: ./scripts/flash_fpgbc.sh <player1|player2> [ram|flash]
# ============================================================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "Uso: $0 <player1|player2> [ram|flash]" >&2
    exit 1
fi

case "$1" in
    player1|p1) PLAYER="player1" ;;
    player2|p2) PLAYER="player2" ;;
    *) echo "ERROR: primer argumento debe ser player1 o player2" >&2; exit 1 ;;
esac

MODE="${2:-ram}"
if [ -f "build/synth_${PLAYER}/pong_fpgbc_${PLAYER}.fs" ]; then
    FS="build/synth_${PLAYER}/pong_fpgbc_${PLAYER}.fs"
else
    FS="bitstreams/pong_fpgbc_${PLAYER}.fs"
fi

if ! command -v openFPGALoader >/dev/null 2>&1; then
    echo "ERROR: openFPGALoader no esta instalado en PATH." >&2
    exit 2
fi

if [ ! -f "$FS" ]; then
    echo "ERROR: No existe $FS. Ejecuta primero make bitstream" >&2
    exit 3
fi

case "$MODE" in
    ram)
        echo "=== Programando SRAM volatil ($PLAYER -> $FS) ==="
        openFPGALoader --cable ft232RL --pins TXD:CTS:RTS:RXD "$FS"
        ;;
    flash)
        echo "=== Programando Flash SPI externa W25Q16 ($PLAYER -> $FS) ==="
        openFPGALoader --cable ft232RL --pins TXD:CTS:RTS:RXD -f "$FS"
        ;;
    *)
        echo "ERROR: modo debe ser ram o flash" >&2
        exit 1
        ;;
esac
