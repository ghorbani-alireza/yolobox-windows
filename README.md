# yolobox-windows

**Let AI coding agents run without approval prompts on Windows — while they can only write to the one project folder you start them in.**

```
cd D:\code\my-project
yolobox            # opencode
yolobox claude     # Claude Code
yolobox codex      # OpenAI Codex CLI
```

Inspired by **yolobox** for Linux and macOS, which runs agents in a container. This is an **unofficial, independent** Windows counterpart that keeps the same command name, so your habits carry over between systems. It is not affiliated with the yolobox project or with any agent vendor.

- No Docker, no WSL, no virtual machine, no virtualization (VT-x) needed.
- Almost no extra disk (the sandbox user's profile, ~100–300 MB) and no extra RAM.
- Works on Windows 10 and 11, Home or Pro.

---

## Why

Coding agents are most useful in "yolo mode", where they edit files and run commands without asking each time. Then one bad command, such as a wrong `rm -rf` or a script that "cleans up" too much, can damage files far outside your project.

On Linux you'd put the agent in a container. On Windows that usually means Docker Desktop or WSL2. Both are heavy, and both need hardware virtualization, which some machines don't have. For example, Intel Macs running Windows through Boot Camp often have it locked off by the firmware. [docs/how-we-got-here.md](docs/how-we-got-here.md) tells that story.

yolobox-windows uses something Windows has always had: **separate user accounts and file permissions**. The agent runs as its own small, unprivileged Windows user. Windows itself then refuses any write outside the folders that user was given.

## How it works

```
 you: yolobox claude           (in D:\code\my-project)
   │
   ├─ 1. update Claude Code         ← runs as YOU (the sandbox can't change program files)
   ├─ 2. give user "yolo" write access to D:\code\my-project   (and only that)
   └─ 3. open a new console window running as "yolo":
            C:\yolobox\run.cmd claude  →  claude --dangerously-skip-permissions
                                            │
                                            └─ Windows checks every file access
                                               against "yolo"'s permissions
```

## What is controlled

The agent runs as the local user **`yolo`**, which is a standard (non-admin) account hidden from the sign-in screen.

| | The agent (user `yolo`) can… |
|---|---|
| ✅ | read and write the project folder you ran `yolobox` in, and its subfolders |
| ✅ | read and run the agents' program files, Node.js and Git (**read-only**: it can't change them) |
| ✅ | use its own profile (`C:\Users\yolo`) for its settings, logins and caches |
| ✅ | use the internet (the agents need it to reach their AI services) |
| ❌ | read or write **your user folder**: Documents, Desktop, Downloads, `.ssh`, your own agent logins, browser data… |
| ❌ | write to other drives that every user could normally write to (e.g. a `D:` data drive); the installer blocks those for `yolo` only |
| ❌ | change Windows, Program Files, or other users' files |
| ❌ | install system software or use admin rights (it isn't an administrator and can't approve UAC) |
| ❌ | change its own launcher (`C:\yolobox`) or the yolobox command |

**Be aware of what it does *not* stop:**

