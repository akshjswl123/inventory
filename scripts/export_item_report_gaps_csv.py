#!/usr/bin/env python3
"""Export item-report lines with dish_code=0 or dish_cost=0 to CSV (same logic as itemReportSummary)."""
import argparse
import csv
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEMPLATE = ROOT / "scripts" / "itemReportSummary.sql"

CHANNEL_AREA = {
    "zomato": "UPPER(TRIM(area)) = 'ZOMATO'",
    "swiggy": "UPPER(TRIM(area)) = 'SWIGGY'",
    "dinein": "UPPER(TRIM(area)) NOT IN ('SWIGGY', 'ZOMATO')",
}
CHANNEL_LABEL = {"zomato": "Zomato", "swiggy": "Swiggy", "dinein": "Dine-in"}

AREA_RE = re.compile(
    r"AND \(\s*\n\s*UPPER\s*\(\s*TRIM\s*\(\s*\$3\s*\)\s*\)\s*=\s*'ALL'\s*\n\s*OR\s+area\s+ILIKE\s+TRIM\s*\(\s*\$3\s*\)\s*\n\s*\)",
    re.M,
)


def build_gap_sql(start: str, end: str, area_sql: str) -> str:
    tpl = TEMPLATE.read_text(encoding="utf-8")
    sql = AREA_RE.sub(f"AND ({area_sql})", tpl)
    sql = sql.replace("$1::date", f"'{start}'::date").replace("$2::date", f"'{end}'::date")
    head = sql.split("SELECT\n    min_date,")[0]
    return head + """
SELECT
    dish_code,
    item_name,
    sum_qty,
    dish_cost,
    dinein_menu_price,
    received_with_discount,
    CASE WHEN dish_code = '0' THEN 'yes' ELSE '' END AS missing_dishcode,
    CASE WHEN COALESCE(dish_cost, 0) = 0 THEN 'yes' ELSE '' END AS zero_dish_cost
FROM (
    SELECT
        COALESCE(NULLIF(TRIM(s.picked_dishcode), ''), '0') AS dish_code,
        s.item_name,
        s.sum_qty,
        COALESCE(s.picked_dish_cost, 0) AS dish_cost,
        COALESCE(s.picked_menu_price, 0) AS dinein_menu_price,
        s.received_with_discount
    FROM sales s
) r
WHERE dish_code = '0' OR COALESCE(dish_cost, 0) = 0
ORDER BY item_name;
"""


def run_psql(sql: str) -> list[list[str]]:
    proc = subprocess.run(
        [
            "docker",
            "exec",
            "-i",
            "-e",
            "PGPASSWORD=McpReadOnly_ChangeMe2026",
            "poc_db",
            "psql",
            "-h",
            "localhost",
            "-U",
            "mcp_reader",
            "-d",
            "poc",
            "-A",
            "-F",
            "|",
            "-t",
        ],
        input=sql,
        text=True,
        capture_output=True,
        timeout=120,
    )
    if proc.returncode != 0 or "ERROR" in proc.stderr:
        raise RuntimeError(proc.stderr or proc.stdout)
    rows = []
    for line in proc.stdout.splitlines():
        line = line.strip()
        if not line:
            continue
        parts = line.split("|")
        if len(parts) >= 8:
            rows.append(parts)
    return rows


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--start", default="2026-11-16")
    ap.add_argument("--end", default="2026-11-22")
    ap.add_argument(
        "-o",
        "--output",
        default=str(ROOT / "data" / "item_report_zero_dishcost_2026-11-16_22_all_channels.csv"),
    )
    args = ap.parse_args()

    fieldnames = [
        "channel",
        "start_date",
        "end_date",
        "dish_code",
        "item_name",
        "sum_qty",
        "dish_cost",
        "dinein_menu_price",
        "received_with_discount",
        "missing_dishcode",
        "zero_dish_cost",
    ]
    out_rows = []
    for key, area in CHANNEL_AREA.items():
        sql = build_gap_sql(args.start, args.end, area)
        for parts in run_psql(sql):
            out_rows.append(
                {
                    "channel": CHANNEL_LABEL[key],
                    "start_date": args.start,
                    "end_date": args.end,
                    "dish_code": parts[0],
                    "item_name": parts[1],
                    "sum_qty": parts[2],
                    "dish_cost": parts[3],
                    "dinein_menu_price": parts[4],
                    "received_with_discount": parts[5],
                    "missing_dishcode": parts[6],
                    "zero_dish_cost": parts[7],
                }
            )

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fieldnames)
        w.writeheader()
        w.writerows(out_rows)

    print(f"Wrote {len(out_rows)} rows to {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())