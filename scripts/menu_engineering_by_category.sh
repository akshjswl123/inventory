#!/usr/bin/env bash
# Menu engineering report from item_report_lines + dish_cost (Star / Plowhorse / Puzzle / Dog).
#
# Usage:
#   ./scripts/menu_engineering_by_category.sh START_DATE END_DATE
#   ./scripts/menu_engineering_by_category.sh START_DATE END_DATE --csv data/out.csv
#
# Dates: YYYY-MM-DD (inclusive). All channels (Dine-in, Swiggy, Zomato).
#
# Examples:
#   ./scripts/menu_engineering_by_category.sh 2026-09-25 2026-12-06
#   ./scripts/menu_engineering_by_category.sh 2026-11-01 2026-11-30 --csv data/menu_engineering_nov.csv
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SQL="$ROOT/scripts/useful_queries/menu_engineering_by_category.sql"
CONTAINER="${POC_DB_CONTAINER:-poc_db}"
DB="${POC_DB:-poc}"
DB_USER="${POC_DB_USER:-poc}"

DATE_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'

usage() {
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

if [[ $# -lt 1 ]] || [[ "${1:-}" == "-h" ]] || [[ "${1:-}" == "--help" ]]; then
  usage 0
fi

if [[ $# -lt 2 ]]; then
  echo "Error: need START_DATE and END_DATE (YYYY-MM-DD)." >&2
  usage 1
fi

START="$1"
END="$2"
shift 2

if [[ ! "$START" =~ $DATE_RE ]] || [[ ! "$END" =~ $DATE_RE ]]; then
  echo "Error: dates must be YYYY-MM-DD (got start=$START end=$END)." >&2
  exit 1
fi

if [[ "$START" > "$END" ]]; then
  echo "Error: START_DATE must be on or before END_DATE." >&2
  exit 1
fi

CSV_OUT=""
if [[ $# -gt 0 ]]; then
  if [[ "$1" != "--csv" ]] || [[ $# -lt 2 ]]; then
    echo "Error: optional third form is --csv path/to/file.csv" >&2
    exit 1
  fi
  CSV_OUT="$2"
fi

if [[ ! -f "$SQL" ]]; then
  echo "SQL not found: $SQL" >&2
  exit 1
fi

PSQL=(docker exec -i "$CONTAINER" psql -U "$DB_USER" -d "$DB" -v ON_ERROR_STOP=1
  -v "start_date=$START" -v "end_date=$END")

if [[ -n "$CSV_OUT" ]]; then
  mkdir -p "$(dirname "$CSV_OUT")"
  echo "Writing $CSV_OUT (${START} … ${END}) …"
  "${PSQL[@]}" --csv -f - <"$SQL" >"$CSV_OUT"
  echo "Done ($(wc -l <"$CSV_OUT" | tr -d ' ') lines)."
else
  echo "Period ${START} … ${END}"
  "${PSQL[@]}" -f - <"$SQL"
fi