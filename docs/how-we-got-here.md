# How we got here

This is the full story of how yolobox-windows came about, including the dead ends. It explains why it works the way it does, and it may save you time if you try a different route on your own machine.

## The goal

On Linux, `yolobox` runs an AI coding agent inside a container. The agent can run with its approval prompts turned off ("yolo mode"), but it can only touch the project folder.

The goal was the same thing on a Windows laptop, with three wishes:

- **light:** little RAM and disk, fast to start;
- **sandboxed to the folder** you call it in;
- **the same command name**, so switching between Linux and Windows isn't confusing;
- and support for **opencode** (the default), **Claude Code** and **Codex**.

## Attempt 1: WSL2 + bubblewrap (the "real Linux" route)

The first plan copied the Linux approach as closely as possible, without Docker Desktop, which is too heavy:

1. Install a small Linux (Debian) in WSL2.
2. Cap it in `.wslconfig`: at most 2 GB RAM, give memory back when idle, shut down after 2 minutes of inactivity.
3. Install `bubblewrap`, a ~100 KB tool that runs a program in a sealed-off view of the file system.
4. Write a `yolobox` script: mount the whole system read-only, hide the home folder, bind only the current project (plus each agent's config folder) writable, then start the agent.

Expected cost: about 1–1.5 GB of disk and up to 2 GB of RAM, only while running.

**It failed at step 1:**

```
WSL2 is unable to start since virtualization is not enabled on this machine.
Error code: Wsl/.../HCS_E_HYPERV_NOT_INSTALLED
```

## The blocker: virtualization locked off by the firmware

The laptop was a **2014 MacBook Pro (Intel i7-4850HQ) running Windows 11 through Boot Camp**, with macOS removed. Two things were missing:

1. **The Windows feature "Virtual Machine Platform".** This was easy: `wsl --install --no-distribution` in an admin PowerShell, then a restart.
2. **Intel VT-x in the CPU.** After the restart, Windows still reported:
   ```
   HypervisorPresent:              False
   VirtualizationFirmwareEnabled:  False
   ```

On many Intel Macs, the firmware leaves VT-x **locked off** when it starts Windows directly. Nothing running inside Windows can unlock it, not even as administrator. Macs have no BIOS setup screen where you could switch it on. The usual fixes all need macOS:

- update macOS, which also updates the Mac's firmware, or
- start macOS and choose "Restart in Windows" (a warm restart that keeps VT-x on).

macOS had been removed, so neither was possible.

## Attempt 2: rEFInd with `enable_and_lock_vmx`

[rEFInd](https://www.rodsbooks.com/refind/) is a boot manager that runs **before** Windows. Its config has an option made for exactly this case:

```
# Enable VMX bit and lock the CPU MSR if unlocked.
# On some Intel Apple computers, the firmware does not lock the MSR 0x3A.
# The symptom on Windows is Hyper-V not working ...
enable_and_lock_vmx true
```

It was installed from Windows, following rEFInd's own "Installing rEFInd Manually Using Windows" steps:

1. Back up the boot settings (`bcdedit /export`).
2. `mountvol R: /S` to open the hidden EFI system partition.
3. Copy a trimmed 64-bit rEFInd (1.4 MB) to `R:\EFI\refind`, with `enable_and_lock_vmx true`, `timeout 3` and `default_selection Microsoft`.
4. `bcdedit /set "{bootmgr}" path \EFI\refind\refind_x64.efi`.

**Result: the Mac went straight to Windows, without showing rEFInd.** Mac firmware doesn't follow Windows' boot-manager setting, so rEFInd never ran and VT-x stayed off.

The next step would have been to replace the firmware's fallback boot file `\EFI\Boot\bootx64.efi` with rEFInd. That was judged too risky without a Windows recovery USB at hand: the Option-key escape points to the same file, so a failure would have needed external media to repair.

**Everything was reverted:**
- the boot path restored exactly from the backup (`\EFI\Microsoft\Boot\bootmgfw.efi`);
- `\EFI\refind` deleted;
- Virtual Machine Platform disabled again;
- `.wslconfig` removed.

## The pivot: a separate Windows user instead of a VM

Without virtualization, there's no container or VM. But Windows has always had **user accounts with file permissions**, enforced by the kernel. So:

- create a standard, hidden local user, `yolo`;
- give it write access only to the project folder, at the moment you run `yolobox` there;
- run the agent **as that user**.

Your own profile is private by default (only you, SYSTEM and Administrators can access it), so `yolo` can't read your documents, keys or logins. It's not as tight as a container, since the network stays open and a few world-writable spots on C: remain. But it costs almost nothing, needs no hardware support, and starts instantly.

## Things we discovered on the way, and how each is handled

**1. The second drive was writable by everyone.** The `D:` data drive (Documents, Pictures and so on) had `Authenticated Users: Modify` at its root, so *any* local user could change those files, including a new sandbox user. This is common for extra drives.
→ The installer finds such drives and adds a **deny-write rule for `yolo` only** on the drive root. Project folders still work: the explicit "allow" on the project folder takes priority over the inherited deny from the drive root.

**2. Don't copy the agents; share them read-only.** Copying would have cost about 850 MB (Codex 530 MB, Claude Code 313 MB). Instead, `yolo` gets **read & execute** on the agents' program folders. That also means updates you install are used by the sandbox immediately.

**3. Codex's `bin` folder is a junction.** It points to `%USERPROFILE%\.codex\packages\standalone\current\bin`. Sharing only `...\Codex\bin` wasn't enough; the target had to be shared too. Only `packages\standalone` is shared, **not** all of `.codex`, which contains `auth.json` (your Codex login). A test confirmed `yolo` can run Codex but can't read that file.

**4. You can't wait on another user's process.** `Start-Process -Credential ... -Wait` fails with *Access is denied*. → yolobox polls for a result file instead.

**5. 1024-character limit.** Commands started as another user (`CreateProcessWithLogonW`) can be at most 1024 characters. A Base64-encoded setup command failed with *The parameter is incorrect*. → Setup logic lives in script files.

**6. opencode's port clash.** opencode runs a background service on a fixed port (28894). The user's own opencode already had it, so the sandbox's opencode failed with *port already in use*. → opencode is started with `--standalone`, a private server per window. Bonus: no leftover background server keeps opencode's files locked, so updates aren't blocked.

**7. The window that couldn't be typed into.** On Windows 11, new console windows are handed to Windows Terminal. For a process belonging to another user, that handoff produced a window that showed up but never received keyboard input. → yolobox starts `conhost.exe`, the classic console, explicitly.

**8. A space in the user name.** Paths like `C:\Users\First Last\...` got split when passed through `conhost.exe → cmd.exe /k "..."`, giving `'C:\Users\First' is not recognized`. → All agent paths now live inside a generated launcher, `C:\yolobox\run.cmd`, and the command line only contains that space-free path. The launcher folder is locked so `yolo` can run it but not change it (by default, anyone can modify folders created at the root of `C:`).

**9. Updates can't happen inside the sandbox.** `yolo` can only read the agents' files, so the agents' self-updates fail there. → `yolobox` runs the agent's own update command (`opencode upgrade`, `claude update`, `codex update`) **as you**, before opening the sandbox. It takes 2–3 seconds when nothing is new. Claude Code's auto-updater is turned off inside the sandbox (`DISABLE_AUTOUPDATER=1`).

**10. Approval flags.** `--dangerously-skip-permissions` for Claude Code, `--dangerously-bypass-approvals-and-sandbox` for Codex (its own Windows sandbox doesn't nest well inside another user's session), and for opencode both its `--auto` flag and an "allow" permission config (belt and braces).

**11. Git ownership.** Projects belong to you, not `yolo`, so Git refuses with "dubious ownership". → `safe.directory=*` in `yolo`'s Git config.

## Verified behaviour

Tested as the `yolo` user from a throwaway project folder:

| Check | Result |
|---|---|
| write inside the project folder | allowed |
| write elsewhere in the real user's profile | blocked |
| list the real user's Documents | blocked |
| write to `D:\` and `D:\Documents` | blocked |
| read the real user's `.codex\auth.json` | blocked |
| change `C:\yolobox\run.cmd` | blocked |
| run opencode, Claude Code, Codex | works |

## Cost, in the end

- **Disk:** the `yolo` profile (~100–300 MB), plus a few KB of scripts.
- **RAM:** nothing extra beyond the agent itself.
- **Startup:** about a second, plus 2–3 seconds for the update check (skip it with `--no-update`).
- **Changes to Windows:** one hidden local user, a few permission entries, one PATH entry. All of it is reversible with `uninstall.ps1`.
