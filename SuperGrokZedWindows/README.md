# SuperGrok Zed — Windows connector bundle helpers (legacy UI)

> **Prefer the .NET app:** [`../SuperGrokZed.Windows/`](../SuperGrokZed.Windows/)  
> The Python/pystray tray UI here had broken Settings on Windows (tkinter + tray threading). It remains only because `scripts/bundle-connector.ps1` is reused by the .NET installer to embed the Python connector.

## Bundle the connector

```powershell
powershell -ExecutionPolicy Bypass -File scripts/bundle-connector.ps1
# → Resources/connector/
```

Used by `SuperGrokZed.Windows/scripts/build-installer.ps1`.
