<#
.SYNOPSIS
  Installs Yolowin and the restricted local account that coding agents run as.

.DESCRIPTION
  Run from a normal (non-admin) PowerShell window:
      powershell -ExecutionPolicy Bypass -File .\install.ps1
  You'll get ONE UAC prompt for the admin steps. Safe to run again (e.g. after
  installing another agent): it updates the existing setup.

.PARAMETER SandboxUser   Name of the local sandbox account. Default: yolo
.PARAMETER LauncherDir   Folder for the launcher. Must have no spaces. Default: C:\yolobox
.PARAMETER NoAgentIcons  Keep the default console icon for agent windows.
.PARAMETER NoDriveProtection  Don't block the sandbox from drives that every user can write to.
.PARAMETER DryRun        Only show what would be done; change nothing.
#>
param(
    [string]$SandboxUser = 'yolo',
    [string]$LauncherDir = 'C:\yolobox',
    [switch]$NoAgentIcons,
    [switch]$NoDriveProtection,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$Repo     = $PSScriptRoot
$P        = $env:USERPROFILE
$StateDir = Join-Path $P '.yolobox'
$BinDir   = Join-Path $StateDir 'bin'
$Owner    = "$env:USERDOMAIN\$env:USERNAME"
$Account  = "$env:COMPUTERNAME\$SandboxUser"
$PowerShell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

function Step([string]$m) { Write-Host "`n== $m" -ForegroundColor Cyan }
function Note([string]$m) { Write-Host "   $m" }
function Warn([string]$m) { Write-Host "   $m" -ForegroundColor Yellow }

if ($LauncherDir -notmatch '^[A-Za-z]:\\[^\s"<>|&^%!]+' -or $LauncherDir -match '[\s"<>|&^%!]') {
    throw "LauncherDir must be an absolute local path without spaces or shell metacharacters: $LauncherDir"
}
$LauncherDir = [IO.Path]::GetFullPath($LauncherDir).TrimEnd('\')
if ($LauncherDir.Length -le 3) { throw 'LauncherDir must be a dedicated folder, not a drive root.' }
if ($SandboxUser -notmatch '^[A-Za-z][A-Za-z0-9_-]{1,19}$') { throw "SandboxUser must be 2-20 letters/digits: $SandboxUser" }
if ($SandboxUser -ieq $env:USERNAME) { throw 'SandboxUser must not be your own account.' }
$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if ($me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Warn 'Run this from a NORMAL PowerShell window (not "Run as administrator"); it asks for admin itself.'
    exit 1
}
$prior = $null
$cfgPath = Join-Path $StateDir 'config.json'
if (Test-Path -LiteralPath $cfgPath) {
    $prior = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
    if ($prior.sandboxUser -ne $SandboxUser -or $prior.launcherDir -ne $LauncherDir) {
        throw 'Uninstall the existing setup before changing SandboxUser or LauncherDir.'
    }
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
        $start = @{ WorkingDirectory = $P; NoNewWindow = $true; PassThru = $true; RedirectStandardOutput = $tmp; RedirectStandardError = "$tmp.err" }
        if ($exe -like '*.cmd') { $p = Start-Process "$env:SystemRoot\System32\cmd.exe" -ArgumentList "/d /c `"`"$exe`" --help`"" @start }
        else                    { $p = Start-Process $exe -ArgumentList '--help' @start }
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
        Warn "not sharing '$dir' with the sandbox (too broad) - an agent there may not start in Yolowin"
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
        if ($open) { $Deny += $root; Note "$root has a broad write grant. Setup plans to deny writes for '$SandboxUser'." }
        else       { Note "$root already private" }
    }
}

if ($DryRun) {
    Step 'Dry run - nothing was changed. Would share these folders read-only:'
    $ReadDirs | ForEach-Object { Note $_ }
    Step 'Would add to the launcher PATH:'
    $PathDirs | Sort-Object -Unique | ForEach-Object { Note $_ }
    Note "Agent icons enabled: $(-not $NoAgentIcons)"
    exit 0
}

# ---------------------------------------------------------------------------
Step 'Building the Windows console launcher'
New-Item -ItemType Directory -Force $StateDir, $BinDir | Out-Null
$csc = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
$sessionExe = Join-Path $BinDir 'console-session.exe'
& $csc /nologo /target:exe /reference:System.Web.Extensions.dll "/out:$sessionExe" `
    "$Repo\src\console-session.cs" "$Repo\src\console-icon.cs" "$Repo\src\session-job.cs"
if ($LASTEXITCODE -ne 0) { throw 'Could not build the Windows console launcher.' }

Step 'Admin steps (approve the UAC prompt)'
$chars  = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!#%+-='
$bytes  = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$plain  = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
$secret = Join-Path $StateDir 'setup-secret.tmp'
$plain | Set-Content -Encoding ascii $secret
icacls $secret /inheritance:r /grant:r "${Owner}:F" '*S-1-5-32-544:F' '*S-1-5-18:F' /Q | Out-Null
if ($LASTEXITCODE -ne 0) {
    Remove-Item -LiteralPath $secret -Force
    throw 'Could not protect the temporary sandbox password file.'
}
$log = Join-Path $StateDir 'admin-setup-log.txt'
$a = "-NoProfile -ExecutionPolicy Bypass -File `"$Repo\src\admin-setup.ps1`" -User $SandboxUser " +
     "-SecretFile `"$secret`" -Owner `"$Owner`" -LauncherDir `"$LauncherDir`" -DenyDrives `"$(($Deny | ForEach-Object { $_.TrimEnd('\') }) -join ';')`" -Log `"$log`""
try {
    $p = Start-Process $PowerShell -ArgumentList $a -WorkingDirectory $P -Verb RunAs -Wait -PassThru
} finally {
    Remove-Item $secret -Force -ErrorAction SilentlyContinue
}
$result = Get-Content $log -ErrorAction SilentlyContinue
$result | Where-Object { $_ -match '^\[\d\]|^DONE|^FAILED' } | ForEach-Object { Note $_ }
if ($p.ExitCode -ne 0 -or -not ($result -contains 'DONE')) { throw "Admin steps did not finish - see $log" }

# The password, encrypted so only your Windows account can read it (DPAPI)
New-Object Management.Automation.PSCredential($Account, (ConvertTo-SecureString $plain -AsPlainText -Force)) |
    Export-Clixml (Join-Path $StateDir 'sandbox-cred.xml')
$plain = $null

# ---------------------------------------------------------------------------
Step 'Letting the sandbox read (not change) the agents'
foreach ($d in $ReadDirs) {
    icacls $d /grant "${Account}:(OI)(CI)RX" /Q | Out-Null
    if ($LASTEXITCODE -eq 0) { Note "read-only: $d" } else { Warn "could not share $d" }
}

# ---------------------------------------------------------------------------
Step "Installing the console launcher ($LauncherDir)"
$launchAgents = [ordered]@{}
foreach ($k in $Found.Keys) {
    $launchAgents[$k] = @{ exe = $Found[$k]; flags = $Known[$k].flags }
}
[ordered]@{
    agents = $launchAgents
    pathDirs = @($PathDirs | Sort-Object -Unique)
    icons = -not $NoAgentIcons
} | ConvertTo-Json -Depth 4 | Set-Content -Encoding utf8 (Join-Path $LauncherDir 'agents.json')
Copy-Item $sessionExe, "$Repo\src\sandbox-init.ps1" $LauncherDir -Force
Remove-Item -LiteralPath $sessionExe
if (-not $NoAgentIcons) {
    $iconDir = Join-Path $LauncherDir 'icons'
    New-Item -ItemType Directory -Force $iconDir | Out-Null
    Copy-Item "$Repo\src\icons\*.ico" $iconDir -Force
}

# ---------------------------------------------------------------------------
Step "Installing the yolowin command ($BinDir)"
Copy-Item "$Repo\src\yolowin.ps1", "$Repo\src\yolowin.cmd" $BinDir -Force
$legacyCommand = Join-Path $BinDir 'yolobox.cmd'
if (Test-Path -LiteralPath $legacyCommand) {
    Copy-Item "$Repo\src\yolowin.cmd" -Destination $legacyCommand -Force
}
$agents = [ordered]@{}
foreach ($k in $Found.Keys) { $agents[$k] = [ordered]@{ exe = $Found[$k]; flags = $Known[$k].flags; update = $Known[$k].update } }
[ordered]@{
    sandboxUser = $SandboxUser
    launcherDir = $LauncherDir
    agents      = $agents
    readDirs    = @((@($prior.readDirs) + $ReadDirs) | Where-Object { $_ } | Sort-Object -Unique)
    deniedDrives = @((@($prior.deniedDrives) + $Deny) | Where-Object { $_ } | Sort-Object -Unique)
} | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 $cfgPath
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
Start-Process $PowerShell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$LauncherDir\sandbox-init.ps1`" -DoneFile `"$done`"" `
    -Credential $cred -LoadUserProfile -WorkingDirectory $LauncherDir -WindowStyle Hidden
for ($i = 0; $i -lt 120 -and -not (Test-Path $done); $i++) { Start-Sleep 1 }
if (Test-Path $done) { Start-Sleep 1; Get-Content $done | ForEach-Object { Note $_ }; Remove-Item $done -Force }
else { Warn 'The sandbox profile setup did not report back. OpenCode may ask for permissions.' }

Write-Host "`nDone. Open a new terminal, cd into a project folder, and run yolowin or yolowin codex." -ForegroundColor Green
