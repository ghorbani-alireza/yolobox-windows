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
$Account = "$env:COMPUTERNAME\$User"
$PowerShell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

Step 'Taking the sandbox user off your project folders'
$granted = Join-Path $StateDir 'granted-folders.txt'
if (Test-Path $granted) {
    foreach ($f in Get-Content $granted) {
        if (Test-Path -LiteralPath $f) {
            icacls $f /remove:g $Account /T /C /L /Q | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Could not remove all project grants for '$f'." }
            Note $f
        }
    }
}

Step 'Taking the sandbox user off the agent folders'
foreach ($d in @($cfg.readDirs)) {
    if ($d -and (Test-Path -LiteralPath $d)) {
        icacls $d /remove:g $Account /L /Q | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not remove agent directory grants for '$d'." }
        Note $d
    }
}

Step 'Admin steps (approve the UAC prompt)'
$log = Join-Path $env:TEMP 'yolobox-uninstall-log.txt'
$a = "-NoProfile -ExecutionPolicy Bypass -File `"$Repo\src\admin-uninstall.ps1`" -User $User " +
     "-LauncherDir `"$($cfg.launcherDir)`" -DenyDrives `"$((@($cfg.deniedDrives) | ForEach-Object { "$_".TrimEnd('\') }) -join ';')`" -Log `"$log`""
$process = Start-Process $PowerShell -ArgumentList $a -WorkingDirectory $env:USERPROFILE -Verb RunAs -Wait -PassThru
$result = Get-Content $log -ErrorAction SilentlyContinue
$result | Where-Object { $_ -match '^\[\d\]|^DONE' } | ForEach-Object { Note $_ }
if ($process.ExitCode -ne 0 -or -not ($result -contains 'DONE')) {
    Write-Host "Admin steps did not finish - see $log" -ForegroundColor Yellow
    exit 1
}

Step 'Removing the yolowin command'
$bin = Join-Path $StateDir 'bin'
$up  = [Environment]::GetEnvironmentVariable('Path', 'User')
[Environment]::SetEnvironmentVariable('Path', ((($up -split ';') | Where-Object { $_ -and $_ -ne $bin }) -join ';'), 'User')
Remove-Item $StateDir -Recurse -Force
Note "deleted $StateDir and its PATH entry"

Write-Host "`nYolowin is removed." -ForegroundColor Green
