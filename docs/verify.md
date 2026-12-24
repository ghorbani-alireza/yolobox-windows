# Verify Yolowin

Use a disposable project on a local NTFS drive and a non-sensitive test file in a private folder of your regular profile.

1. Open two installed agents and check that each console accepts input and has its own taskbar icon.
2. Run `yolowin shell`. Use `whoami` to check the sandbox account, create a file in the project, and try to read your private test file. Expect the project write to succeed and the private read to be denied.
3. In the sandbox shell, start a background process and note its ID.

   ```powershell
   (Start-Process "$env:SystemRoot\System32\ping.exe" -ArgumentList '-t','127.0.0.1' -WindowStyle Hidden -PassThru).Id
   ```

4. Close the sandbox window with **X**. In the original terminal, run `Get-Process -Id <ID> -ErrorAction SilentlyContinue` with the recorded ID. Expect no process. Repeat using `exit` in the sandbox shell.
5. In the original terminal, run `yolowin revoke` in the disposable project. Check `icacls .` to confirm the direct sandbox grant was removed.

If you test on another computer, record the Windows build and the agent versions.
