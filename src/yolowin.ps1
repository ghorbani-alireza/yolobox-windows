# Windows Agent Launcher - run an AI coding agent as a restricted local Windows user
# with write access to the project folder you start it in.
#
#   yolowin                 opencode (default)
#   yolowin claude          Claude Code
#   yolowin codex           Codex CLI      (also: gemini, copilot - if installed)
#   yolowin shell           a PowerShell window as the sandbox user
#   yolowin revoke          take the sandbox user's access away from this folder
#   yolowin help
# Each start first updates that agent (as you); add --no-update to skip.
# Anything after the agent name is passed on to the agent, e.g.  yolowin claude --resume

$ErrorActionPreference = 'Stop'
$StateDir = Join-Path $env:USERPROFILE '.yolobox'
$CfgPath  = Join-Path $StateDir 'config.json'
$CredXml  = Join-Path $StateDir 'sandbox-cred.xml'
$Granted  = Join-Path $StateDir 'granted-folders.txt'

function Fail([string]$msg) { Write-Host "yolowin: $msg" -ForegroundColor Red; exit 1 }

if (-not (Test-Path $CfgPath)) { Fail "not installed ($CfgPath missing). Run install.ps1 from the repo." }
$cfg    = Get-Content $CfgPath -Raw | ConvertFrom-Json
$User   = $cfg.sandboxUser
$Account = "$env:COMPUTERNAME\$User"
$Agents = @{}
foreach ($p in $cfg.agents.PSObject.Properties) { $Agents[$p.Name] = $p.Value }

# --- Arguments
$all      = @($args)
$noUpdate = $all -contains '--no-update'
$all      = @($all | Where-Object { $_ -ne '--no-update' })
$cmd  = if ($all.Count -gt 0) { [string]$all[0] } else { 'opencode' }
$rest = @()
if ($all.Count -gt 1) { $rest = @($all[1..($all.Count - 1)]) }
if ($cmd -in 'help', '-h', '--help') {
    Get-Content $MyInvocation.MyCommand.Path | Select-Object -Skip 3 -First 8 | ForEach-Object { $_ -replace '^# ?', '' }
    Write-Host ("Installed agents: " + (($Agents.Keys | Sort-Object) -join ', '))
    exit 0
}
if ($cmd -like '-*') { $rest = $all; $cmd = 'opencode' }    # "yolowin --foo" -> opencode --foo

# --- Which folder? Refuse places that are far too broad to hand over.
$location = Get-Location
if ($location.Provider.Name -ne 'FileSystem' -or $location.ProviderPath -notmatch '^[A-Za-z]:\\') {
    Fail 'cd into a project on a local drive first.'
}
$proj = $location.ProviderPath.TrimEnd('\')
$P = $env:USERPROFILE
$tooBroad = @($P, "$P\Documents", "$P\Desktop", "$P\Downloads", "$P\Pictures", "$P\Music", "$P\Videos",
              "$P\OneDrive", (Split-Path $P -Parent))
if ($proj.Length -le 3 -or ($tooBroad -contains $proj) -or
    $proj -like "$env:SystemRoot*" -or $proj -like "$env:ProgramFiles*" -or $proj -like "${env:ProgramFiles(x86)}*" -or
    $proj -like "$env:ProgramData*" -or $proj -like "$P\AppData*" -or $proj -like "$StateDir*" -or
    $proj -like "$($cfg.launcherDir)*") {
    Fail "refusing to open '$proj' - cd into a project folder first."
}
for ($dir = Get-Item -LiteralPath $proj -Force; $dir; $dir = $dir.Parent) {
    if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        Fail "open the project's real path instead of the link at '$($dir.FullName)'."
    }
}

if ($cmd -eq 'revoke') {
    icacls $proj /remove:g $Account /T /C /L /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail "could not remove all project grants for '$proj'." }
    if (Test-Path $Granted) { @(Get-Content $Granted | Where-Object { $_ -ne $proj }) | Set-Content $Granted }
    Write-Host "yolowin: removed project grants from $proj"
    exit 0
}

if (-not $Agents.ContainsKey($cmd) -and $cmd -ne 'shell') {
    Fail "unknown or not installed agent '$cmd'. Use: $((@($Agents.Keys | Sort-Object) + 'shell', 'revoke', 'help') -join ', ')"
}
if (-not (Test-Path $CredXml)) { Fail "sandbox credential missing ($CredXml). Re-run install.ps1." }

$sessionExe = Join-Path $cfg.launcherDir 'console-session.exe'
if (-not (Test-Path -LiteralPath $sessionExe)) { Fail 'console launcher missing. Re-run install.ps1.' }
$line = "`"$sessionExe`" $($cmd.ToLowerInvariant())"
if (@($rest).Count -gt 0) {
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]::Join([string][char]0, [string[]]$rest)))
    $line += " a$encoded"
}
$conhost = "$env:SystemRoot\System32\conhost.exe"
if ($line.Length + $conhost.Length + 4 -ge 1024) { Fail 'agent arguments are too long for Windows alternate-user launch.' }

# --- Update the chosen agent first. This runs as YOU: the sandbox user can only read
#     the agents' program files, so it can't update them. Skip with --no-update.
if (-not $noUpdate -and $Agents.ContainsKey($cmd) -and $Agents[$cmd].update) {
    $a = $Agents[$cmd]
    Write-Host "yolowin: checking for $cmd updates..." -ForegroundColor Cyan
    try {
        $start = @{ WorkingDirectory = $StateDir; NoNewWindow = $true; PassThru = $true }
        if ($a.update -like 'npm:*') {                    # e.g. npm:@google/gemini-cli
            $pkg = $a.update.Substring(4)
            $npm = (Get-Command npm.cmd -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
            $p = Start-Process "$env:SystemRoot\System32\cmd.exe" -ArgumentList "/d /c `"`"$npm`" install -g $pkg@latest`"" @start
        } elseif ($a.exe -like '*.cmd' -or $a.exe -like '*.bat') {
            $p = Start-Process "$env:SystemRoot\System32\cmd.exe" -ArgumentList "/d /c `"`"$($a.exe)`" $($a.update)`"" @start
        } else {
            $p = Start-Process $a.exe -ArgumentList $a.update @start
        }
        $null = $p.Handle                               # keeps the exit code readable afterwards
        if (-not $p.WaitForExit(300000)) {              # give up after 5 minutes
            $p.Kill(); Write-Host 'yolowin: update took too long, starting the current version' -ForegroundColor Yellow
        } elseif ($p.ExitCode -ne 0) {
            Write-Host "yolowin: update failed (is a $cmd window still open?), starting the current version" -ForegroundColor Yellow
        }
    } catch {
        Write-Host "yolowin: could not run the update ($_), starting the current version" -ForegroundColor Yellow
    }
}

# --- Give the sandbox user write access to this folder (and everything in it)
if (-not ((icacls $proj) -match "$([regex]::Escape($Account)):\(OI\)\(CI\)\(M\)")) {
    icacls $proj /grant "${Account}:(OI)(CI)M" /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'could not give the sandbox user access to this folder' }
}
if (-not ((Test-Path $Granted) -and ((Get-Content $Granted) -contains $proj))) { Add-Content $Granted $proj }

$cred = Import-Clixml $CredXml
Write-Host "yolowin: starting $cmd as '$User' in $proj (new window)"
# conhost.exe = the classic console window. Without it, Windows 11 hands the window to
# Windows Terminal, which cannot take keyboard input for another user's process.
Start-Process -FilePath $conhost `
    -ArgumentList $line `
    -Credential $cred -LoadUserProfile -WorkingDirectory $proj
