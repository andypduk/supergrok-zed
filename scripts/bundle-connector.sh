#!/usr/bin/env bash
# Bundle a relocatable Python connector into SuperGrokZedApp Resources.
#
# Layout under Resources/connector:
#   python/          standalone uv-managed CPython (copied into the tree)
#   bin/python3      relative symlink → ../python/bin/python3.12
#   lib/             site-packages (uv pip --link-mode=copy)
#   pyvenv.cfg
#
# Launch prefers: bin/python3 -m supergrok_zed serve (no shebang scripts).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${ROOT}/SuperGrokZedApp/SuperGrokZedApp/Resources/connector"

if ! command -v uv >/dev/null; then
  echo "uv is required (https://github.com/astral-sh/uv)" >&2
  exit 1
fi

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/supergrok-bundle.XXXXXX")"
cleanup() { rm -rf "$STAGE"; }
trap cleanup EXIT

echo "Installing standalone CPython 3.12 into staging…"
export UV_PYTHON_INSTALL_DIR="${STAGE}/pyinstall"
uv python install 3.12

PY_FIND="$(UV_PYTHON_INSTALL_DIR="${STAGE}/pyinstall" uv python find 3.12)"
# Resolve versioned install dir (uv also creates an absolute-path symlink alias).
PY_REAL="$(python3 -c "import os; print(os.path.realpath('${PY_FIND}'))")"
PY_HOME="$(dirname "$(dirname "$PY_REAL")")"
test -x "${PY_HOME}/bin/python3.12"

echo "Assembling relocatable connector at ${OUT}…"
rm -rf "$OUT"
mkdir -p "$OUT"

# Standalone interpreter lives inside the connector tree so the .app is self-contained
# relative to machine-global uv caches.
cp -R "$PY_HOME" "${OUT}/python"
BUNDLE_PY="${OUT}/python/bin/python3.12"
test -x "$BUNDLE_PY"

# Venv at OUT root (bin/, lib/, pyvenv.cfg) using the in-tree interpreter.
uv venv "$OUT" --python "$BUNDLE_PY" --relocatable --allow-existing

# Force relative symlinks so copying the tree into the .app keeps working.
ln -sfn ../python/bin/python3.12 "${OUT}/bin/python"
ln -sfn python "${OUT}/bin/python3"
ln -sfn python "${OUT}/bin/python3.12"

# home= is absolute and becomes stale after relocate; invoking via bin/python3
# (relative → in-tree CPython) still works. Mark relocatable for clarity.
{
  echo "home = ${OUT}/python/bin"
  echo "implementation = CPython"
  echo "uv = $(uv --version 2>/dev/null | awk '{print $2}' || echo unknown)"
  echo "version_info = 3.12"
  echo "include-system-site-packages = false"
  echo "relocatable = true"
} > "${OUT}/pyvenv.cfg"

# Copy packages (no hardlinks into the global uv cache).
uv pip install --python "${OUT}/bin/python" --link-mode=copy "$ROOT"

# Prefer module invocation at runtime; keep entrypoint for debugging only.
test -x "${OUT}/bin/python3"
test -e "${OUT}/lib" || test -d "${OUT}/lib"

echo "Bundled connector at $OUT"
"${OUT}/bin/python" -c "import supergrok_zed; print('supergrok_zed', supergrok_zed.__version__)"
echo "Interpreter: $(readlink "${OUT}/bin/python") (relative to bin/)"
