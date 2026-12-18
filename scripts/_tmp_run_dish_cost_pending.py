#!/usr/bin/env python3
"""Run dish_cost_cases.sql per code; print dish_total only."""
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SQL = ROOT / "scripts/useful_queries/dish_cost_cases.sql"
base_sql = SQL.read_text()

# Already have from dish_cost_sql_run
cached = {
    "D025": "30.3971", "D027": "34.8971", "D031": "40.8694", "D034": "37.4500",
    "D035": "34.2000", "D036": "39.2000", "D037": "56.0706",
    "D065": "0.0000", "D066": "0.0000", "D174": "", "MA1": "0.0000", "P12": "0.0000",
}

codes = [
    "D065", "D066", "D174", "MA1", "P12",
    "D028", "D115",
    "D025", "D027", "D031", "D034", "D035", "D036", "D037",
    "D025-F", "D027-F", "D031-F", "D034-F", "D035-F", "D036-F", "D037-F",
    "D055", "D078", "D087", "D089", "D108", "D116", "D117", "D118", "D119",
    "D120", "D121", "D133", "D168", "D016", "D044", "D043",
    "D9001", "D9002", "D9003", "D9005", "D9006", "D9007", "D9008", "D9009",
    "D9013", "D9016", "D9017", "D9019", "D9020", "D9021", "D9022", "D9023",
    "D9024", "D9025", "D9027", "D9028", "D9029", "D9031", "D9033",
]

needle = "        NULL::text AS dishcode,"


def run_one(code: str) -> str:
    q = base_sql.replace(needle, f"        '{code}'::text AS dishcode,", 1)
    proc = subprocess.run(
        ["docker", "exec", "-i", "poc_db", "psql", "-U", "poc", "-d", "poc", "-v", "ON_ERROR_STOP=1", "-t", "-A"],
        input=q,
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        return f"(error)"
    total = ""
    for line in proc.stdout.splitlines():
        if not line.strip():
            continue
        parts = line.split("|")
        if len(parts) >= 2 and parts[0].strip().lower() == "dish_total":
            total = parts[-3] if len(parts) > 10 else parts[-1]
            # output columns vary; find dish_cost column by header... use last numeric field before incomplete
            # dish_total row: dish_total|code|name|...|dish_cost|...
            for i, p in enumerate(parts):
                if p.strip().lower() == "dish_total":
                    if len(parts) > 18:
                        total = parts[18].strip()  # dish_cost position in export
                    break
    # simpler: re-query pattern from output - last lines often dish_total
    for line in reversed(proc.stdout.splitlines()):
        if not line.strip():
            continue
        parts = line.split("|")
        if parts and parts[0].strip().lower() == "dish_total":
            # row_kind|dish_code|dishname|dish_case|line_kind|itemname|pgNo|scoops|qty|dest|factor|rate|line_cost|...|dish_cost|
            if len(parts) >= 19:
                return parts[18].strip() or ""
            return ""
    return ""


for code in codes:
    if code in cached:
        val = cached[code]
    else:
        val = run_one(code)
    print(f"{code}\t{val if val else '—'}")