- **Network:** the agent can reach the internet and anything on your local network.
- **Screen, keyboard and clipboard:** the agent runs on your desktop, so it can read your clipboard (tested) and could, in principle, take screenshots or send keystrokes to your other windows.
- **Public spots on C:**: like any Windows user, `yolo` can write to world-writable places such as `C:\Users\Public` and temp folders, and create new folders at the root of `C:\`.
- **Reading public files:** files readable by all users, such as most of `C:\Program Files`, are readable by `yolo` too.
- **Your project:** inside the project folder the agent has full control. Use git, so you can review and undo what it did.
- **Remembered folders:** a folder stays open to `yolo` until you run `yolobox revoke` in it, or uninstall.

This is a **safety net against accidents**, not a security boundary against a determined attacker. For that, use a real virtual machine. Using it for work at a university or company? Read [Using it at a university or company](#using-it-at-a-university-or-company) first.

## Using it at a university or company

yolobox is a good safety net against **accidents** on a personal machine. It is **not** a privacy or compliance tool, and on its own it does not meet an institution's data-protection requirements.

**What it protects** (tested):
- **Your user folder:** documents, SSH keys, browser data and your own AI logins can't be read or changed.
- **Other drives:** a data drive like `D:` can't be written.
- **The system:** Windows, programs and other users' files can't be changed, and the agent has no admin rights.
- **Accidents:** damage such as a wrong delete command stays inside the project folder.

**What it does not address:**

1. **Your project goes to the AI provider.** Everything the agent reads in the project folder is sent to its vendor (Anthropic, OpenAI, Google, GitHub, …). This is the main privacy question, and no sandbox changes it. For personal, patient, research or confidential data, the provider must be approved by your institution. That usually means an institutional or enterprise account with a data-processing agreement. Under GDPR, this is decided by your data protection officer and IT, not by a tool.
2. **The network is open.** A manipulated agent, for example through instructions hidden in a file it reads (prompt injection), could send project data anywhere. It can also reach internal web services that need no login.
3. **The same desktop session.** The agent can read the clipboard, so copied passwords or IDs are visible to it. In principle it could also see the screen or type into your other windows.
4. **World-readable files.** Anything every user may read (e.g. `C:\Users\Public`, some program settings) is readable to it as well.
5. **IT policy.** Creating a local account on a managed laptop may not be allowed, and management tools (Intune, group policy) may block or remove it.
6. **Not a hard boundary.** A Windows security flaw could let a program escape a normal user account. There's also no audit log of what the agent did, apart from your git history.

**Recommendations for institutional use:**
- Use only AI services your institution approves, through institutional accounts.
- Keep sensitive data (personal, patient or confidential) **out of** folders you open with yolobox. Use test or anonymized data.
- Don't copy secrets to the clipboard while an agent is running.
- Ask IT before installing. The setup creates a local user account and changes folder permissions.
- For truly sensitive work, use stronger isolation provided by IT: a virtual machine, a remote development environment, or a separate machine with restricted network access.

## Supported agents

| Command | Agent | Started with | Updated before start with |
|---|---|---|---|
| `yolobox` / `yolobox opencode` | [opencode](https://opencode.ai) | `--standalone --auto` | `opencode upgrade` |
| `yolobox claude` | [Claude Code](https://docs.anthropic.com/en/docs/claude-code) | `--dangerously-skip-permissions` | `claude update` |
| `yolobox codex` | [Codex CLI](https://github.com/openai/codex) | `--dangerously-bypass-approvals-and-sandbox` | `codex update` |
| `yolobox gemini` | Gemini CLI (Google) | `--yolo` | `npm install -g @google/gemini-cli@latest` |
| `yolobox copilot` | GitHub Copilot CLI | `--allow-all-tools` | `npm install -g @github/copilot@latest` |
| `yolobox shell` | — | a PowerShell window as `yolo` (for logging in, testing, poking around) | — |

opencode, Claude Code and Codex are tested. Gemini CLI and Copilot CLI use their documented "approve everything" flags but haven't been tested with yolobox yet. Reports and fixes are welcome. Because agents rename options now and then, the installer checks each flag against the agent's own `--help` and warns you if it's missing.

What the flags mean:

- **opencode:** `--auto` approves its actions without asking. The installer also writes an "allow" setting into `yolo`'s opencode config. `--standalone` gives each window its own private server, which stops when you close the window. That avoids a port clash with your own opencode background service, and leftover servers can't lock opencode's files and block updates.
- **Claude Code:** the flag turns off its permission prompts. `DISABLE_AUTOUPDATER=1` is set inside the sandbox, because updates are done by you before each start.
- **Codex:** this turns off Codex's own approvals and its built-in sandbox. Nesting Codex's sandbox inside another user's session tends to fail, and yolobox already provides the boundary.

Only the agents found when you install are set up. Installed another one later? Run `install.ps1` again.

**Logins:** the sandbox has its own profile, so on first use each agent asks you to sign in once inside the yolobox window. This is deliberate: `yolo` can't read your own logins.

## Adding another agent

Any terminal agent can be added with one line in the `$Known` list in `install.ps1`:

```powershell
myagent = @{ names = 'myagent.cmd', 'myagent.exe'; flags = '--its-approve-everything-flag'; update = 'npm:@vendor/myagent' }
```

- **`names`**: the file names to look for on your PATH. npm-installed tools are `.cmd`; standalone ones are `.exe`.
- **`flags`**: what turns off the agent's own approval prompts. These are added every time yolobox starts it.
- **`update`**: either a word the agent understands, like `update` (runs `myagent update`), or `npm:<package>` (runs `npm install -g <package>@latest`). Leave it empty for no update.

Then run `install.ps1` again, and `yolobox myagent` works. Python tools (e.g. installed with pip or uv) also need their environment folder shared, so check them with `-DryRun` first.

## Requirements

- Windows 10 or 11, Home or Pro, with an account that can approve one UAC prompt.
- At least one supported agent, installed for your user.
- Node.js and Git, if your agents need them (the installer finds them).
- A project folder **outside** your user folder works best (e.g. `D:\code\...` or `C:\code\...`). A folder inside your user folder works too, as long as it's a project subfolder, not your whole Documents folder.

## Install

From a **normal** PowerShell window (not "Run as administrator"):

```powershell
git clone https://github.com/<you>/yolobox-windows.git
cd yolobox-windows
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Click **Yes** on the one UAC prompt, then open a new terminal.

What the installer does, step by step:

