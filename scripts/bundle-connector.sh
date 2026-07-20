#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${ROOT}/SuperGrokZedApp/SuperGrokZedApp/Resources/connector"
mkdir -p "$(dirname "$OUT")"

# Strategy: create a venv in OUT using system/uv python, install local package editable or wheel.
if ! command -v uv >/dev/null; then
  echo "uv is required (https://github.com/astral-sh/uv)" >&2
  exit 1
fi

rm -rf "$OUT"
uv venv "$OUT" --python 3.12 || uv venv "$OUT"
# shellcheck disable=SC1091
source "$OUT/bin/activate"
uv pip install "$ROOT"
# Ensure entrypoint exists
test -x "$OUT/bin/supergrok-zed" || test -x "$OUT/bin/python3"
echo "Bundled connector at $OUT"
"$OUT/bin/python" -c "import supergrok_zed; print(supergrok_zed.__version__)"
