# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/), and the
project uses [Semantic Versioning](https://semver.org/).

## [1.2.0] — 2026-12-26

### Added
- **The script asks for administrator rights itself** and reopens in an elevated
  window, instead of only explaining how to do it. The window is in Windows
  Terminal when it is installed, otherwise in the classic PowerShell console.
- **`START-HERE.bat`, to open the tool with a double-click.** It also avoids
  the "not digitally signed" error of downloaded scripts, bypassing the execution
  policy for that one process only.
- Releases now include `Fix-RealtekAPO.zip`, with the launcher and the script.
- The menu starts by saying whether any device has the problem, and the option
  that solves it starts selected.
- Fixing and cleaning end by reading the devices again and saying how many are
  really protected or clean.

### Changed
- **New interface.** Options are chosen with the arrow keys and ENTER, and the
  devices with check boxes. The numbers are the same as before, and a line below
  the options explains the selected one.
- Options have new names, in everyday words: "Diagnose" is now "See my devices",
  "Apply block" is "Fix and protect" and "Revert block" is "Undo the protection".
- Devices are shown in a table, with those already protected marked. The
  technical details, needed in bug reports, open with the D key.
- The screens adapt to the width of the window: text wraps at words, and tables
  become short blocks when there is no room. The menus and the device lists
  redraw themselves when the window is resized.
- Colors were chosen to be readable in every Windows Terminal theme, light ones
  included.

### Fixed
- `-Language` was ignored, and the language was never asked: the tool always
  started in English. The parameter shared its variable with the current language
  and was overwritten by the default.

## [1.1.1] — 2026-12-26

### Fixed
- **Contaminated endpoints of disconnected devices could not be fixed.** The
  menu and the diagnosis counted them, but cleaning and blocking listed active
  endpoints only. Inactive endpoints that are contaminated are now listed too,
  marked with their state; inactive ones that are clean stay out, so the list
  is not buried in stale entries.
- Blocks on inactive endpoints are now counted and shown.
- The service SID setting was printed as raw `sc.exe` output, in the system
  language regardless of the interface language. It is now read from the
  registry and shown localized, with a warning when it is not enabled.
- Bluetooth hands-free endpoints were shown with no device at all, only as
  "Headset". They are now recognised as Bluetooth.
- The menu and the diagnosis kept showing the service state read at startup, so
  the service still appeared as running after blocking had stopped it. The state
  is now read each time it is shown.

### Added
- Endpoint states are named — unplugged, not present, disabled — instead of a
  number, and the diagnosis shows the device and state of each contaminated
  endpoint, with a note explaining what an inactive one means.
- Endpoints are shown with the real name of their device next to the bus, for
  example `USB Razer 0555 - Razer BlackShark V2 Pro`.

## [1.1.0] — 2026-09-29

### Added
- **`[9] Restart Windows audio`** — reloads the effects chain so changes take
  effect without rebooting. Also offered at the end of cleaning and blocking.
- The diagnosis, cleaning and blocking screens now list every CLSID in the
  effects chain with its vendor and the DLL behind it, which makes bug reports
  actionable and names effects the vendor map does not recognise.
- Vendor detection now also looks in the packaged COM catalog (MSIX / Store
  apps) and in the Windows APO catalog (`AudioEngine\AudioProcessingObjects`).
- Version shown under the menu banner.
- When a registry write fails, the owner and access rules of the key are
  printed in the same run.

### Fixed
- **Cleaning failed with "requested registry access is not allowed"** on
  endpoints that had never been touched by hand. The keys are owned by
  TrustedInstaller or SYSTEM and often grant Administrators read access only;
  cleaning now takes ownership and obtains write access first, and writes
  through the registry API directly instead of `Set-ItemProperty`, whose
  provider requests broader rights than are granted.
- **A single CLSID in a property was read as a string**, so indexing it yielded
  characters. Harmless in the cases observed, but a lone non-Realtek CLSID
  could have been written back as `{`. Chains are now always handled as arrays.
- The device count printed as `{0}` on Windows PowerShell 5.1 when one device
  was selected.
- Vendor lookup read the COM server path unreliably, reporting known vendors
  as Unknown.

### Changed
- Removing the CAPX subkey is now described as optional and cosmetic, and a
  failure to remove it is reported as a note rather than an error. The key
  holds only metadata, the service recreates it on every run, and the block is
  what keeps the effects chain clean.

## [1.0.0] — 2026-09-17

First public release.
