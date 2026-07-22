# Build and package SuperGrok for Zed (.NET WinForms + Inno Setup) on Windows.
#
# Prerequisites:
#   - Windows 10/11 x64
#   - .NET 8 SDK
#   - uv (for bundling the Python connector)
#   - Inno Setup 6 (iscc.exe on PATH or at the default install location)
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File SuperGrokZed.Windows\scripts\build-installer.ps1

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$WinRoot = Resolve-Path (Join-Path $ScriptDir "..")
$RepoRoot = Resolve-Path (Join-Path $WinRoot "..")
$Proj = Join-Path $WinRoot "src\SuperGrokZed.Windows\SuperGrokZed.Windows.csproj"
$PublishDir = Join-Path $WinRoot "publish"
$Artifacts = Join-Path $WinRoot "artifacts"
$ConnectorSrc = Join-Path $PublishDir "Resources\connector"

Write-Host "==> Publishing .NET tray app (win-x64, self-contained)…"
if (Test-Path $PublishDir) { Remove-Item -Recurse -Force $PublishDir }
dotnet publish $Proj `
  -c Release `
  -r win-x64 `
  --self-contained true `
  -p:PublishSingleFile=false `
  -p:IncludeNativeLibrariesForSelfExtract=true `
  -o $PublishDir

$Exe = Join-Path $PublishDir "SuperGrok for Zed.exe"
if (-not (Test-Path $Exe)) { throw "Publish failed: missing $Exe" }

Write-Host "==> Bundling Python connector into publish\Resources\connector…"
$BundleScript = Join-Path $RepoRoot "SuperGrokZedWindows\scripts\bundle-connector.ps1"
if (-not (Test-Path $BundleScript)) {
    throw "Missing connector bundle script at $BundleScript"
}

# Bundle into a staging folder under the Windows .NET tree, then copy into publish.
$StagingResources = Join-Path $WinRoot "Resources"
$env:SUPERGROK_CONNECTOR_OUT = Join-Path $StagingResources "connector"
# Use the existing Windows bundle script but redirect OUT by temporarily patching via env if supported.
# The checked-in script writes to SuperGrokZedWindows\Resources\connector — run it, then copy.
& powershell -ExecutionPolicy Bypass -File $BundleScript
$Bundled = Join-Path $RepoRoot "SuperGrokZedWindows\Resources\connector"
if (-not (Test-Path $Bundled)) { throw "Connector bundle missing at $Bundled" }

$DstResources = Join-Path $PublishDir "Resources"
New-Item -ItemType Directory -Path $DstResources -Force | Out-Null
if (Test-Path $ConnectorSrc) { Remove-Item -Recurse -Force $ConnectorSrc }
Copy-Item -Recurse $Bundled $ConnectorSrc

Write-Host "==> Compiling Inno Setup installer…"
New-Item -ItemType Directory -Path $Artifacts -Force | Out-Null
$Iss = Join-Path $WinRoot "installer\SuperGrokZed.iss"
$Iscc = $null
foreach ($candidate in @(
    "iscc",
    "${env:LocalAppData}\Programs\Inno Setup 6\ISCC.exe",
    "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
    "C:\Program Files\Inno Setup 6\ISCC.exe"
)) {
    if ($candidate -eq "iscc") {
        $cmd = Get-Command iscc -ErrorAction SilentlyContinue
        if ($cmd) { $Iscc = $cmd.Source; break }
    } elseif (Test-Path $candidate) {
        $Iscc = $candidate
        break
    }
}
if (-not $Iscc) {
    throw "Inno Setup 6 (ISCC.exe) not found. Install from https://jrsoftware.org/isinfo.php"
}

& $Iscc $Iss
$Setup = Get-ChildItem $Artifacts -Filter "SuperGrok-for-Zed-*-windows-x64-setup.exe" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $Setup) { throw "Installer exe not produced in $Artifacts" }

Write-Host ""
Write-Host "Built:"
Write-Host "  App:       $Exe"
Write-Host "  Installer: $($Setup.FullName)"
