#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/app/assets/data" "$ROOT/app/assets/pages" "$ROOT/app/assets/guide"
cp "$ROOT/public/dictionary.json" "$ROOT/app/assets/data/dictionary.json"
cp "$ROOT/public/regions.json" "$ROOT/app/assets/data/regions.json"
cp "$ROOT/public/search-text.json" "$ROOT/app/assets/data/search-text.json"
cp "$ROOT/public/pages/"*.jpg "$ROOT/app/assets/pages/"
cp "$ROOT/public/guide/"*.jpg "$ROOT/app/assets/guide/"
echo "Copied dictionary assets."