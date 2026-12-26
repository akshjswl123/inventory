#!/usr/bin/env bash
# Load data/ratePer.csv → initail_raw_materail_cost_billno_reciepe
# TEMPORARY costing lookup (dish_cost_cases fallback). Not live raw_materials_cost.
# Usage: ./scripts/initail_raw_materail_cost_billno_reciepe_import.sh [csv_path] [database]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CSV="${1:-$ROOT/data/ratePer.csv}"
DB="${2:-poc}"
CONTAINER="${POC_DB_CONTAINER:-poc_db}"

if [[ ! -f "$CSV" ]]; then
  echo "CSV not found: $CSV" >&2
  exit 1
fi

echo "Ensuring initail_raw_materail_cost_billno_reciepe table ..."
docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 \
  < "$ROOT/scripts/initail_raw_materail_cost_billno_reciepe.sql"

echo "Truncating and importing $CSV ..."
docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 \
  -c "TRUNCATE public.initail_raw_materail_cost_billno_reciepe;"

COPY_COLS='source_row_id,"pgNo",item_names,rateperkg,rateperlitre,rateperpiece,based_on_billno'

python3 - "$CSV" <<'PY' | docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 -c \
  "\\copy public.initail_raw_materail_cost_billno_reciepe (${COPY_COLS}) FROM STDIN WITH (FORMAT csv, HEADER true, NULL '')"
import csv
import sys

path = sys.argv[1]
OUT = [
    "source_row_id",
    "pgNo",
    "item_names",
    "rateperkg",
    "rateperlitre",
    "rateperpiece",
    "based_on_billno",
]


def blank_to_none(v):
    if v is None:
        return None
    s = str(v).strip()
    if s == "" or s.upper() == "NULL":
        return None
    return s


def pg_array_literal(raw):
    """Keep PostgreSQL array text for COPY (e.g. {\"AMUL CREAM\"})."""
    s = blank_to_none(raw)
    if s is None:
        return ""
    return s


with open(path, newline="", encoding="utf-8-sig") as f:
    reader = csv.DictReader(f)
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(OUT)
    for row in reader:
        sid = blank_to_none(row.get("id"))
        pgno = blank_to_none(row.get("pgNo"))
        if sid is None or pgno is None:
            continue
        w.writerow(
            [
                sid,
                pgno,
                pg_array_literal(row.get("item_names")),
                blank_to_none(row.get("rateperkg")),
                blank_to_none(row.get("rateperlitre")),
                blank_to_none(row.get("rateperpiece")),
                blank_to_none(row.get("based_on_billno")) or "recipe",
            ]
        )
PY

echo "Done. Row count:"
docker exec -i "$CONTAINER" psql -U poc -d "$DB" -t -c \
  "SELECT count(*) FROM public.initail_raw_materail_cost_billno_reciepe;"