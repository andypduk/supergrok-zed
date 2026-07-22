# -*- mode: python ; coding: utf-8 -*-
"""PyInstaller spec for SuperGrok for Zed (Windows tray app).

Build on Windows only:
  powershell -ExecutionPolicy Bypass -File scripts/build-exe.ps1

Produces an onedir layout:
  dist/SuperGrok for Zed/SuperGrok for Zed.exe
  dist/SuperGrok for Zed/Resources/connector/   (copied by build-exe.ps1)
"""

from __future__ import annotations

import sys
from pathlib import Path

from PyInstaller.utils.hooks import collect_submodules

SPECDIR = Path(SPECPATH)  # noqa: F821 — injected by PyInstaller
ROOT = SPECDIR
REPO = ROOT.parent
SRC = REPO / "src"

block_cipher = None

hiddenimports = [
    "keyring.backends.Windows",
    "keyring.backends.null",
    "keyring.backends.chainer",
    "pystray._win32",
    "PIL",
    "PIL.Image",
    "PIL.ImageDraw",
    "supergrok_zed",
    "supergrok_zed.paths",
    "supergrok_zed.envfile",
    "supergrok_zed.windows_task",
    "app",
    "app.__main__",
    "app.tray_app",
    "app.settings_window",
    "app.service_store",
    "app.service_controller",
    "app.oauth_client",
    "app.credential_store",
    "app.config_store",
    "app.health_client",
    "app.icons",
    "app.models",
    "app.runtime_paths",
]
hiddenimports += collect_submodules("keyring.backends")

a = Analysis(  # noqa: F821
    [str(ROOT / "app" / "__main__.py")],
    pathex=[str(ROOT), str(SRC)],
    binaries=[],
    datas=[],
    hiddenimports=hiddenimports,
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=[
        # Connector server runs from Resources/connector — keep the tray exe lean.
        "uvicorn",
        "fastapi",
        "starlette",
        "httpx",
        "uvloop",
        "watchfiles",
        "websockets",
        "pytest",
        "respx",
    ],
    win_no_prefer_redirects=False,
    win_private_assemblies=False,
    cipher=block_cipher,
    noarchive=False,
)

pyz = PYZ(a.pure, a.zipped_data, cipher=block_cipher)  # noqa: F821

exe = EXE(  # noqa: F821
    pyz,
    a.scripts,
    [],
    exclude_binaries=True,
    name="SuperGrok for Zed",
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=False,
    console=False,  # windowed — tray / tkinter only
    disable_windowed_traceback=False,
    argv_emulation=False,
    target_arch=None,
    codesign_identity=None,
    entitlements_file=None,
    icon=str(ROOT / "assets" / "app.ico") if (ROOT / "assets" / "app.ico").is_file() else None,
)

coll = COLLECT(  # noqa: F821
    exe,
    a.binaries,
    a.zipfiles,
    a.datas,
    strip=False,
    upx=False,
    upx_exclude=[],
    name="SuperGrok for Zed",
)
