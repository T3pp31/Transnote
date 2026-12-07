#!/usr/bin/env bash
# Run the shared pre-deploy validation for the static site.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 scripts/generate-site-config.py --check
cd site
node app.test.js
