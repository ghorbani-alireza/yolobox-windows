# yolobox for Windows - run an AI coding agent as a restricted local Windows user
# that can only write to the folder you start it in.
#
#   yolobox                 opencode (default)
#   yolobox claude          Claude Code
#   yolobox codex           Codex CLI      (also: gemini, copilot - if installed)
#   yolobox shell           a PowerShell window as the sandbox user
#   yolobox revoke          take the sandbox user's access away from this folder
#   yolobox help
# Each start first updates that agent (as you); add --no-update to skip.
# Anything after the agent name is passed on to the agent, e.g.  yolobox claude --resume

$ErrorActionPreference = 'Stop'
$StateDir = Join-Path $env:USERPROFILE '.yolobox'
$CfgPath  = Join-Path $StateDir 'config.json'
$CredXml  = Join-Path $StateDir 'sandbox-cred.xml'
$Granted  = Join-Path $StateDir 'granted-folders.txt'

function Fail([string]$msg) { Write-Host "yolobox: $msg" -ForegroundColor Red; exit 1 }

if (-not (Test-Path $CfgPath)) { Fail "not installed ($CfgPath missing). Run install.ps1 from the repo." }
$cfg    = Get-Content $CfgPath -Raw | ConvertFrom-Json
$User   = $cfg.sandboxUser
$Agents = @{}
foreach ($p in $cfg.agents.PSObject.Properties) { $Agents[$p.Name] = $p.Value }

# --- Arguments
$all      = @($args)
$noUpdate = $all -contains '--no-update'                     # yolobox's own flag, not passed on
$all      = @($all | Where-Object { $_ -ne '--no-update' })
$cmd  = if ($all.Count -gt 0) { [string]$all[0] } else { 'opencode' }
$rest = if ($all.Count -gt 1) { $all[1..($all.Count - 1)] } else { @() }
if ($cmd -like '-*') { $rest = $all; $cmd = 'opencode' }    # "yolobox --foo" -> opencode --foo

if ($cmd -in 'help', '-h', '--help') {
    Get-Content $MyInvocation.MyCommand.Path | Select-Object -Skip 3 -First 8 | ForEach-Object { $_ -replace '^# ?', '' }
    Write-Host ("Installed agents: " + (($Agents.Keys | Sort-Object) -join ', '))
    exit 0
}

# --- Which folder? Refuse places that are far too broad to hand over.
$proj = (Get-Location).ProviderPath.TrimEnd('\')
$P = $env:USERPROFILE
$tooBroad = @($P, "$P\Documents", "$P\Desktop", "$P\Downloads", "$P\Pictures", "$P\Music", "$P\Videos",
              "$P\OneDrive", (Split-Path $P -Parent))
if ($proj.Length -le 3 -or ($tooBroad -contains $proj) -or
    $proj -like "$env:SystemRoot*" -or $proj -like "$env:ProgramFiles*" -or $proj -like "${env:ProgramFiles(x86)}*" -or
    $proj -like "$env:ProgramData*" -or $proj -like "$P\AppData*" -or $proj -like "$StateDir*" -or
    $proj -like "$($cfg.launcherDir)*") {
    Fail "refusing to open '$proj' - cd into a project folder first."
}

if ($cmd -eq 'revoke') {
    icacls $proj /remove:g $User /T /C /Q | Out-Null
    if (Test-Path $Granted) { @(Get-Content $Granted | Where-Object { $_ -ne $proj }) | Set-Content $Granted }
    Write-Host "yolobox: the sandbox user no longer has access to $proj"
    exit 0
}

if (-not $Agents.ContainsKey($cmd) -and $cmd -ne 'shell') {
    Fail "unknown or not installed agent '$cmd'. Use: $((@($Agents.Keys | Sort-Object) + 'shell', 'revoke', 'help') -join ', ')"
}
if (-not (Test-Path $CredXml)) { Fail "sandbox credential missing ($CredXml). Re-run install.ps1." }

# --- Update the chosen agent first. This runs as YOU: the sandbox user can only read
#     the agents' program files, so it can't update them. Skip with --no-update.
if (-not $noUpdate -and $Agents.ContainsKey($cmd) -and $Agents[$cmd].update) {
    $a = $Agents[$cmd]
    Write-Host "yolobox: checking for $cmd updates..." -ForegroundColor Cyan
    try {
        if ($a.update -like 'npm:*') {                    # e.g. npm:@google/gemini-cli
            $pkg = $a.update.Substring(4)
            $p = Start-Process "$env:SystemRoot\System32\cmd.exe" -ArgumentList "/c npm install -g $pkg@latest" -NoNewWindow -PassThru
        } elseif ($a.exe -like '*.cmd' -or $a.exe -like '*.bat') {
            $p = Start-Process "$env:SystemRoot\System32\cmd.exe" -ArgumentList "/c `"`"$($a.exe)`" $($a.update)`"" -NoNewWindow -PassThru
        } else {
            $p = Start-Process $a.exe -ArgumentList $a.update -NoNewWindow -PassThru
        }
        $null = $p.Handle                               # keeps the exit code readable afterwards
        if (-not $p.WaitForExit(300000)) {              # give up after 5 minutes
            $p.Kill(); Write-Host 'yolobox: update took too long, starting the current version' -ForegroundColor Yellow
        } elseif ($p.ExitCode -ne 0) {
            Write-Host "yolobox: update failed (is a $cmd window still open?), starting the current version" -ForegroundColor Yellow
        }
    } catch {
        Write-Host "yolobox: could not run the update ($_), starting the current version" -ForegroundColor Yellow
    }
}

# --- Give the sandbox user write access to this folder (and everything in it)
if (-not ((icacls $proj) -match "\\$([regex]::Escape($User)):\(OI\)\(CI\)\(M\)")) {
    icacls $proj /grant "${User}:(OI)(CI)M" /Q | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'could not give the sandbox user access to this folder' }
}
if (-not ((Test-Path $Granted) -and ((Get-Content $Granted) -contains $proj))) { Add-Content $Granted $proj }

# --- Start the agent through the fixed launcher (a path without spaces, so nothing is
#     split when the command line is passed between programs).
function Quote([string]$s) { if ($s -match '[\s"&|<>^]') { '"' + ($s -replace '"', '') + '"' } else { $s } }
$extra = ($rest | ForEach-Object { Quote $_ }) -join ' '
$line  = "$($cfg.launcherDir)\run.cmd $cmd $extra".Trim()

$cred = Import-Clixml $CredXml
Write-Host "yolobox: starting $cmd as '$User' in $proj (new window)"
# conhost.exe = the classic console window. Without it, Windows 11 hands the window to
# Windows Terminal, which cannot take keyboard input for another user's process.
Start-Process -FilePath "$env:SystemRoot\System32\conhost.exe" `
    -ArgumentList "$env:SystemRoot\System32\cmd.exe /k $line" `
    -Credential $cred -LoadUserProfile -WorkingDirectory $proj
