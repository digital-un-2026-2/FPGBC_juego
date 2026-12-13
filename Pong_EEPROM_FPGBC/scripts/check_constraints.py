#!/usr/bin/env python3
"""Audita coherencia entre fpgbc_gw2ar18.cst y los JSON sintetizados de P1 y P2."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys


BANK0_LP_PINS = {"122", "123", "124", "125", "126", "128"}
BANK1_HS_PINS = {"112", "113", "114", "115", "116", "117"}
BANK1_RST_PIN = "120"

REQUIRED_EXACT = {
    "SP": 16,
    "DPX9B": 2,
    "IOBUF": 2,
    "rPLL": 1,
    "OSC": 1,
    "BUFG": 1,
    "CLKDIV": 1,
    "OSER4": 1,
    "OSER8": 2,
    "IODELAY": 1,
    "TBUF": 6,
    "TLVDS_TBUF": 3,
}


def parse_cst(cst_path: Path):
    locs = {}
    attrs = {}
    re_loc = re.compile(r'^IO_LOC\s+"([^"]+)"\s+([0-9]+)\s*;')
    re_port = re.compile(r'^IO_PORT\s+"([^"]+)"\s+(.+?)\s*;')

    for lineno, raw in enumerate(cst_path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("//"):
            continue
        m_loc = re_loc.match(line)
        if m_loc:
            port, pin = m_loc.group(1), m_loc.group(2)
            if port in locs:
                raise AssertionError(f"{cst_path}:{lineno}: IO_LOC duplicado para {port}")
            locs[port] = pin
            continue
        m_port = re_port.match(line)
        if m_port:
            port, rest = m_port.group(1), m_port.group(2)
            kv = {}
            for tok in rest.split():
                if "=" in tok:
                    k, v = tok.split("=", 1)
                    kv[k] = v
            attrs[port] = kv
            continue
        raise AssertionError(f"{cst_path}:{lineno}: sintaxis no reconocida: {line}")

    if set(locs.keys()) != set(attrs.keys()):
        diff = set(locs.keys()) ^ set(attrs.keys())
        raise AssertionError(f"Puertos sin par IO_LOC/IO_PORT: {sorted(diff)}")

    # Verificar unicidad de pines fisicos
    pin_counts = Counter(locs.values())
    dups = {p: c for p, c in pin_counts.items() if c > 1}
    if dups:
        raise AssertionError(f"Pines fisicos duplicados en .cst: {dups}")

    return locs, attrs


def expand_json_ports(json_path: Path):
    data = json.loads(json_path.read_text(encoding="utf-8"))
    mod = data["modules"]["pong_fpgbc_top"]
    expanded = []
    for name, info in mod["ports"].items():
        width = len(info["bits"])
        if width == 1:
            expanded.append(name)
        else:
            for i in range(width):
                expanded.append(f"{name}[{i}]")
    counts = Counter(cell["type"] for cell in mod["cells"].values())
    sp_inits = {}
    for cname, cell in mod["cells"].items():
        if cell["type"] == "SP":
            init_vals = {
                k: v
                for k, v in cell.get("parameters", {}).items()
                if k.startswith("INIT_RAM_")
            }
            sp_inits[cname] = init_vals
    return set(expanded), counts, sp_inits


def check_banks(locs, attrs):
    for port, pin in locs.items():
        iostd = attrs[port].get("IO_TYPE")
        pull = attrs[port].get("PULL_MODE", "DEFAULT")
        if not iostd:
            raise AssertionError(f"{port} (pin {pin}): falta IO_TYPE")
        if pin in BANK0_LP_PINS:
            if iostd != "LVCMOS12" or pull != "NONE":
                raise AssertionError(f"Banco 0 {port} (pin {pin}): esperaba LVCMOS12/NONE, got {iostd}/{pull}")
        elif pin in BANK1_HS_PINS:
            if iostd != "LVDS25" or pull != "NONE":
                raise AssertionError(f"Banco 1 HS {port} (pin {pin}): esperaba LVDS25/NONE, got {iostd}/{pull}")
        elif pin == BANK1_RST_PIN:
            if iostd != "LVCMOS25" or pull != "UP":
                raise AssertionError(f"Banco 1 RST {port} (pin 120): esperaba LVCMOS25/UP, got {iostd}/{pull}")
        else:
            if iostd != "LVCMOS33":
                raise AssertionError(f"Pin GPIO {port} (pin {pin}): esperaba LVCMOS33, got {iostd}")


def check_json(label: str, path: Path, cst_ports: set):
    ports, counts, sp_inits = expand_json_ports(path)
    if ports != cst_ports:
        missing = sorted(ports - cst_ports)
        extra = sorted(cst_ports - ports)
        raise AssertionError(f"{label}: biyeccion puerto<->pin rota; faltan={missing}, sobran={extra}")

    for prim, req in REQUIRED_EXACT.items():
        got = counts.get(prim, 0)
        if got != req:
            raise AssertionError(f"{label}: primitiva {prim}={got}, esperada={req}")

    total_bsram = counts["SP"] + counts["DPX9B"] + counts["SPX9"]
    if total_bsram > 46:
        raise AssertionError(f"{label}: BSRAM excedida ({total_bsram}/46)")

    nonzero_sp = 0
    for cname, init_dict in sp_inits.items():
        if len(init_dict) != 64:
            raise AssertionError(f"{label}: celda SP {cname} tiene {len(init_dict)} bloques INIT_RAM_*, esperados 64")
        if any(set(val) != {"0"} for val in init_dict.values()):
            nonzero_sp += 1
    if nonzero_sp == 0:
        raise AssertionError(f"{label}: todas las celdas SP estan en cero (firmware no embebido)")

    return counts, sp_inits, total_bsram, nonzero_sp


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cst", type=Path, required=True)
    parser.add_argument("--p1-json", type=Path, required=True)
    parser.add_argument("--p2-json", type=Path, required=True)
    args = parser.parse_args()

    locs, attrs = parse_cst(args.cst)
    check_banks(locs, attrs)
    cst_ports = set(locs.keys())

    c1, init1, b1, nz1 = check_json("player1", args.p1_json, cst_ports)
    c2, init2, b2, nz2 = check_json("player2", args.p2_json, cst_ports)

    if init1 == init2:
        raise AssertionError("player1 y player2 tienen INIT_RAM_* identicos en SP")

    print(
        f"PASS [check_constraints]: {len(cst_ports)} puertos/pines 1:1 sin conflictos | "
        f"Banco0=LVCMOS12, Banco1=LVDS25+LVCMOS25(120) | "
        f"P1 BSRAM={b1}/46 (SP={c1['SP']},DPX9B={c1['DPX9B']},SPX9={c1['SPX9']}, RAM16SDP4={c1.get('RAM16SDP4',0)}, sp_activas={nz1}/16) | "
        f"P2 BSRAM={b2}/46 | INIT_RAM P1!=P2 verificado"
    )


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"FAIL [check_constraints]: {exc}", file=sys.stderr)
        sys.exit(1)
