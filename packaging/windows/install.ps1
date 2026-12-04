<#
.SYNOPSIS
  Installs sand-cli for Windows. sand runs inside WSL2 (it is bash and needs a Linux Docker),
  so this script checks WSL2 and Docker Desktop, installs sand inside your default WSL distro
  with the signed Linux installer, and adds a `sand` command for PowerShell and cmd.

.EXAMPLE
  irm https://github.com/TxJson/sand-cli/releases/latest/download/install.ps1 | iex

.NOTES
  This script is not Authenticode-signed. It downloads nothing it runs itself: the Linux
  installer inside WSL verifies the release's GPG signature and checksums before installing.
  Check this file by hand: compare (Get-FileHash install.ps1).Hash with the signed SHA256SUMS.
#>
param(
  [string]$Version = "@TAG@",   # filled in for each release; "latest" in a development copy
  [switch]$Uninstall,
  [switch]$DryRun,              # print what would happen, change nothing (used by CI)
  [string]$ShimOnly             # only write sand.cmd into this folder, nothing else (used by CI)
)
$ErrorActionPreference = "Stop"
$Repo = "@REPO@"
if ($Version -like "@*@") { $Version = "latest" }
if ($Repo -like "@*@") { $Repo = "TxJson/sand-cli" }
$Dir = Join-Path $env:LOCALAPPDATA "sand-cli"

function Say($m)  { Write-Host "==> $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "OK  $m" -ForegroundColor Green }
function Fail($m) { Write-Host "X   $m" -ForegroundColor Red; exit 1 }
function Run($desc, [scriptblock]$action) { if ($DryRun) { Write-Host "[dry-run] $desc" } else { & $action } }

# sand.cmd: runs sand inside WSL. wsl.exe --exec starts bash directly (no shell of WSL's own in
# between), and "$@" hands bash's arguments on unchanged; bash -l gives sand the login PATH.
# cmd itself still reads & | ^ % < > in arguments that aren't in double quotes.
function Write-Shim($dir) {
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Set-Content -Path (Join-Path $dir "sand.cmd") -Encoding ASCII -Value @(
    "@echo off",
    "wsl.exe --exec bash -lc ""exec \""`$HOME/.local/bin/sand\"" \""`$@\"""" sand %*"
  )
}
if ($ShimOnly) { Write-Shim $ShimOnly; exit 0 }

# ── checks ───────────────────────────────────────────────────────────
if (-not $DryRun) {
  if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    Fail "WSL is not installed. Run 'wsl --install' in an administrator PowerShell, restart, then run this again."
  }
  $distros = (wsl.exe --list --quiet) -replace "`0", "" | Where-Object { $_.Trim() -ne "" }
  if (-not $distros) { Fail "WSL has no Linux distro yet. Run 'wsl --install -d Ubuntu', then run this again." }
  wsl.exe -e sh -c "command -v docker >/dev/null" 2>$null
  if ($LASTEXITCODE -ne 0) {
    Write-Host "!   Docker is not available inside WSL. Install Docker Desktop and turn on" -ForegroundColor Yellow
    Write-Host "    Settings > Resources > WSL integration for your distro (sand needs it to run)." -ForegroundColor Yellow
  }
}

# ── uninstall ────────────────────────────────────────────────────────
if ($Uninstall) {
  # the installed copy uninstalls itself, so nothing is downloaded
  Run "uninstall sand-cli inside WSL" { wsl.exe -e bash -lc '$HOME/.local/bin/sand uninstall --yes' }
  Run "remove $Dir and its PATH entry" {
    Remove-Item -Recurse -Force $Dir -ErrorAction SilentlyContinue
    $p = [Environment]::GetEnvironmentVariable("Path", "User")
    [Environment]::SetEnvironmentVariable("Path", (($p -split ";") | Where-Object { $_ -ne $Dir }) -join ";", "User")
  }
  Ok "sand-cli removed (containers and ~/.config/sand inside WSL were kept)"
  exit 0
}

# ── install inside WSL (verified by install.sh) ──────────────────────
if ($Version -eq "latest") { $url = "https://github.com/$Repo/releases/latest/download/install.sh"; $arg = "" }
else { $url = "https://github.com/$Repo/releases/download/$Version/install.sh"; $arg = "--version $Version" }
Say "Installing sand-cli $Version inside WSL"
Run "download $url inside WSL and run it $arg" {
  wsl.exe -e bash -lc "f=`$(mktemp) && curl -fsSL '$url' -o `"`$f`" && bash `"`$f`" $arg; rc=`$?; rm -f `"`$f`"; exit `$rc"
  if ($LASTEXITCODE -ne 0) { Fail "The installer inside WSL failed (see above)." }
}

# ── `sand` for PowerShell and cmd ────────────────────────────────────
Run "write $Dir\sand.cmd and add $Dir to your PATH" {
  Write-Shim $Dir
  "method=windows" | Set-Content -Path (Join-Path $Dir "install-info") -Encoding ASCII
  $p = [Environment]::GetEnvironmentVariable("Path", "User")
  if (($p -split ";") -notcontains $Dir) { [Environment]::SetEnvironmentVariable("Path", "$p;$Dir", "User") }
}
Ok "Installed. Open a new terminal and run: sand setup"
