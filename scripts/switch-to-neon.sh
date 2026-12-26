#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/.env.neon"
DEST="$ROOT/.env"
if [[ ! -f "$SRC" ]]; then
  echo "Missing $SRC — copy from .env.neon.example and edit." >&2
  exit 1
fi
cp "$SRC" "$DEST"
echo "Profile: neon (.env ← .env.neon)"
echo "Restart stack: docker compose down && docker compose up -d"