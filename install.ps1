<#
.SYNOPSIS
  Installs yolobox for Windows: a restricted local user that AI coding agents run as.

.DESCRIPTION
  Run from a normal (non-admin) PowerShell window:
      powershell -ExecutionPolicy Bypass -File .\install.ps1
  You'll get ONE UAC prompt for the admin steps. Safe to run again (e.g. after
  installing another agent): it updates the existing setup.

.PARAMETER SandboxUser   Name of the local sandbox account. Default: yolo
.PARAMETER LauncherDir   Folder for the launcher. Must have no spaces. Default: C:\yolobox
.PARAMETER NoDriveProtection  Don't block the sandbox from drives that every user can write to.
.PARAMETER DryRun        Only show what would be done; change nothing.
#>
param(
    [string]$SandboxUser = 'yolo',
    [string]$LauncherDir = 'C:\yolobox',
    [switch]$NoDriveProtection,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$Repo     = $PSScriptRoot
$P        = $env:USERPROFILE
$StateDir = Join-Path $P '.yolobox'
$BinDir   = Join-Path $StateDir 'bin'
$Owner    = "$env:USERDOMAIN\$env:USERNAME"

function Step([string]$m) { Write-Host "`n== $m" -ForegroundColor Cyan }
function Note([string]$m) { Write-Host "   $m" }
function Warn([string]$m) { Write-Host "   $m" -ForegroundColor Yellow }

if ($LauncherDir -match '\s') { throw "LauncherDir must not contain spaces: $LauncherDir" }
if ($SandboxUser -notmatch '^[A-Za-z][A-Za-z0-9_-]{1,19}$') { throw "SandboxUser must be 2-20 letters/digits: $SandboxUser" }
if ($SandboxUser -ieq $env:USERNAME) { throw 'SandboxUser must not be your own account.' }
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if ($me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Warn 'Run this from a NORMAL PowerShell window (not "Run as administrator"); it asks for admin itself.'
    exit 1
}

# ---------------------------------------------------------------------------
Step 'Looking for agents'
# name -> how to find it, which flags turn its own approval prompts off, how it updates.
#   update = 'word'         runs:  <agent> word          (the agent's own updater)
#   update = 'npm:<pkg>'    runs:  npm install -g <pkg>@latest
# To add another agent, add a line here and run install.ps1 again (see README).
$Known = [ordered]@{
    opencode = @{ names = 'opencode.cmd', 'opencode.exe'; flags = '--standalone --auto';                        update = 'upgrade' }
    claude   = @{ names = 'claude.exe', 'claude.cmd';     flags = '--dangerously-skip-permissions';             update = 'update' }
    codex    = @{ names = 'codex.exe', 'codex.cmd';       flags = '--dangerously-bypass-approvals-and-sandbox'; update = 'update' }
    gemini   = @{ names = 'gemini.cmd', 'gemini.exe';     flags = '--yolo';                                     update = 'npm:@google/gemini-cli' }
    copilot  = @{ names = 'copilot.cmd', 'copilot.exe';   flags = '--allow-all-tools';                          update = 'npm:@github/copilot' }
}
$Found = [ordered]@{}
foreach ($k in $Known.Keys) {
    $c = $null
    foreach ($n in $Known[$k].names) {
        $c = Get-Command $n -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { break }
    }
    if ($c) { $Found[$k] = $c.Source; Note "$k -> $($c.Source)" } else { Note "$k -> not installed (skipped)" }
}
if ($Found.Count -eq 0) { throw "No agent found. Install one of: $($Known.Keys -join ', '), then run this again." }

# Agents rename options now and then: check each flag still appears in the agent's --help
function Get-HelpText([string]$exe) {
    $tmp = [IO.Path]::GetTempFileName()
    try {
        if ($exe -like '*.cmd') { $p = Start-Process "$env:SystemRoot\System32\cmd.exe" -ArgumentList "/c `"`"$exe`" --help`"" -NoNewWindow -PassThru -RedirectStandardOutput $tmp -RedirectStandardError "$tmp.err" }
        else                    { $p = Start-Process $exe -ArgumentList '--help' -NoNewWindow -PassThru -RedirectStandardOutput $tmp -RedirectStandardError "$tmp.err" }
        if (-not $p.WaitForExit(30000)) { $p.Kill() }
        (Get-Content $tmp, "$tmp.err" -Raw -ErrorAction SilentlyContinue) -join "`n"
    } catch { '' } finally { Remove-Item $tmp, "$tmp.err" -Force -ErrorAction SilentlyContinue }
}
foreach ($k in $Found.Keys) {
    $help = Get-HelpText $Found[$k]
    if (-not $help) { Warn "${k}: could not read its --help, flags not checked"; continue }
    foreach ($flag in ($Known[$k].flags -split ' ' | Where-Object { $_ })) {
        if ($help -notmatch [regex]::Escape($flag)) {
            Warn "${k}: '$flag' is not in its --help any more - it may still ask for approval. Update the flag in install.ps1."
        }
    }
}

# Folders the sandbox user must be able to READ to run the agents (never write).
$Forbidden = @($P, "$P\AppData", "$P\AppData\Roaming", "$P\AppData\Local", "$P\.codex", "$P\.claude",
               "$P\.config", "$P\.local", "$P\Documents", "$P\Desktop", "$P\Downloads")
function Test-NeedsGrant([string]$dir) {
    $dir = $dir.TrimEnd('\')
    if ($dir -like "$env:ProgramFiles*" -or $dir -like "${env:ProgramFiles(x86)}*" -or $dir -like "$env:SystemRoot*") { return $false }  # already readable
    if ($dir.Length -le 3 -or $Forbidden -contains $dir) {
        Warn "not sharing '$dir' with the sandbox (too broad) - an agent there may not start in yolobox"
        return $false
    }
    return $true
}
function Get-ReadDirs([string]$exe) {
    $out = @()
    $dir = Split-Path $exe -Parent
    $out += $dir
    $item = Get-Item $dir -Force
    if ($item.LinkType -and $item.Target) {                       # e.g. Codex: bin is a junction
        $out += (Split-Path $dir -Parent)                         # the folder holding the junction
        $t = @($item.Target)[0]
        if ($t -match '^(.*\\packages\\standalone)\\') { $out += $Matches[1] }   # covers future versions
        else { $out += $t }
    }
    $f = Get-Item $exe -Force
    if ($f.LinkType -and $f.Target) { $out += (Split-Path @($f.Target)[0] -Parent) }
    $out | Where-Object { Test-NeedsGrant $_ }
}

$ReadDirs  = @()
foreach ($k in $Found.Keys) { $ReadDirs += Get-ReadDirs $Found[$k] }
$PathDirs  = @()
foreach ($tool in 'node.exe', 'git.exe') {                         # opencode/codex need node; agents use git
    $c = Get-Command $tool -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) {
        $d = Split-Path $c.Source -Parent; $PathDirs += $d
        if (Test-NeedsGrant $d) { $ReadDirs += $d }
    }
}
$ReadDirs = @($ReadDirs | Sort-Object -Unique)

# ---------------------------------------------------------------------------
Step 'Checking drives'
$Deny = @()
if (-not $NoDriveProtection) {
    $broad = 'S-1-1-0', 'S-1-5-11', 'S-1-5-32-545'                 # Everyone, Authenticated Users, Users
    $writeBits = [Security.AccessControl.FileSystemRights]'WriteData, AppendData, Delete, DeleteSubdirectoriesAndFiles'
    $sysDrive = "$env:SystemDrive\"
    foreach ($disk in Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3') {
        $root = "$($disk.DeviceID)\"
        if ($root -eq $sysDrive) { continue }
        try { $acl = Get-Acl $root } catch { continue }
        $open = $acl.Access | Where-Object {
            $_.AccessControlType -eq 'Allow' -and ($_.FileSystemRights -band $writeBits) -and
            ($broad -contains $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value) }
        if ($open) { $Deny += $root; Note "$root every user can write here -> will be blocked for '$SandboxUser'" }
        else       { Note "$root already private" }
    }
}

if ($DryRun) {
    Step 'Dry run - nothing was changed. Would share these folders read-only:'
    $ReadDirs | ForEach-Object { Note $_ }
    Step 'Would add to the launcher PATH:'
    $PathDirs | Sort-Object -Unique | ForEach-Object { Note $_ }
    exit 0
}

# ---------------------------------------------------------------------------
Step 'Admin steps (approve the UAC prompt)'
New-Item -ItemType Directory -Force $StateDir, $BinDir | Out-Null
$chars  = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!#%+-='
$bytes  = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$plain  = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
$secret = Join-Path $StateDir 'setup-secret.tmp'
$plain | Set-Content -Encoding ascii $secret
icacls $secret /inheritance:r /grant:r "${Owner}:F" '*S-1-5-32-544:F' '*S-1-5-18:F' /Q | Out-Null
$log = Join-Path $StateDir 'admin-setup-log.txt'
$a = "-NoProfile -ExecutionPolicy Bypass -File `"$Repo\src\admin-setup.ps1`" -User $SandboxUser " +
     "-SecretFile `"$secret`" -Owner `"$Owner`" -LauncherDir `"$LauncherDir`" -DenyDrives `"$(($Deny | ForEach-Object { $_.TrimEnd('\') }) -join ';')`" -Log `"$log`""
try {
    $p = Start-Process powershell.exe -ArgumentList $a -Verb RunAs -Wait -PassThru
} finally {
    Remove-Item $secret -Force -ErrorAction SilentlyContinue
}
$result = Get-Content $log -ErrorAction SilentlyContinue
$result | Where-Object { $_ -match '^\[\d\]|^DONE|^FAILED' } | ForEach-Object { Note $_ }
if (-not ($result -contains 'DONE')) { throw "Admin steps did not finish - see $log" }

# The password, encrypted so only your Windows account can read it (DPAPI)
New-Object Management.Automation.PSCredential($SandboxUser, (ConvertTo-SecureString $plain -AsPlainText -Force)) |
    Export-Clixml (Join-Path $StateDir 'sandbox-cred.xml')
$plain = $null

# ---------------------------------------------------------------------------
Step 'Letting the sandbox read (not change) the agents'
foreach ($d in $ReadDirs) {
    icacls $d /grant "${SandboxUser}:(OI)(CI)RX" /Q | Out-Null
    if ($LASTEXITCODE -eq 0) { Note "read-only: $d" } else { Warn "could not share $d" }
}

# ---------------------------------------------------------------------------
Step "Writing the launcher ($LauncherDir\run.cmd)"
$lines = @(
    '@echo off',
    'rem Generated by yolobox install.ps1 - runs AS THE SANDBOX USER. Usage: run.cmd <agent|shell> [args]',
    'set "AGENT=%~1"', 'set "REST="',
    ':collect', 'shift', 'if "%~1"=="" goto run', 'set REST=%REST% %1', 'goto collect',
    ':run',
    'set DISABLE_AUTOUPDATER=1',
    "set `"PATH=$(($PathDirs | Sort-Object -Unique) -join ';');%PATH%`"",
    'for %%I in ("%CD%") do title yolobox %AGENT% - %%~nxI'
)
foreach ($k in $Found.Keys) {
    $exe  = $Found[$k]
    $call = if ($exe -like '*.cmd') { 'call ' } else { '' }
    $lines += "if /i `"%AGENT%`"==`"$k`" $call`"$exe`" $($Known[$k].flags)%REST% & goto end"
}
$lines += 'if /i "%AGENT%"=="shell" powershell.exe -NoLogo & goto end'
$lines += 'echo yolobox: unknown agent "%AGENT%"'
$lines += ':end'
$lines | Set-Content -Encoding ascii (Join-Path $LauncherDir 'run.cmd')
Copy-Item "$Repo\src\sandbox-init.ps1" $LauncherDir -Force

# ---------------------------------------------------------------------------
Step "Installing the yolobox command ($BinDir)"
Copy-Item "$Repo\src\yolobox.ps1", "$Repo\src\yolobox.cmd" $BinDir -Force
$agents = [ordered]@{}
foreach ($k in $Found.Keys) { $agents[$k] = [ordered]@{ exe = $Found[$k]; flags = $Known[$k].flags; update = $Known[$k].update } }
[ordered]@{
    sandboxUser = $SandboxUser
    launcherDir = $LauncherDir
    agents      = $agents
    readDirs    = $ReadDirs
    deniedDrives = $Deny
} | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 (Join-Path $StateDir 'config.json')
$up = [Environment]::GetEnvironmentVariable('Path', 'User')
if (-not (($up -split ';') -contains $BinDir)) {
    [Environment]::SetEnvironmentVariable('Path', (($up.TrimEnd(';') + ";$BinDir").TrimStart(';')), 'User')
    Note 'added to your PATH (open a new terminal to use it)'
}

# ---------------------------------------------------------------------------
Step "Preparing the sandbox user's profile (first sign-in can take ~30 s)"
$done = "$env:PUBLIC\yolobox-init-$([guid]::NewGuid().ToString('N')).txt"
$cred = Import-Clixml (Join-Path $StateDir 'sandbox-cred.xml')
# No -Wait here: Windows won't let you wait on another user's process.
Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $LauncherDir\sandbox-init.ps1 -DoneFile $done" `
    -Credential $cred -LoadUserProfile -WorkingDirectory $env:PUBLIC -WindowStyle Hidden
for ($i = 0; $i -lt 120 -and -not (Test-Path $done); $i++) { Start-Sleep 1 }
if (Test-Path $done) { Start-Sleep 1; Get-Content $done | ForEach-Object { Note $_ }; Remove-Item $done -Force }
else { Warn 'the sandbox profile setup did not report back; yolobox will still work, opencode may ask for permissions' }

Write-Host "`nDone. Open a NEW terminal, cd into a project folder and run:  yolobox   (or: yolobox claude / yolobox codex)" -ForegroundColor Green
