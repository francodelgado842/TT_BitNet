#!/usr/bin/env python3
"""Resume dimensiones del LEF y métricas de la corrida de LibreLane."""

import argparse
import csv
import json
import re
from decimal import Decimal
from pathlib import Path


def report(submission):
    (lef,) = submission.glob("*.lef")
    size = re.search(
        r"^\s*SIZE\s+([0-9.]+)\s+BY\s+([0-9.]+)\s*;",
        lef.read_text(encoding="utf-8"),
        re.MULTILINE,
    )
    if size is None:
        raise ValueError(f"No se encontró SIZE en {lef}")
    width, height = map(Decimal, size.groups())
    config = json.loads((submission / "resolved.json").read_text(encoding="utf-8"))
    with (submission / "stats" / "metrics.csv").open(newline="", encoding="utf-8") as stream:
        metrics = dict(csv.reader(stream))

    period = Decimal(str(config["CLOCK_PERIOD"]))
    print("# BitNet · layout SKY130A")
    print()
    print(f"- Reloj de la corrida: **{period:g} ns ({1000 / period:g} MHz)**.")
    print(f"- Macro según LEF: **{width:g} × {height:g} µm**, **{width * height:,.4f} µm²**.")
    print()
    print("| Métrica LibreLane/OpenROAD | Valor |")
    print("| --- | --- |")
    for label, key, unit in (
        ("Área del core", "design__core__area", "µm²"),
        ("Área de celdas estándar", "design__instance__area__stdcell", "µm²"),
        ("Cantidad de celdas estándar", "design__instance__count__stdcell", ""),
        ("Peor slack de setup", "timing__setup__ws", "ns"),
        ("Peor slack de hold", "timing__hold__ws", "ns"),
        ("Errores de ruteo detallado", "route__drc_errors", ""),
        ("Errores de Magic DRC", "magic__drc_error__count", ""),
        ("Errores de LVS", "design__lvs_error__count", ""),
    ):
        value = metrics.get(key)
        display = f"{value} {unit}".strip() if value is not None else "Sin dato"
        print(f"| {label} | {display} |")

    core = metrics.get("design__core__area")
    stdcells = metrics.get("design__instance__area__stdcell")
    if core and stdcells and Decimal(core) > 0:
        percent = 100 * Decimal(stdcells) / Decimal(core)
        print(f"| Área de celdas estándar / área del core | {percent:.2f}% |")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("submission", type=Path, help="Directorio tt_submission")
    report(parser.parse_args().submission)
