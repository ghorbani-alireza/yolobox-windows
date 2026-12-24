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
    for ($path = $LauncherDir; $path; $path = Split-Path -Path $path -Parent) {
        $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Launcher path '$path' is a link or junction."
        }
    }
    if ((Test-Path -LiteralPath $LauncherDir) -and
        (Get-ChildItem -LiteralPath $LauncherDir -Force | Select-Object -First 1) -and
        -not (Test-Path -LiteralPath (Join-Path $LauncherDir 'run.cmd')) -and
        -not (Test-Path -LiteralPath (Join-Path $LauncherDir 'agents.json'))) {
        throw "Launcher directory '$LauncherDir' is already in use. Choose a dedicated empty directory."
    }
    # 1. A standard (non-admin) local user, password never expires
    $pw = ConvertTo-SecureString ((Get-Content $SecretFile -Raw).Trim()) -AsPlainText -Force
    $description = 'Sandbox account for AI coding agents (yolobox)'
    $account = Get-LocalUser -Name $User -ErrorAction SilentlyContinue
    if ($account) {
        if ($account.Description -ne $description) {
            # Early setups used "(yolo)" and shipped a different run.cmd header.
            $legacyLauncher = Join-Path $LauncherDir 'run.cmd'
            if ($User -ne 'yolo' -or
                $account.Description -ne 'Sandbox account for AI coding agents (yolo)' -or
                -not (Test-Path -LiteralPath $legacyLauncher -PathType Leaf)) {
                throw "Local account '$User' already exists and belongs to another setup. Choose an unused -SandboxUser name."
            }

            $header = Get-Content -LiteralPath $legacyLauncher -TotalCount 2
            $launcherAcl = Get-Acl -LiteralPath $LauncherDir
            $sandboxRule = $launcherAcl.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]) |
                Where-Object {
                    $_.IdentityReference -eq $account.SID -and
                    $_.AccessControlType -eq 'Allow' -and
                    ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::ExecuteFile)
                }
            if ($header[1] -ne 'rem Launcher used by yolobox.ps1 (runs as the sandbox user "yolo").' -or
                $launcherAcl.Owner -ne $Owner -or -not $sandboxRule) {
                throw "Local account '$User' has a legacy description, but the launcher could not be verified."
            }
            Write-Output "[1] Verified the legacy installation for '$User'"
        }
        foreach ($group in Get-LocalGroup | Where-Object { $_.SID.Value -ne 'S-1-5-32-545' }) {
            if (Get-LocalGroupMember -SID $group.SID | Where-Object { $_.SID -eq $account.SID }) {
                throw "Sandbox account '$User' belongs to '$($group.Name)'. It must belong only to the local Users group."
            }
        }
        Write-Output "[1] User '$User' exists - resetting its password"
        Set-LocalUser -Name $User -Password $pw -Description $description
    } else {
        Write-Output "[1] Creating standard user '$User'"
        New-LocalUser -Name $User -Password $pw -PasswordNeverExpires -UserMayNotChangePassword `
            -Description $description | Out-Null
    }
    $usersGroup = (New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')).Translate(
        [System.Security.Principal.NTAccount]).Value.Split('\')[-1]          # "Users" in any language
    $localAccount = "$env:COMPUTERNAME\$User"
    $account = Get-LocalUser -Name $User
    if (-not (Get-LocalGroupMember -Group $usersGroup | Where-Object { $_.SID -eq $account.SID })) {
        Add-LocalGroupMember -Group $usersGroup -Member $localAccount
    }

    # 2. Hide it from the sign-in screen
    Write-Output '[2] Hiding it from the sign-in screen'
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -Path $key -Name $User -Value 0 -PropertyType DWord -Force | Out-Null

    # 3. Drives that every user may write to (common for second drives): deny the sandbox user
    foreach ($d in ($DenyDrives -split ';' | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') + '\' })) {
        Write-Output "[3] Denying write access on $d for '$User' only (may take a while on big drives)"
        icacls $d /deny "${localAccount}:(OI)(CI)(W,D,DC)" /Q
        if ($LASTEXITCODE -ne 0) { throw "icacls on $d failed ($LASTEXITCODE)" }
    }

    # 4. Launcher folder: path without spaces; only you (and admins) can change it, the sandbox can only run it
    Write-Output "[4] Preparing $LauncherDir"
    New-Item -ItemType Directory -Force $LauncherDir | Out-Null
    icacls $LauncherDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' `
        "${Owner}:(OI)(CI)F" "${localAccount}:(OI)(CI)RX" /Q
    if ($LASTEXITCODE -ne 0) { throw "icacls on $LauncherDir failed ($LASTEXITCODE)" }

    Write-Output 'DONE'
} catch {
    Write-Output "FAILED: $_"
    exit 1
} finally {
    Stop-Transcript | Out-Null
}
