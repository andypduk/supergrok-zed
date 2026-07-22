"""System tray entrypoint for SuperGrok for Zed on Windows."""

from __future__ import annotations

import os
import subprocess
import sys
import threading
import tkinter as tk
import webbrowser
from pathlib import Path

from app.icons import make_tray_icon
from app.service_store import ServiceStatus, ServiceStore
from app.settings_window import SettingsWindow


def reveal_path(path: Path) -> None:
    path = path.resolve()
    if sys.platform == "win32":
        if path.is_file():
            subprocess.run(["explorer", "/select,", str(path)], check=False)
        else:
            subprocess.run(["explorer", str(path)], check=False)
    elif sys.platform == "darwin":
        subprocess.run(["open", str(path)], check=False)
    else:
        subprocess.run(["xdg-open", str(path)], check=False)


def copy_text(text: str) -> None:
    try:
        root = tk.Tk()
        root.withdraw()
        root.clipboard_clear()
        root.clipboard_append(text)
        root.update()
        root.destroy()
    except Exception:
        pass


class TrayApplication:
    def __init__(self) -> None:
        self.store = ServiceStore()
        self._settings: SettingsWindow | None = None
        self._icon = None
        self._tk: tk.Tk | None = None

    def run(self) -> None:
        try:
            import pystray
            from pystray import MenuItem as Item
        except ImportError as exc:
            raise SystemExit(
                "pystray is required for the tray app. "
                "Install with: pip install -e \".[tray]\" from SuperGrokZedWindows/"
            ) from exc

        self._tk = tk.Tk()
        self._tk.withdraw()
        self.store.begin_lifecycle()
        self.store.add_listener(self._on_store_changed)

        menu = pystray.Menu(
            Item(lambda item: f"Status: {self.store.status.title}", None, enabled=False),
            Item(
                lambda item: "Stop" if self._can_stop() else "Start",
                self._toggle_start_stop,
                default=True,
            ),
            Item("Settings…", self._open_settings),
            pystray.Menu.SEPARATOR,
            Item("Open xAI Console", lambda: webbrowser.open("https://console.x.ai")),
            Item(
                "Open GitHub",
                lambda: webbrowser.open("https://github.com/andypduk/supergrok-zed"),
            ),
            Item("Copy base URL", lambda: copy_text(self.store.base_url)),
            Item("Copy Zed settings snippet", lambda: copy_text(self.store.zed_snippet)),
            pystray.Menu.SEPARATOR,
            Item("Quit SuperGrok for Zed", self._quit),
        )

        image = make_tray_icon(connected=False) or self._fallback_image()
        self._icon = pystray.Icon("SuperGrokZed", image, "SuperGrok for Zed", menu)

        # Run tk mainloop in background so Settings windows work under pystray.
        threading.Thread(target=self._tk.mainloop, daemon=True).start()
        self._icon.run()

    def _fallback_image(self):
        # 1x1 placeholder if Pillow missing — pystray may still accept it on some platforms.
        try:
            from PIL import Image

            return Image.new("RGB", (16, 16), color=(40, 40, 40))
        except ImportError:
            return None

    def _can_stop(self) -> bool:
        return self.store.status.is_connected or self.store.status is ServiceStatus.STARTING

    def _toggle_start_stop(self, icon=None, item=None) -> None:
        def worker() -> None:
            if self._can_stop():
                self.store.stop()
            else:
                self.store.start()
            self._refresh_icon()

        threading.Thread(target=worker, daemon=True).start()

    def _open_settings(self, icon=None, item=None) -> None:
        def open_ui() -> None:
            if self._settings is None:
                self._settings = SettingsWindow(self.store, master=self._tk)
            else:
                self._settings.refresh()
            self._settings.show()

        if self._tk is not None:
            self._tk.after(0, open_ui)

    def _quit(self, icon=None, item=None) -> None:
        # Quitting the tray does not stop the connector (LaunchAgent / Task parity).
        self.store.shutdown_lifecycle()
        if self._icon is not None:
            self._icon.stop()
        if self._tk is not None:
            try:
                self._tk.quit()
            except Exception:
                pass

    def _on_store_changed(self) -> None:
        self._refresh_icon()

    def _refresh_icon(self) -> None:
        if self._icon is None:
            return
        connected = self.store.status.is_connected
        error = self.store.status is ServiceStatus.ERROR
        image = make_tray_icon(connected=connected, error=error)
        if image is not None:
            self._icon.icon = image
        self._icon.title = f"SuperGrok for Zed — {self.store.status.title}"


def run_tray_app() -> None:
    from app.runtime_paths import find_connector_root

    # Prefer bundled connector Scripts/ on PATH when present.
    resources = find_connector_root()
    if resources is not None:
        scripts = resources / "Scripts"
        if scripts.is_dir():
            os.environ["PATH"] = str(scripts) + os.pathsep + os.environ.get("PATH", "")
    TrayApplication().run()
