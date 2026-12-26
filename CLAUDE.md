# Realtek APO Fix

PowerShell tool that stops the Realtek audio service (`RtkAudUService64.exe`) from writing
its APOs into the effects chain of non-Realtek audio endpoints, by denying that one
service write access to the endpoint's `FxProperties` key. Public on GitHub under MIT,
and used mostly by people who are not developers.

`README.md` explains the problem. Read `docs/INVESTIGATION.md` before proposing any new
theory of what makes the service write: six plausible ones have already been tested and
ruled out on a real machine, with the evidence.

## Files

- `Fix-RealtekAPO.ps1`: the whole tool, in one file of about 2,800 lines. It is the single
  source of truth, with no build step.
- `START-HERE.bat`: double-click launcher that only starts the `.ps1` next to it. The
  `.ps1` asks for elevation itself. No logic goes in the `.bat`.
  Its name differs from the script's on purpose: Windows hides extensions, and two files that look the
  same confuse people who are not developers.
- `tests/Validate.ps1`: static checks. **Run it after every change.**
- `tests/Launcher.ps1`: behaviour tests for the launcher, elevation and `-Language`, Windows only.
  Run it after changing the `.bat` or the entry point. It simulates elevation, so the real UAC
  prompt has to be tested by hand. `-WithTerminal` also opens the real Windows Terminal.
- `tests/Interface.ps1`: draws the screens with made-up devices and presses made-up keys, in both
  languages, from 40 to 160 columns. Everything that changes Windows is replaced. Run it after changing a screen; `-Show` prints them.
- `CHANGELOG.md` (Keep a Changelog), plus `README.md` and `README.pt-BR.md`, which must
  stay in step. The investigation is in `docs/`, in both languages.

## Validate

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate.ps1
```

This form works even when the execution policy blocks downloaded scripts. On Linux or
macOS, use `pwsh -File tests/Validate.ps1`. The validator parses the script without running it, so it is safe on any OS. It checks:
syntax; functions defined twice; calls to functions that no longer exist; every message
present in English and Portuguese with matching placeholders; message keys used but
undefined, or defined but unused; ASCII only; colors that some theme hides; and the version agreeing
across the script, its help block and CHANGELOG. A change is not done until it passes.

The validator cannot test registry behaviour. Anything that touches ACLs, ownership or
the MMDevices keys has to be run on Windows by the maintainer. Say what to run, and ask
for the output.

## Script layout, top to bottom

1. Comment-based help, then `param()`: `-Language` and the internal `-Relaunched`
2. `$script:Messages`: every user-facing string, as `'key' = @{ en = '...'; pt = '...' }`
3. `Get-Text` (aliased `T`), configuration constants, console helpers
   (`Read-List` is the engine of every menu and check box list),
   `Test-Administrator`, `Find-WindowsTerminal`, `Start-ElevatedProcess`, `Start-ElevatedCopy`
4. Privileges and ACLs: `Initialize-Privileges` (C# P/Invoke enabling SeTakeOwnership,
   SeRestore and SeBackup), `Set-KeyOwner`, `Edit-KeyAcl`, `Test-KeyWritable`,
   `Grant-KeyWriteAccess`, `Set-RegistryMultiString`, `Remove-RegistryKeyTreeForced`
5. Discovery: `Find-RealtekService`, `Get-ClsidOwner`, `Get-AudioEndpoints`,
   `Get-DeviceHint`, `Get-DeviceBus`, `Get-EndpointStateText`,
   `Show-EndpointTable` (everyday words), `Show-Endpoints` (technical, for bug reports)
6. One-endpoint operations: `Backup-Endpoint`, `Invoke-EndpointCleanup`,
   `Set-EndpointBlock`, `Remove-EndpointBlock`, `Get-BlockStatus`
7. Menu actions: `Select-Endpoints` (check boxes), `Show-ActionResult`, `Invoke-Diagnosis`, `Invoke-Cleanup`, `Invoke-Block`, `Invoke-Revert`,
   `Invoke-ServiceControl`, `Show-Backups`, `Show-About`, `Invoke-AudioRestart`
8. `Get-Verdict` (what is going on and which option to use), `Get-MenuRows`, `Read-Menu`,
   `Select-Language`, then the entry point and the menu loop

## Conventions

- Code, comments, identifiers, commits and CHANGELOG are in English. The interface is in
  English and Brazilian Portuguese, and only through `$script:Messages`: never put a
  user-facing literal in code. Every new key needs both languages and the same placeholders.
  The `.bat` cannot read that table, so its one message is in both languages.
- Portuguese strings are written without accents (`nao`, `servico`) because the file must
  stay ASCII. Windows PowerShell 5.1 reads a BOM-less script as ANSI.
- Main screens use everyday words ("problem", "output"). Terms such as endpoint, Render and CLSID
  belong in the technical details. Lines and symbols come from `[char]` codes, to stay ASCII.
- Screens adapt to the window. Write text with `Write-Line`, which wraps it, and keep a paragraph in
  a single message instead of cutting it by hand. Use `-NoWrap` for commands and paths, `Write-Field`
  for label and value, `Show-EndpointTable` for devices, and `Read-List` for choices: it returns
  `$null` when the screen has to be drawn again.
- A digit only moves to an option; ENTER confirms. Options keep their numbers between releases, and
  texts refer to them by name. Where ENTER would change something at once, start on "Back".
- Call `Clear-KeyBuffer` before asking, so that keys pressed during a slow step do not answer.
- Colors were measured in the 16 themes of Windows Terminal. Text uses `$script:TextColor`, the
  window's own color: `White` and `Gray` vanish in light themes. To stand out, only `Red`, `DarkGreen`,
  `DarkYellow` and `DarkCyan`. A selected row is `Black` on `White`. The validator checks this.
- Every option stays visible on the menu, which must fit in 25 lines. The user rejected a submenu.
- Symbols must exist in Consolas, Lucida Console and Courier New: the usual check mark does not.
- The target is Windows PowerShell 5.1, which is what users have. The script must also
  parse on PowerShell 7.
- `.gitattributes` keeps `.ps1` and `.bat` files on CRLF. Do not remove those lines.
- Every registry or ACL change keeps a way back: a `.reg` export before an endpoint is
  touched, the original owner saved to `original_owners.txt`, and "Undo the protection".
- The version lives in three places that move together: `$script:Version`, the `Version:`
  line in the help block, and the top `## [x.y.z]` of CHANGELOG.md. Use SemVer.

