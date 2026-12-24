# Admin part of install.ps1 (started elevated by it - one UAC prompt).
param(
    [Parameter(Mandatory)] [string]$User,          # sandbox account name, e.g. yolo
    [Parameter(Mandatory)] [string]$SecretFile,    # temp file holding the new password (deleted after)
    [Parameter(Mandatory)] [string]$Owner,         # DOMAIN\name of the person installing
    [Parameter(Mandatory)] [string]$LauncherDir,   # e.g. C:\yolobox
    [string]$DenyDrives = '',                      # e.g. "D:\;E:\" - drives every user can write to
    [Parameter(Mandatory)] [string]$Log
)
$ErrorActionPreference = 'Stop'
Start-Transcript -Path $Log -Force | Out-Null
try {
    # 1. A standard (non-admin) local user, password never expires
    $pw = ConvertTo-SecureString ((Get-Content $SecretFile -Raw).Trim()) -AsPlainText -Force
    if (Get-LocalUser -Name $User -ErrorAction SilentlyContinue) {
        Write-Output "[1] User '$User' exists - resetting its password"
        Set-LocalUser -Name $User -Password $pw
    } else {
        Write-Output "[1] Creating standard user '$User'"
        New-LocalUser -Name $User -Password $pw -PasswordNeverExpires -UserMayNotChangePassword `
            -Description 'Sandbox account for AI coding agents (yolobox)' | Out-Null
    }
    $usersGroup = (New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')).Translate(
        [System.Security.Principal.NTAccount]).Value.Split('\')[-1]          # "Users" in any language
    Add-LocalGroupMember -Group $usersGroup -Member $User -ErrorAction SilentlyContinue

    # 2. Hide it from the sign-in screen
    Write-Output '[2] Hiding it from the sign-in screen'
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -Path $key -Name $User -Value 0 -PropertyType DWord -Force | Out-Null

    # 3. Drives that every user may write to (common for second drives): deny the sandbox user
    foreach ($d in ($DenyDrives -split ';' | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') + '\' })) {
        Write-Output "[3] Denying write access on $d for '$User' only (may take a while on big drives)"
        icacls $d /deny "${User}:(OI)(CI)(W,D,DC)" /Q
        if ($LASTEXITCODE -ne 0) { throw "icacls on $d failed ($LASTEXITCODE)" }
    }

    # 4. Launcher folder: path without spaces; only you (and admins) can change it, the sandbox can only run it
    Write-Output "[4] Preparing $LauncherDir"
    New-Item -ItemType Directory -Force $LauncherDir | Out-Null
    icacls $LauncherDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' `
        "${Owner}:(OI)(CI)F" "${User}:(OI)(CI)RX" /Q
    if ($LASTEXITCODE -ne 0) { throw "icacls on $LauncherDir failed ($LASTEXITCODE)" }

    Write-Output 'DONE'
} catch {
    Write-Output "FAILED: $_"
} finally {
    Stop-Transcript | Out-Null
}
