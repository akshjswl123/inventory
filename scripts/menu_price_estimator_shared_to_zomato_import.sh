#!/usr/bin/env bash
# Load Menu Price Estimator (Shared to Zomato) CSV into menu_price_estimator_shared_to_zomato.
# Usage: ./scripts/menu_price_estimator_shared_to_zomato_import.sh [csv_path] [database]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CSV="${1:-$ROOT/data/MenuPriceEstimatorCopy of DishCostBasePrice  BY AKASH_SharedToZomato.csv}"
DB="${2:-poc}"
CONTAINER="${POC_DB_CONTAINER:-poc_db}"

if [[ ! -f "$CSV" ]]; then
  echo "CSV not found: $CSV" >&2
  exit 1
fi

echo "Ensuring menu_price_estimator_shared_to_zomato table ..."
docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 \
  < "$ROOT/scripts/menu_price_estimator_shared_to_zomato.sql"

echo "Truncating menu_price_estimator_shared_to_zomato and importing $CSV ..."
docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 \
  -c "TRUNCATE public.menu_price_estimator_shared_to_zomato;"

COPY_COLS="petpooja_item_id,dish_code,item_name,cost,labour,packaging,commission_pct,margin_pct,gst_pct,dine_service_charge_pct,formulated_price,zoma_current_menu_price_calc,actual_margin_pct,margin_amount,zoma_current_menu_price_listed,existing_recd_1,to_be_sent,existing_recd_2,item_name_dup,sheet_col_u"

python3 - "$CSV" <<'PY' | docker exec -i "$CONTAINER" psql -U poc -d "$DB" -v ON_ERROR_STOP=1 -c \
  "\\copy public.menu_price_estimator_shared_to_zomato (${COPY_COLS}) FROM STDIN WITH (FORMAT csv, HEADER true, NULL '')"
import csv
import sys

path = sys.argv[1]

# Sheet columns B..U (index 1..20); A is blank.
OUT = [
    "petpooja_item_id",
    "dish_code",
    "item_name",
    "cost",
    "labour",
    "packaging",
    "commission_pct",
    "margin_pct",
    "gst_pct",
    "dine_service_charge_pct",
    "formulated_price",
    "zoma_current_menu_price_calc",
    "actual_margin_pct",
    "margin_amount",
    "zoma_current_menu_price_listed",
    "existing_recd_1",
    "to_be_sent",
    "existing_recd_2",
    "item_name_dup",
    "sheet_col_u",
]


def blank_to_none(v):
    if v is None:
        return None
    s = str(v).strip()
    if s == "" or s.upper() == "NULL":
        return None
    return s


def norm_dish_code(v):
    s = blank_to_none(v)
    if s is None:
        return None
    if s.upper() == "NULL":
        return None
    return s


with open(path, newline="", encoding="utf-8") as f:
    reader = csv.reader(f)
    header = next(reader)
    w = csv.writer(sys.stdout, lineterminator="\n")
    w.writerow(OUT)
    for row in reader:
        if not row or not any((c or "").strip() for c in row):
            continue
        # Pad short rows
        while len(row) < 21:
            row.append("")
        # Skip column A (index 0); use indices 1..20
        dish_code = norm_dish_code(row[1])
        petpooja = blank_to_none(row[2])
        if petpooja is None:
            continue
        w.writerow(
            [
                petpooja,
                dish_code if dish_code is not None else "",
                blank_to_none(row[3]) or "",
                blank_to_none(row[4]),
                blank_to_none(row[5]),
                blank_to_none(row[6]),
                blank_to_none(row[7]),
                blank_to_none(row[8]),
                blank_to_none(row[9]),
                blank_to_none(row[10]),
                blank_to_none(row[11]),
                blank_to_none(row[12]),
                blank_to_none(row[13]),
                blank_to_none(row[14]),
                blank_to_none(row[15]),
                blank_to_none(row[16]),
                blank_to_none(row[17]),
                blank_to_none(row[18]),
                blank_to_none(row[19]),
                blank_to_none(row[20]),
            ]
        )
PY

echo "Done. Row count:"
docker exec -i "$CONTAINER" psql -U poc -d "$DB" -t -c \
  "SELECT count(*) FROM public.menu_price_estimator_shared_to_zomato;"