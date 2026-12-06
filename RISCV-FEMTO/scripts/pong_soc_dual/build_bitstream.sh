#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# build_bitstream.sh - Flujo reproducible Yosys -> nextpnr-himbaechel -> Apicula
# Uso: ./scripts/build_bitstream.sh [player1|player2|both]
# ============================================================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

TARGET="${1:-both}"
DEVICE="GW2AR-LV18EQ144PC8/I7"
FAMILY="GW2A-18C"
CST="constraints/fpgbc_gw2ar18.cst"
SDC="constraints/fpgbc_gw2ar18.sdc"

check_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "ERROR: Falta herramienta externa '$1' en PATH." >&2
        echo "Instala OSS CAD Suite o paquetes equivalentes (nextpnr-himbaechel + apycula >= 0.36)." >&2
        return 1
    fi
}

build_one() {
    local player="$1"
    local stage_dir="build/synth_${player}"
    local json="${stage_dir}/pong_fpgbc_${player}.json"
    local pnr_json="${stage_dir}/pong_fpgbc_${player}_pnr.json"
    local fs="${stage_dir}/pong_fpgbc_${player}.fs"

    echo "=== [1/3] Compilando firmware + sintesis Yosys GW2A ($player) ==="
    make "stage8-synth-p${player#player}"

    echo "=== [2/3] Verificando toolchain PnR / Packing ($player) ==="
    local missing=0
    check_cmd nextpnr-himbaechel || missing=1
    check_cmd gowin_pack || missing=1
    if [ "$missing" -ne 0 ]; then
        echo "BLOQUEO: El JSON sintetizado quedo listo en $json, pero faltan nextpnr-himbaechel/gowin_pack para generar $fs." >&2
        exit 2
    fi

    echo "=== [3/3] Ejecutando Place & Route + Packing ($fs) ==="
    nextpnr-himbaechel \
        --json "$json" \
        --write "$pnr_json" \
        --device "$DEVICE" \
        --vopt "family=$FAMILY" \
        --vopt disable_gp_clock_routing \
        --vopt "cst=$CST" \
        --sdc "$SDC" \
        --report "${stage_dir}/pnr_report.json"

    # Compatibilidad Apicula >= 0.36 (soporte nativo Banco 0 LVCMOS12 + Banco 1 LVDS25/LVCMOS25)
    gowin_pack -d "$FAMILY" -o "$fs" "$pnr_json"
    echo "LISTO: Bitstream generado en $fs"
}

case "$TARGET" in
    player1|p1) build_one player1 ;;
    player2|p2) build_one player2 ;;
    both)       build_one player1; build_one player2 ;;
    *)
        echo "Uso: $0 [player1|player2|both]" >&2
        exit 1
        ;;
esac
