#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/.env.local"
DEST="$ROOT/.env"
if [[ ! -f "$SRC" ]]; then
  echo "Missing $SRC — copy from .env.local.example and edit." >&2
  exit 1
fi
cp "$SRC" "$DEST"
echo "Profile: local (.env ← .env.local)"
echo "Restart stack: docker compose down && docker compose up -d"