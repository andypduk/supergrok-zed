# Dev runner for the Windows tray app.
# Usage: powershell -ExecutionPolicy Bypass -File scripts/run-dev.ps1

$ErrorActionPreference = "Stop"
$Root = Resolve-Path (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "..")
Set-Location $Root

if (-not (Test-Path ".venv")) {
    uv venv .venv
}
$Py = Join-Path $Root ".venv\Scripts\python.exe"
uv pip install --python $Py -e ".[dev]"
& $Py -m app
