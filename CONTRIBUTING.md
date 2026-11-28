# Contributing to JAMBOREE

JAMBOREE is maintained in spare time. Reports that someone else can reproduce get fixed much faster than
"it doesn't work".

## Reporting a bug

1. Run **JAMBOREE Doctor**, either with the button or from a terminal in the JAMBOREE folder:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\JAMBOREE.ps1 -Headless 1 -Command JamboreeDoctor
   ```

2. Open a bug report and paste the Doctor output, plus the log lines around the failure.
3. Say which button you clicked, and whether it also fails in a fresh, empty folder.

You can replace your Windows user name in paths before posting. Never post API keys, Burp project files,
captured traffic or private APKs. For security problems, see [SECURITY.md](SECURITY.md).

## Sending a change

- Keep a pull request to one fix or feature, so it can be reviewed and reverted on its own.
- Run the same check GitHub runs on every push, on Windows PowerShell 5.1 (what "Run with PowerShell" uses):

  ```powershell
  powershell -ExecutionPolicy Bypass -File .github\scripts\Check-Jamboree.ps1
  ```

  It fails if `JAMBOREE.ps1` doesn't parse, reads as different code when read as Windows-1252 (so avoid characters
  such as em dashes and emoji in strings), or if a button runs a function that doesn't exist.
  `Test-Jamboree.ps1` and `Test-Headless.ps1` in the same folder run the real code (downloads and checksums,
  updates, the release cooldown, `-Command`, and a headless run). To test a function, add its name to
  `$functionNames` in `Test-Jamboree.ps1`: it is cut out of `JAMBOREE.ps1`, so the tests run the shipped code.
- Click the buttons you changed on a real Windows machine and say so in the pull request.

## Conventions in JAMBOREE.ps1

- **Downloads:** for a GitHub release, use
  `$asset = Get-GitHubReleaseAsset -Repo "owner/name" -Like "pattern"`, then
  `downloadFile $asset.Url $file $asset.Sha256`. For anything else, pass the publisher's SHA-256 to
  `downloadFile` when one exists.
- **pip and npm installs:** use `Install-PythonPackage` for pip, and add `$(Get-NpmCooldownArgs)` to npm install
  commands, so the release cooldown applies. Pin an exact version only on purpose.
- **Servers:** make anything that listens on a port bind to `$Global:BindHost` (127.0.0.1 unless the user
  sets `JAMBOREE_BIND_HOST`), never to `0.0.0.0`.
- **Changes outside the JAMBOREE folder:** avoid them. If one is needed, add it to the table in
  [SECURITY.md](SECURITY.md) with how to undo it.
- **Destructive actions:** ask first (skip the prompt when `$Global:NOGUI` is set), and save a backup when
  there is something to restore.
- **Write-Message:** log what happens, with `-Type INFO`, `WARNING` or `ERROR`. Name the button that fixes a
  problem when you can.
