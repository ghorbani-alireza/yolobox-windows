# Runs once AS THE SANDBOX USER (started by install.ps1) to prepare its own profile.
param([string]$DoneFile)
$log = @("user=$(whoami)", "profile=$env:USERPROFILE")

# opencode: approve edits, commands and web fetches without asking (yolobox also passes --auto)
$oc = Join-Path $env:USERPROFILE '.config\opencode'
New-Item -ItemType Directory -Force $oc | Out-Null
'{"$schema":"https://opencode.ai/config.json","permission":{"edit":"allow","bash":"allow","webfetch":"allow"}}' |
    Set-Content -Encoding ascii (Join-Path $oc 'opencode.json')
$log += 'opencode config written'

# git: project folders belong to the real user, so tell git that's fine
$git = Get-Command git.exe -ErrorAction SilentlyContinue
if ($git) {
    & $git.Source config --global --get-all safe.directory 2>$null | Out-Null
    if (-not ((& $git.Source config --global --get-all safe.directory 2>$null) -contains '*')) {
        & $git.Source config --global --add safe.directory '*'
    }
    $log += 'git safe.directory=*'
}

$log | Set-Content $DoneFile