## Pitfalls this code has already hit

- **Single-element arrays unwrap.** `$x = Get-Something` turns a one-item array into a
  scalar. Indexing a string then yields characters (a lone CLSID came back as `{`), and in
  PS 5.1 `.Count` on a `[pscustomobject]` is `$null`. Always write `$x = @(Get-Something)`.
- **`Set-ItemProperty` and `Remove-Item` fail on endpoint keys** with "requested registry
  access is not allowed", even elevated. The provider opens keys with the whole KEY_WRITE
  mask, and these keys, owned by TrustedInstaller or SYSTEM, grant Administrators only part
  of it. Write through `[Microsoft.Win32.RegistryKey]` with exactly the rights needed (see
  `Set-RegistryMultiString`). Test writability with every right the change needs, not just
  `SetValue`.
- **Deleting a key needs DELETE on the key itself**, and child keys do not reliably inherit
  a grant made on the parent. Grant the whole subtree (`Grant-TreeFullControl`) first.
- **`{ ... }.GetNewClosure()` cannot be passed directly as an argument.** Assign it to a
  variable first.
- **Vendor lookup.** Some APOs, THX Spatial Audio among them, are not under `HKCR\CLSID`.
  `Get-ClsidOwner` also checks PackagedCom and `AudioEngine\AudioProcessingObjects`.
- **A script parameter and `$script:` share variables.** At script level `$Language` is
  `$script:Language`, so the default overwrote the parameter and `-Language` was ignored up to
  v1.1.1. Read `$requestedLanguage` instead. Names are case-insensitive too.
- **Windows Terminal splits its command line at every `;`**, even inside quotes. Escape it as `\;`.
- **The "runas" verb of `.bat` files breaks on parentheses.** It runs `cmd /C "%1"`, which fails
  in a folder like `Fix-RealtekAPO (1)`. That is one reason the `.ps1` elevates itself.
- **Elevated programs do not see the user's network drives.** `Resolve-NetworkPath` turns `Z:\` into
  its network path. A file that cannot be opened sets no `$LASTEXITCODE`: check `$?` too.
- **Text length is not text width.** Chinese, Japanese and Korean characters take two columns. Use
  `Get-TextWidth` and `Format-Cell` for device names, or the lists cannot redraw in place.
- **The Realtek service is not always running.** It runs at startup and at other moments, so
  "stopped" is normal: never treat it as a problem or as a sign that something is pending.
- **`sc.exe` output is localized.** Read service settings from
  `HKLM\SYSTEM\CurrentControlSet\Services\<name>` instead.
- **Inactive endpoints** (DeviceState 2, 4 or 8) can be contaminated too. Anything that
  reports contamination must also let the user act on it.
- **Endpoint GUIDs change** when Synapse recreates the device, and blocks are tied to the GUID.
- **Slicing code out between two function headers** can delete whatever else sat between
  them. That once removed `Grant-KeyWriteAccess`. The script still parsed, and only the
  validator's "every command it calls exists" check caught it.

## Releases (Gitflow)

- Work happens on `develop`, or on `feature/*` branches off it. `main` only receives
  tested releases.
- To release: merge `develop` into `main` with `--no-ff`, tag `vX.Y.Z`, then push `main`,
  `develop` and the tag. Merge `main` back into `develop`. Then run
  `gh release create vX.Y.Z --title "Realtek APO Fix vX.Y.Z"` with
  `Fix-RealtekAPO.ps1` and `Fix-RealtekAPO.zip` attached. The `.zip` holds the `.ps1` and the
  `.bat`, and its name never changes, because the READMEs link to it:
  `Compress-Archive -Path START-HERE.bat, Fix-RealtekAPO.ps1 -DestinationPath ..\Fix-RealtekAPO.zip`
- Commit messages use Conventional Commits, in English and ASCII. Write each message to a
  file and commit with `git commit -F`.
- When giving the maintainer commands, put one per line in separate blocks: pasting
  several lines into PowerShell runs them before he means to.
- Never push, tag, merge into `main` or publish a release without the maintainer saying so.