1. **Finds your agents** (opencode, Claude Code, Codex), plus Node.js and Git.
2. **Checks your drives.** A non-system drive whose root lets every user write gets a "deny write" rule, for `yolo` only. Other users are unaffected. This can take a while on big drives.
3. **Admin steps** (UAC):
   - creates the standard user `yolo` with a random 32-character password, and hides it from the sign-in screen;
   - applies the drive rules;
   - creates `C:\yolobox`, which you can change and `yolo` can only read and run.
4. **Saves the password** in `%USERPROFILE%\.yolobox\sandbox-cred.xml`, encrypted with Windows DPAPI so only your account can decrypt it. You never need to type it.
5. **Shares the agents' program folders read-only** with `yolo`. It refuses to share broad folders such as your whole profile or `.codex`, which holds your Codex login.
6. **Writes the launcher** `C:\yolobox\run.cmd` with the exact agent paths and flags.
7. **Installs the command** in `%USERPROFILE%\.yolobox\bin` and adds it to your PATH.
8. **Prepares `yolo`'s profile:** opencode "allow" config, and Git `safe.directory` (projects belong to you, not `yolo`).

Running it again is safe; it updates the existing setup.

Options: `-DryRun` (only show what would be done), `-SandboxUser name` (default `yolo`), `-LauncherDir C:\path` (default `C:\yolobox`, no spaces), `-NoDriveProtection`.

Tip: run `.\install.ps1 -DryRun` first. It lists the agents it found, the drives it would protect, and exactly which folders it would share read-only, without changing anything.

## Usage

```
yolobox                 opencode (default)
yolobox claude          Claude Code
yolobox codex           Codex CLI
yolobox shell           a PowerShell window as the sandbox user
yolobox revoke          take the sandbox user's access away from this folder
yolobox help
```

- **Extra arguments** go to the agent: `yolobox claude --resume`, `yolobox codex "fix the failing test"`.
- **`--no-update`** skips the update check: `yolobox claude --no-update`.
- **Refused folders:** yolobox won't open drive roots, your user folder, Documents/Desktop/Downloads themselves, Windows or Program Files. `cd` into a project first.
- **Window:** the agent opens in a **new console window** titled `yolobox <agent> - <folder>`.

## Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
```

One UAC prompt. It removes:
- `yolo`'s access to every project folder yolobox opened (they're remembered in `granted-folders.txt`), and to the agent folders;
- the drive rules;
- the `yolo` user and its profile, the sign-in-screen entry, and `C:\yolobox`;
- `%USERPROFILE%\.yolobox` and its PATH entry.

Your agents, your own logins and your projects are not touched.

## Troubleshooting

These were all hit while building this; the fixes are already built in.

| Symptom | Cause | Fix in yolobox |
|---|---|---|
| A window opens but you **can't type** in it (Windows 11) | Windows 11 hands new console windows to Windows Terminal, which can't take keyboard input for another user's process | it starts the window with `conhost.exe`, the classic console |
| `'C:\Users\First' is not recognized…` | a space in your user name split the command line | everything is started through `C:\yolobox\run.cmd`, a path without spaces |
| opencode: `port 28894 … already in use` | your own opencode background service already uses the port | opencode runs with `--standalone` (private server per window) |
| An update fails | that agent is still open in another yolobox window, so its files are locked | close it and run again; yolobox starts the current version anyway |
| An agent asks you to log in | the sandbox has its own profile | sign in once in the yolobox window (or in `yolobox shell`) |
| git: "dubious ownership" | the project belongs to you, not `yolo` | the installer sets `safe.directory=*` for `yolo` |

Two notes for anyone extending this:
- A command started as another user (`CreateProcessWithLogonW`) is limited to **1024 characters**. Keep long scripts in files.
- PowerShell's `Start-Process -Credential … -Wait` fails with *Access denied*, because you may not wait on another user's process. Poll for a result file instead.

## Files

```
install.ps1                   installer (run as yourself; asks for admin once)
uninstall.ps1                 reverses everything
src/yolobox.ps1, yolobox.cmd  the yolobox command
src/admin-setup.ps1           admin part of install (user, drive rules, launcher folder)
src/admin-uninstall.ps1       admin part of uninstall
src/sandbox-init.ps1          runs once as yolo to prepare its profile
docs/how-we-got-here.md       the full story: from "I want yolobox on Windows" to this
```

Installed on your machine:

```
%USERPROFILE%\.yolobox\config.json            agents, paths, flags (generated)
%USERPROFILE%\.yolobox\sandbox-cred.xml       yolo's password, DPAPI-encrypted for you only
%USERPROFILE%\.yolobox\granted-folders.txt    project folders opened with yolobox
%USERPROFILE%\.yolobox\bin\                   the yolobox command (on your PATH)
C:\yolobox\run.cmd                            launcher, runs as yolo (generated)
C:\Users\yolo\                                the sandbox user's profile
```
