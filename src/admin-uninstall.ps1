# Admin part of uninstall.ps1 (started elevated by it - one UAC prompt).
param(
    [Parameter(Mandatory)] [string]$User,
    [Parameter(Mandatory)] [string]$LauncherDir,
    [string]$DenyDrives = '',
    [Parameter(Mandatory)] [string]$Log
)
$ErrorActionPreference = 'Stop'
Start-Transcript -Path $Log -Force | Out-Null

try {
    $u = Get-LocalUser -Name $User -ErrorAction SilentlyContinue
    if ($u) {
        if ($u.Description -ne 'Sandbox account for AI coding agents (yolobox)') {
            throw "Local account '$User' does not belong to yolobox."
        }
        $profile = Get-CimInstance Win32_UserProfile -Filter "SID='$($u.SID.Value)'"
        if ($profile.Loaded) { throw "Close all sessions using '$User' and run uninstall again." }
        $sid = '*' + $u.SID.Value
        foreach ($d in ($DenyDrives -split ';' | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') + '\' })) {
            if (Test-Path -LiteralPath $d) {
                Write-Output "[1] Removing the write block on $d"
                icacls $d /remove:d $sid /Q
                if ($LASTEXITCODE -ne 0) { throw "Could not remove the write block on $d." }
            }
        }
        Write-Output "[2] Deleting the sandbox user's profile and the user '$User'"
        if ($profile) { $profile | Remove-CimInstance }
        Remove-LocalUser -Name $User
    }

    Write-Output '[3] Removing the sign-in screen entry'
    Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList' `
        -Name $User -ErrorAction SilentlyContinue

    $launcher = Get-Item -LiteralPath $LauncherDir -Force -ErrorAction SilentlyContinue
    if ($launcher -and $launcher.Parent -and -not ($launcher.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Write-Output "[4] Removing launcher files from $LauncherDir"
        $paths = 'run.cmd', 'agents.json', 'console-session.exe', 'sandbox-init.ps1'
        $icons = Get-Item -LiteralPath (Join-Path $LauncherDir 'icons') -Force -ErrorAction SilentlyContinue
        if ($icons -and -not ($icons.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $paths += 'icons\codex.ico', 'icons\claude.ico', 'icons\opencode.ico', 'icons\gemini.ico', 'icons\copilot.ico'
        }
        foreach ($name in $paths) {
            $path = Join-Path $LauncherDir $name
            if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
        }
        if ($icons -and -not ($icons.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
            -not (Get-ChildItem -LiteralPath $icons.FullName -Force)) {
            Remove-Item -LiteralPath $icons.FullName -Force
        }
        if (-not (Get-ChildItem -LiteralPath $LauncherDir -Force)) { Remove-Item -LiteralPath $LauncherDir -Force }
    }

    Write-Output 'DONE'
} catch {
    Write-Output "FAILED: $_"
    exit 1
} finally {
    Stop-Transcript | Out-Null
}
