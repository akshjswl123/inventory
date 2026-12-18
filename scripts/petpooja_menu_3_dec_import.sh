#!/usr/bin/env bash
# Load PetPooja items export into public.petpooja_menu_3_dec (latest menu snapshot for dish_cost joins).
# Usage: ./scripts/petpooja_menu_3_dec_import.sh [csv_path] [database]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CSV="${1:-$ROOT/data/petpoojas_menu_3Dec_items_442353_2026-12-03.csv}"
DB="${2:-poc}"
CONTAINER="${POC_DB_CONTAINER:-poc_db}"

if [[ ! -f "$CSV" ]]; then
  echo "CSV not found: $CSV" >&2
  exit 1
fi

echo "Ensuring petpooja_menu_3_dec table ..."
docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 \
  < "$ROOT/scripts/petpooja_menu_3_dec.sql"

echo "Truncating petpooja_menu_3_dec and importing $CSV ..."
docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 \
  -c "TRUNCATE public.petpooja_menu_3_dec;"

COPY_COLS="item_id,category_name,item_name,online_name,short_code,item_base_price,container_charge,dietary,item_rank"

python3 - "$CSV" "$CONTAINER" "$DB" <<'PY' | docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 -c \
  "\\copy public.petpooja_menu_3_dec (item_id,category_name,item_name,online_name,short_code,item_base_price,container_charge,dietary,item_rank) FROM STDIN WITH (FORMAT csv, HEADER true, NULL '')"
import csv
import subprocess
import sys

path, container, db = sys.argv[1:4]

lookup_sql = """
COPY (
  SELECT trim(short_code), item_id::text
  FROM petpooja_basemenu
  WHERE short_code IS NOT NULL AND trim(short_code) <> ''
) TO STDOUT WITH (FORMAT csv, HEADER false);
"""
raw = subprocess.check_output(
    ["docker", "exec", container, "psql", "-U", "poc", "-d", db, "-t", "-A", "-c", lookup_sql],
    text=True,
)
by_short: dict[str, int] = {}
for line in raw.splitlines():
    if not line.strip():
        continue
    sc, iid = line.split(",", 1)
    by_short[sc.strip()] = int(iid.strip())

PLACEHOLDER_BASE = 4423530000


def blank_to_none(v):
    if v is None:
        return None
    s = str(v).strip()
    return None if s == "" else s


def to_num(v):
    s = blank_to_none(v)
    if s is None:
        return None
    return s


out_cols = [
    "item_id", "category_name", "item_name", "online_name", "short_code",
    "item_base_price", "container_charge", "dietary", "item_rank",
]

with open(path, newline="", encoding="utf-8") as f:
    reader = csv.DictReader(f)
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(out_cols)
    placeholder_seq = 0
    for row in reader:
        if not row or all(not (row.get(k) or "").strip() for k in row):
            continue
        sc = (row.get("Short_Code") or "").strip()
        name = (row.get("Name") or "").strip()
        if not name or not sc:
            continue
        iid = by_short.get(sc)
        if iid is None:
            placeholder_seq += 1
            iid = PLACEHOLDER_BASE + placeholder_seq
        rank_raw = blank_to_none(row.get("Rank"))
        rank = int(rank_raw) if rank_raw is not None else None
        category = blank_to_none(row.get("Category")) or blank_to_none(row.get("Parent_Category"))
        w.writerow([
            iid,
            category,
            name,
            blank_to_none(row.get("Online_Name")),
            sc,
            to_num(row.get("Price")),
            to_num(row.get("Packing_Charges")),
            blank_to_none(row.get("Attributes")),
            rank,
        ])
PY

COUNT="$(docker exec "$CONTAINER" psql -U poc -d "$DB" -t -A \
  -c "SELECT COUNT(*) FROM public.petpooja_menu_3_dec;")"
MAPPED="$(docker exec "$CONTAINER" psql -U poc -d "$DB" -t -A \
  -c "SELECT COUNT(*) FROM public.petpooja_menu_3_dec WHERE item_id < 4423530000;")"
echo "Done. petpooja_menu_3_dec rows: $COUNT (${MAPPED} with real PetPooja item_id)"