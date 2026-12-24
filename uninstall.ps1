<#
.SYNOPSIS
  Removes everything install.ps1 set up. Your agents, their logins and your projects stay.

.DESCRIPTION
  Run from a normal (non-admin) PowerShell window:
      powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
  You'll get ONE UAC prompt.
#>
$ErrorActionPreference = 'Stop'
$Repo     = $PSScriptRoot
$StateDir = Join-Path $env:USERPROFILE '.yolobox'
$CfgPath  = Join-Path $StateDir 'config.json'
function Step([string]$m) { Write-Host "`n== $m" -ForegroundColor Cyan }
function Note([string]$m) { Write-Host "   $m" }

if (-not (Test-Path $CfgPath)) { Write-Host "Nothing to remove ($CfgPath not found)."; exit 0 }
$cfg  = Get-Content $CfgPath -Raw | ConvertFrom-Json
$User = $cfg.sandboxUser

Step 'Taking the sandbox user off your project folders'
$granted = Join-Path $StateDir 'granted-folders.txt'
if (Test-Path $granted) {
    foreach ($f in Get-Content $granted) {
        if (Test-Path $f) { icacls $f /remove:g $User /T /C /Q | Out-Null; Note $f }
    }
}

Step 'Taking the sandbox user off the agent folders'
foreach ($d in @($cfg.readDirs)) {
    if ($d -and (Test-Path $d)) { icacls $d /remove:g $User /Q | Out-Null; Note $d }
}

Step 'Admin steps (approve the UAC prompt)'
$log = Join-Path $env:TEMP 'yolobox-uninstall-log.txt'
$a = "-NoProfile -ExecutionPolicy Bypass -File `"$Repo\src\admin-uninstall.ps1`" -User $User " +
     "-LauncherDir `"$($cfg.launcherDir)`" -DenyDrives `"$((@($cfg.deniedDrives) | ForEach-Object { "$_".TrimEnd('\') }) -join ';')`" -Log `"$log`""
Start-Process powershell.exe -ArgumentList $a -Verb RunAs -Wait | Out-Null
$result = Get-Content $log -ErrorAction SilentlyContinue
$result | Where-Object { $_ -match '^\[\d\]|^DONE' } | ForEach-Object { Note $_ }
if (-not ($result -contains 'DONE')) { Write-Host "Admin steps did not finish - see $log" -ForegroundColor Yellow; exit 1 }

Step 'Removing the yolobox command'
$bin = Join-Path $StateDir 'bin'
$up  = [Environment]::GetEnvironmentVariable('Path', 'User')
[Environment]::SetEnvironmentVariable('Path', ((($up -split ';') | Where-Object { $_ -and $_ -ne $bin }) -join ';'), 'User')
Remove-Item $StateDir -Recurse -Force
Note "deleted $StateDir and its PATH entry"

Write-Host "`nyolobox is removed." -ForegroundColor Green
