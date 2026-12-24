# Admin part of uninstall.ps1 (started elevated by it - one UAC prompt).
param(
    [Parameter(Mandatory)] [string]$User,
    [Parameter(Mandatory)] [string]$LauncherDir,
    [string]$DenyDrives = '',
    [Parameter(Mandatory)] [string]$Log
)
$ErrorActionPreference = 'Continue'
Start-Transcript -Path $Log -Force | Out-Null

foreach ($d in ($DenyDrives -split ';' | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') + '\' })) {
    Write-Output "[1] Removing the write block on $d"
    icacls $d /remove:d $User /Q
}

$u = Get-LocalUser -Name $User -ErrorAction SilentlyContinue
if ($u) {
    Write-Output "[2] Deleting the sandbox user's profile and the user '$User'"
    Get-CimInstance Win32_UserProfile -Filter "SID='$($u.SID.Value)'" -ErrorAction SilentlyContinue |
        Remove-CimInstance -ErrorAction SilentlyContinue
    Remove-LocalUser -Name $User
}

Write-Output '[3] Removing the sign-in screen entry'
Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList' `
    -Name $User -ErrorAction SilentlyContinue

if ($LauncherDir.Length -gt 3 -and (Test-Path (Join-Path $LauncherDir 'run.cmd'))) {
    Write-Output "[4] Deleting $LauncherDir"
    Remove-Item $LauncherDir -Recurse -Force
}

Write-Output 'DONE'
Stop-Transcript | Out-Null
