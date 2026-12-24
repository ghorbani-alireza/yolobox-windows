# Yolowin

Yolowin is a personal Windows experiment that runs AI coding agents under a separate local account. It gives that account access to your project and starts the agent in a new console with its own taskbar icon.

## Install

On Windows 10 or 11, install at least one supported agent first. Then run this in a normal Windows PowerShell window and approve the UAC prompt.

```powershell
git clone https://github.com/ghorbani-alireza/yolowin.git
cd yolowin
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Add `-DryRun` to preview the setup.

## Use

Open a new terminal, go to your project folder, and run:

```powershell
yolowin           # OpenCode
yolowin codex     # OpenAI Codex
yolowin claude    # Claude Code
yolowin gemini    # Gemini CLI
yolowin copilot   # GitHub Copilot CLI
yolowin shell     # PowerShell as the sandbox account
```

- Sign in the first time you use each agent. Updates run under your regular account. Add `--no-update` to skip them.
- Exit the agent or close its window to stop the session and its background processes.
- Project access persists after the window closes. Run `yolowin revoke` from the project folder in your original terminal to remove the grant.

## What to expect

Agents run without approval prompts. The separate account helps contain accidental edits, but it can still access the network, shared desktop, public files, and projects you previously granted. Use a disposable VM for untrusted code or sensitive work.

To uninstall, close all agent windows and run `powershell -ExecutionPolicy Bypass -File .\uninstall.ps1` from the checkout.

[Verify on another PC](docs/verify.md) · [Taskbar icon credits](src/icons/README.md)
