# Build a Windows onedir executable for SuperGrok for Zed.
#
# Prerequisites: Windows 10/11, uv
# Usage (from SuperGrokZedWindows or repo):
#   powershell -ExecutionPolicy Bypass -File SuperGrokZedWindows/scripts/build-exe.ps1
#
# Output:
#   SuperGrokZedWindows/dist/SuperGrok for Zed/SuperGrok for Zed.exe
#   SuperGrokZedWindows/dist/SuperGrok for Zed/Resources/connector/

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$WinAppRoot = Resolve-Path (Join-Path $ScriptDir "..")
Set-Location $WinAppRoot

Write-Host "==> Bundling Python connector…"
& powershell -ExecutionPolicy Bypass -File (Join-Path $ScriptDir "bundle-connector.ps1")

Write-Host "==> Installing build dependencies…"
if (-not (Test-Path ".venv")) {
    uv venv .venv
}
$Py = Join-Path $WinAppRoot ".venv\Scripts\python.exe"
uv pip install --python $Py -e ".[build]"

Write-Host "==> Running PyInstaller…"
$Dist = Join-Path $WinAppRoot "dist"
$Build = Join-Path $WinAppRoot "build"
if (Test-Path $Dist) { Remove-Item -Recurse -Force $Dist }
if (Test-Path $Build) { Remove-Item -Recurse -Force $Build }

& $Py -m PyInstaller --noconfirm --clean (Join-Path $WinAppRoot "SuperGrokZed.spec")

$AppDir = Join-Path $Dist "SuperGrok for Zed"
$Exe = Join-Path $AppDir "SuperGrok for Zed.exe"
if (-not (Test-Path $Exe)) {
    throw "Expected exe not found: $Exe"
}

Write-Host "==> Copying Resources/connector next to the exe…"
$SrcConnector = Join-Path $WinAppRoot "Resources\connector"
$DstResources = Join-Path $AppDir "Resources"
$DstConnector = Join-Path $DstResources "connector"
if (-not (Test-Path $SrcConnector)) {
    throw "Missing bundled connector at $SrcConnector"
}
New-Item -ItemType Directory -Path $DstResources -Force | Out-Null
if (Test-Path $DstConnector) { Remove-Item -Recurse -Force $DstConnector }
Copy-Item -Recurse $SrcConnector $DstConnector

# Zip for easy download / release upload
$ZipPath = Join-Path $Dist "SuperGrok-for-Zed-windows-x64.zip"
if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
Compress-Archive -Path $AppDir -DestinationPath $ZipPath

Write-Host ""
Write-Host "Built:"
Write-Host "  $Exe"
Write-Host "  $ZipPath"
Write-Host ""
Write-Host "Run the exe to start the tray app. Quitting the tray does not stop the connector."
