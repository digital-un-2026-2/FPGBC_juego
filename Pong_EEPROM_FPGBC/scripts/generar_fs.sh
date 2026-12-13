#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# generar_fs.sh - Genera los bitstreams .fs para FPGBC (Player 1 y Player 2)
#
# Los archivos .json ya vienen pre-sintetizados con Yosys GW2A y firmware 60 Hz.
# Este script ejecuta unicamente Place & Route (nextpnr-himbaechel) + gowin_pack.
#
# Uso:
#   ./generar_fs.sh           # Genera player1 y player2 (.fs)
#   ./generar_fs.sh player1   # Solo Consola 1
#   ./generar_fs.sh player2   # Solo Consola 2
# ============================================================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

TARGET="${1:-both}"
DEVICE="GW2AR-LV18EQ144PC8/I7"
FAMILY="GW2A-18C"
CST="constraints/fpgbc_gw2ar18.cst"
SDC="constraints/fpgbc_gw2ar18.sdc"

for cmd in nextpnr-himbaechel gowin_pack; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "ERROR: Falta '$cmd' en PATH." >&2
        echo "Activa OSS CAD Suite o el entorno pixi de FPGBC_digital_UN y vuelve a correr ./generar_fs.sh" >&2
        exit 1
    fi
done

pack_one() {
    local player="$1"
    local stage_dir="build/synth_${player}"
    local json="${stage_dir}/pong_fpgbc_${player}.json"
    local pnr_json="${stage_dir}/pong_fpgbc_${player}_pnr.json"
    local fs="${stage_dir}/pong_fpgbc_${player}.fs"

    if [ ! -f "$json" ]; then
        echo "No existe $json; ejecutando sintesis Yosys primero..."
        make "synth-p${player#player}"
    fi

    echo "=== [1/2] Place & Route GW2AR-18 ($player) ==="
    nextpnr-himbaechel \
        --json "$json" \
        --write "$pnr_json" \
        --device "$DEVICE" \
        --vopt "family=$FAMILY" \
        --vopt disable_gp_clock_routing \
        --vopt "cst=$CST" \
        --sdc "$SDC" \
        --timing-allow-fail \
        --report "${stage_dir}/pnr_report.json"

    echo "=== [2/2] Empaquetando bitstream ($fs) ==="
    gowin_pack -d "$FAMILY" -o "$fs" "$pnr_json"
    mkdir -p bitstreams
    cp "$fs" "bitstreams/pong_fpgbc_${player}.fs"
    cp "${stage_dir}/pnr_report.json" "bitstreams/pnr_report_${player}.json"
    [ -f "${stage_dir}/synth.log" ] && cp "${stage_dir}/synth.log" "bitstreams/synth_${player}.log"
    echo "LISTO: $fs (copiado a bitstreams/pong_fpgbc_${player}.fs)"
}

case "$TARGET" in
    player1|p1) pack_one player1 ;;
    player2|p2) pack_one player2 ;;
    both)       pack_one player1; pack_one player2 ;;
    *)
        echo "Uso: $0 [player1|player2|both]" >&2
        exit 1
        ;;
esac
