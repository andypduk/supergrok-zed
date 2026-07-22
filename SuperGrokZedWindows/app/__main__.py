from __future__ import annotations

import sys
from pathlib import Path

# Allow `python -m app` from SuperGrokZedWindows/ and editable installs.
_ROOT = Path(__file__).resolve().parents[1]
_REPO = _ROOT.parent
_SRC = _REPO / "src"
if _SRC.is_dir() and str(_SRC) not in sys.path:
    sys.path.insert(0, str(_SRC))
if str(_ROOT) not in sys.path:
    sys.path.insert(0, str(_ROOT))

from app.tray_app import run_tray_app  # noqa: E402


def main() -> None:
    run_tray_app()


if __name__ == "__main__":
    main()
