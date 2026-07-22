"""Tkinter settings window for SuperGrok for Zed (Windows)."""

from __future__ import annotations

import threading
import tkinter as tk
from tkinter import messagebox, ttk
from typing import TYPE_CHECKING

from app.models import AuthMode
from app.oauth_client import OAuthError, sign_in

if TYPE_CHECKING:
    from app.service_store import ServiceStore


class SettingsWindow:
    def __init__(self, store: ServiceStore, *, master: tk.Misc | None = None) -> None:
        self.store = store
        self.root = tk.Toplevel(master) if master is not None else tk.Tk()
        self.root.title("SuperGrok for Zed — Settings")
        self.root.geometry("520x460")
        self.root.minsize(480, 400)

        notebook = ttk.Notebook(self.root)
        notebook.pack(fill=tk.BOTH, expand=True, padx=8, pady=8)

        self.account = ttk.Frame(notebook, padding=12)
        self.general = ttk.Frame(notebook, padding=12)
        self.models = ttk.Frame(notebook, padding=12)
        self.advanced = ttk.Frame(notebook, padding=12)
        self.about = ttk.Frame(notebook, padding=12)

        notebook.add(self.account, text="Account")
        notebook.add(self.general, text="General")
        notebook.add(self.models, text="Models")
        notebook.add(self.advanced, text="Advanced")
        notebook.add(self.about, text="About")

        self._build_account()
        self._build_general()
        self._build_models()
        self._build_advanced()
        self._build_about()
        self.refresh()

    def _build_account(self) -> None:
        f = self.account
        ttk.Label(f, text="Authentication mode").grid(row=0, column=0, sticky="w")
        self.auth_mode = tk.StringVar(value=AuthMode.API_KEY.value)
        modes = ttk.Frame(f)
        modes.grid(row=1, column=0, columnspan=2, sticky="w", pady=(4, 12))
        ttk.Radiobutton(
            modes,
            text="API key (pay-per-token)",
            value=AuthMode.API_KEY.value,
            variable=self.auth_mode,
            command=self._on_auth_mode,
        ).pack(anchor="w")
        ttk.Radiobutton(
            modes,
            text="Subscription (OAuth)",
            value=AuthMode.OAUTH.value,
            variable=self.auth_mode,
            command=self._on_auth_mode,
        ).pack(anchor="w")

        ttk.Label(f, text="xAI API key").grid(row=2, column=0, sticky="w")
        self.api_key_var = tk.StringVar()
        self.api_key_entry = ttk.Entry(f, textvariable=self.api_key_var, show="•", width=48)
        self.api_key_entry.grid(row=3, column=0, columnspan=2, sticky="ew", pady=(4, 8))

        btns = ttk.Frame(f)
        btns.grid(row=4, column=0, columnspan=2, sticky="w")
        ttk.Button(btns, text="Save API key", command=self._save_api_key).pack(
            side=tk.LEFT, padx=(0, 8)
        )
        ttk.Button(btns, text="Clear API key", command=self._clear_api_key).pack(side=tk.LEFT)

        ttk.Separator(f).grid(row=5, column=0, columnspan=2, sticky="ew", pady=16)
        self.oauth_status = ttk.Label(f, text="Not signed in")
        self.oauth_status.grid(row=6, column=0, columnspan=2, sticky="w")
        oauth_btns = ttk.Frame(f)
        oauth_btns.grid(row=7, column=0, columnspan=2, sticky="w", pady=(8, 0))
        ttk.Button(oauth_btns, text="Sign in with xAI…", command=self._sign_in).pack(
            side=tk.LEFT, padx=(0, 8)
        )
        ttk.Button(oauth_btns, text="Sign out", command=self._sign_out).pack(side=tk.LEFT)
        f.columnconfigure(0, weight=1)

    def _build_general(self) -> None:
        f = self.general
        ttk.Label(f, text="Host (locked to loopback)").grid(row=0, column=0, sticky="w")
        self.host_var = tk.StringVar(value="127.0.0.1")
        host_entry = ttk.Entry(f, textvariable=self.host_var, state="disabled", width=24)
        host_entry.grid(row=0, column=1, sticky="w", padx=8, pady=4)

        ttk.Label(f, text="Port").grid(row=1, column=0, sticky="w")
        self.port_var = tk.StringVar(value="8787")
        ttk.Entry(f, textvariable=self.port_var, width=12).grid(
            row=1, column=1, sticky="w", padx=8, pady=4
        )

        ttk.Button(f, text="Save", command=self._save_general).grid(
            row=2, column=0, sticky="w", pady=12
        )

    def _build_models(self) -> None:
        f = self.models
        ttk.Label(f, text="Default model").grid(row=0, column=0, sticky="w")
        self.default_model_var = tk.StringVar()
        ttk.Entry(f, textvariable=self.default_model_var, width=36).grid(
            row=0, column=1, sticky="w", padx=8, pady=4
        )
        ttk.Label(f, text="Aliases (name = upstream)").grid(
            row=1, column=0, columnspan=2, sticky="w", pady=(12, 4)
        )
        self.aliases_text = tk.Text(f, height=10, width=50)
        self.aliases_text.grid(row=2, column=0, columnspan=2, sticky="nsew")
        ttk.Button(f, text="Save", command=self._save_models).grid(
            row=3, column=0, sticky="w", pady=12
        )
        f.rowconfigure(2, weight=1)
        f.columnconfigure(1, weight=1)

    def _build_advanced(self) -> None:
        f = self.advanced
        self.upstream_var = tk.StringVar()
        self.req_timeout_var = tk.StringVar()
        self.conn_timeout_var = tk.StringVar()
        self.retries_var = tk.StringVar()
        self.log_level_var = tk.StringVar()
        self.log_prompts_var = tk.BooleanVar()

        rows = [
            ("Upstream URL", self.upstream_var),
            ("Request timeout (s)", self.req_timeout_var),
            ("Connect timeout (s)", self.conn_timeout_var),
            ("Max retries", self.retries_var),
            ("Log level", self.log_level_var),
        ]
        for i, (label, var) in enumerate(rows):
            ttk.Label(f, text=label).grid(row=i, column=0, sticky="w")
            ttk.Entry(f, textvariable=var, width=40).grid(
                row=i, column=1, sticky="w", padx=8, pady=4
            )
        ttk.Checkbutton(f, text="Log prompts", variable=self.log_prompts_var).grid(
            row=len(rows), column=0, columnspan=2, sticky="w", pady=8
        )
        ttk.Button(f, text="Save", command=self._save_advanced).grid(
            row=len(rows) + 1, column=0, sticky="w"
        )
        ttk.Button(f, text="Reveal config folder", command=self._reveal_config).grid(
            row=len(rows) + 2, column=0, sticky="w", pady=(12, 0)
        )
        ttk.Button(f, text="Reveal logs folder", command=self._reveal_logs).grid(
            row=len(rows) + 3, column=0, sticky="w", pady=4
        )

    def _build_about(self) -> None:
        from app import __version__ as app_version

        f = self.about
        ttk.Label(f, text="SuperGrok for Zed", font=("", 14, "bold")).pack(anchor="w")
        ttk.Label(f, text=f"Version {app_version}").pack(anchor="w", pady=(2, 0))
        ttk.Label(f, text="Windows tray app for the local xAI / SuperGrok connector.").pack(
            anchor="w", pady=(4, 12)
        )
        ttk.Label(f, text="Author: Andy Dennis").pack(anchor="w")
        ttk.Label(f, text="License: MIT").pack(anchor="w")

    def refresh(self) -> None:
        self.store.reload_from_disk()
        cfg = self.store.config
        self.auth_mode.set(cfg.auth_mode.value)
        key = self.store.credentials.load_api_key()
        self.api_key_var.set(key or "")
        self.oauth_status.configure(
            text="Signed in" if self.store.has_oauth_session else "Not signed in"
        )
        self.host_var.set("127.0.0.1")
        self.port_var.set(str(cfg.port))
        self.default_model_var.set(cfg.default_model)
        self.aliases_text.delete("1.0", tk.END)
        self.aliases_text.insert(
            tk.END, "\n".join(f"{k} = {v}" for k, v in sorted(cfg.aliases.items()))
        )
        self.upstream_var.set(cfg.upstream)
        self.req_timeout_var.set(str(cfg.request_timeout_s))
        self.conn_timeout_var.set(str(cfg.connect_timeout_s))
        self.retries_var.set(str(cfg.max_retries))
        self.log_level_var.set(cfg.log_level)
        self.log_prompts_var.set(cfg.log_prompts)

    def _on_auth_mode(self) -> None:
        mode = AuthMode(self.auth_mode.get())
        self.store.set_auth_mode(mode, restart_if_running=True)
        self.refresh()

    def _save_api_key(self) -> None:
        key = self.api_key_var.get().strip()
        if not key:
            messagebox.showerror("API key", "Enter an API key first.", parent=self.root)
            return
        self.store.credentials.save_api_key(key)
        if self.store.config.auth_mode is not AuthMode.API_KEY:
            self.store.set_auth_mode(AuthMode.API_KEY, restart_if_running=False)
        self.store.rewrite_env_from_credentials()
        if self.store.wants_running:
            self.store.stop()
            self.store.start()
        messagebox.showinfo("API key", "API key saved.", parent=self.root)
        self.refresh()

    def _clear_api_key(self) -> None:
        self.store.credentials.delete_api_key()
        self.store.rewrite_env_from_credentials()
        self.api_key_var.set("")
        self.refresh()

    def _sign_in(self) -> None:
        self.oauth_status.configure(text="Waiting for browser sign-in…")

        def worker() -> None:
            try:
                tokens = sign_in()
                self.store.credentials.save_oauth_tokens(tokens)
                self.store.set_auth_mode(AuthMode.OAUTH, restart_if_running=False)
                self.store.rewrite_env_from_credentials()
                if self.store.wants_running:
                    self.store.stop()
                    self.store.start()
                self.root.after(0, lambda: self._sign_in_done(None))
            except OAuthError as exc:
                self.root.after(0, lambda: self._sign_in_done(str(exc)))
            except Exception as exc:  # noqa: BLE001
                self.root.after(0, lambda: self._sign_in_done(str(exc)))

        threading.Thread(target=worker, daemon=True).start()

    def _sign_in_done(self, error: str | None) -> None:
        if error:
            messagebox.showerror("Sign in", error, parent=self.root)
        else:
            messagebox.showinfo("Sign in", "Signed in with xAI.", parent=self.root)
        self.refresh()

    def _sign_out(self) -> None:
        self.store.credentials.delete_oauth_tokens()
        self.store.rewrite_env_from_credentials()
        self.refresh()

    def _save_general(self) -> None:
        try:
            port = int(self.port_var.get().strip())
        except ValueError:
            messagebox.showerror("Port", "Port must be an integer.", parent=self.root)
            return
        cfg = self.store.config
        cfg.port = port
        cfg.host = "127.0.0.1"
        self.store.save_config(cfg)
        if self.store.wants_running:
            self.store.stop()
            self.store.start()
        messagebox.showinfo("General", "Saved.", parent=self.root)

    def _save_models(self) -> None:
        cfg = self.store.config
        cfg.default_model = self.default_model_var.get().strip() or cfg.default_model
        aliases: dict[str, str] = {}
        for line in self.aliases_text.get("1.0", tk.END).splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            aliases[k.strip()] = v.strip().strip('"')
        if aliases:
            cfg.aliases = aliases
        self.store.save_config(cfg)
        messagebox.showinfo("Models", "Saved.", parent=self.root)

    def _save_advanced(self) -> None:
        cfg = self.store.config
        cfg.upstream = self.upstream_var.get().strip() or cfg.upstream
        try:
            cfg.request_timeout_s = float(self.req_timeout_var.get())
            cfg.connect_timeout_s = float(self.conn_timeout_var.get())
            cfg.max_retries = int(self.retries_var.get())
        except ValueError:
            messagebox.showerror("Advanced", "Invalid timeout/retry values.", parent=self.root)
            return
        cfg.log_level = self.log_level_var.get().strip() or "info"
        cfg.log_prompts = bool(self.log_prompts_var.get())
        self.store.save_config(cfg)
        if self.store.wants_running:
            self.store.stop()
            self.store.start()
        messagebox.showinfo("Advanced", "Saved.", parent=self.root)

    def _reveal_config(self) -> None:
        from app.models import config_dir
        from app.tray_app import reveal_path

        path = config_dir()
        path.mkdir(parents=True, exist_ok=True)
        reveal_path(path)

    def _reveal_logs(self) -> None:
        from app.models import logs_dir
        from app.tray_app import reveal_path

        path = logs_dir()
        path.mkdir(parents=True, exist_ok=True)
        reveal_path(path)

    def show(self) -> None:
        self.root.deiconify()
        self.root.lift()
        self.root.focus_force()
