# Bundle a relocatable Windows Python connector into SuperGrokZedWindows/Resources/connector
#
# Layout:
#   python/                 standalone uv-managed CPython
#   Scripts/python.exe      venv interpreter
#   Lib/site-packages/      installed packages
#
# Run from repo root or SuperGrokZedWindows:
#   powershell -ExecutionPolicy Bypass -File SuperGrokZedWindows/scripts/bundle-connector.ps1

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$WinAppRoot = Resolve-Path (Join-Path $ScriptDir "..")
$RepoRoot = Resolve-Path (Join-Path $WinAppRoot "..")
$Out = Join-Path $WinAppRoot "Resources\connector"

if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
    Write-Error "uv is required (https://github.com/astral-sh/uv)"
}

$Stage = Join-Path $env:TEMP ("supergrok-bundle-" + [guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $Stage | Out-Null

try {
    Write-Host "Installing standalone CPython 3.12 into staging…"
    $env:UV_PYTHON_INSTALL_DIR = Join-Path $Stage "pyinstall"
    uv python install 3.12

    $PyFind = & uv python find 3.12
    $PyReal = (Resolve-Path $PyFind).Path
    $PyHome = Split-Path (Split-Path $PyReal -Parent) -Parent

    Write-Host "Assembling relocatable connector at $Out…"
    if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
    New-Item -ItemType Directory -Path $Out | Out-Null

    Copy-Item -Recurse $PyHome (Join-Path $Out "python")
    $BundlePy = Join-Path $Out "python\python.exe"
    if (-not (Test-Path $BundlePy)) {
        # uv standalone layout may use python/python.exe or python/bin/python.exe variants
        $alt = Get-ChildItem -Path (Join-Path $Out "python") -Recurse -Filter python.exe | Select-Object -First 1
        if (-not $alt) { throw "python.exe not found under bundled python/" }
        $BundlePy = $alt.FullName
    }

    uv venv $Out --python $BundlePy --relocatable --allow-existing

    $VenvPy = Join-Path $Out "Scripts\python.exe"
    if (-not (Test-Path $VenvPy)) { throw "venv python missing at $VenvPy" }

    uv pip install --python $VenvPy --link-mode=copy $RepoRoot

    Write-Host "Bundled connector at $Out"
    & $VenvPy -c "import supergrok_zed; print('supergrok_zed', supergrok_zed.__version__)"
}
finally {
    Remove-Item -Recurse -Force $Stage -ErrorAction SilentlyContinue
}
