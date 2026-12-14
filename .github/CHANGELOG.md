# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

---

## [5.6] - 2026-12-14

### Fixed
- winget bloatware removal matched any part of a name, so `Outlook` or `Remote Desktop` could reach classic Outlook (Microsoft 365 Apps), Remote Desktop Manager and similar tools. Removal now uses `$script:WingetRemovalApps`: the name only finds candidates, a package is removed only if its winget ID is on the list, always by exact ID, and only after `winget list --id <id> --exact` shows that ID belongs to exactly one installed app with a matching name (winget has listed Microsoft Edge under the `Microsoft.Teams` ID)
- winget bootstrap installed the App Installer bundle without its dependencies, which fails on fresh 21H2/22H2 and LTSC images and fell through to the PSGallery repair step. It now installs the release's `DesktopAppInstaller_Dependencies.zip` frameworks for the machine's architecture (x64, ARM64 or x86) first

### Added
- Mail and Calendar (`microsoft.windowscommunicationsapps`) removed: support ended December 31, 2024 and it no longer syncs; still preinstalled on Windows 11 21H2-23H2 images
- Cortana (`Microsoft.549981C3F5F10`) removed: the standalone app was deprecated in 2023 and still ships on pre-24H2 images
- Policies (Pro, Enterprise and Education; Home ignores them and the log says so): legacy Copilot sidebar off for every profile (`TurnOffWindowsCopilot`, Windows 10 21H2+ / Windows 11 22H2-23H2), Teams Chat icon removed (`ChatIcon` = 3, Windows 11 21H2+), Widgets off (`AllowNewsAndInterests` = 0, Windows 11 21H2+), Recall removed (`AllowRecallEnablement` = 0, Windows 11 24H2+). Builds without a setting skip it
- App Installer is provisioned for all users (`Add-AppxProvisionedPackage` with the release license) after a bootstrap, so accounts that sign in later get winget
- Log, HTML report and JSON report show the Windows release (e.g. `23H2`), update revision (UBR) and architecture (`x64`, `arm64`, `x86`); ARM64 is read from `Win32_Processor`, so it is correct even under x64 emulation
- Opt-in structured run reports (#24): `-StructuredReportDirectory <path>` writes a paired JSON and CSV file per run (schema v1) next to the existing log and HTML report; an unwritable folder logs a warning without changing the exit code
- Technician cases (#25): `-CaseRoot` and `-CaseId` record a schema-versioned deployment result through `toolkit/PNWC.Toolkit.psm1`; the script refuses to run in WinPE/WinRE (MiniNT marker) before any configuration or logging; `tests/Invoke-CaseContractTests.ps1` checks both without provisioning
- Tests: winget removal never uses names, leaves unrelated matches alone and refuses an ID that winget reports for two apps; removal list ID checks; row parsing; new Appx patterns; report fields

### Changed
- `Remove-WingetApps` takes `-Apps` (name plus ID patterns) instead of `-AppPatterns`
- The JSON run report adds `OsUbr`, `OsRelease` and `OsArchitecture`; the CSV columns are unchanged

### Known limitations
- Not yet run on hardware; see the PR for what still needs a test pass
- Microsoft documents the `Windows Chat` policy key but not its value name; `ChatIcon` comes from community references
- `AllowRecallEnablement` = 0 deletes any saved Recall snapshots and needs a restart to finish
- A winget row whose ID is cut short (very narrow console) is skipped by the winget pass; Store editions are still removed by the Appx pass

## [5.5] - 2026-11-28

### Fixed
- winget uninstall: `--disable-interactivity` was splatted from an unwrapped string, so PowerShell passed it one character per argument and every bloatware uninstall failed with an argument error on current winget
- winget uninstall: broad names (`Xbox`, `Teams`, `Microsoft Family`) hit `0x8A150015` (multiple matches) and nothing was removed; each match is now uninstalled by exact ID
- Store app removal: packages are deprovisioned before removal (so new users don't get them back), bundles are removed as bundles, all users are covered with a per-user fallback, and `NonRemovable` packages are reported as protected instead of failing
- Teams AppX patterns matched neither package; now `*MSTeams*` and `*MicrosoftTeams*`
- A missing winget aborted the whole run; removal and configuration now always run and only app install/update is skipped (exit code `2`)
- winget is found in the App Installer package folder when the per-user `winget` alias is missing (script run from a different admin account)
- `Set-ExecutionPolicy` printed a red error when execution policy is set by Group Policy
- Home edition was detected from the localized OS caption; the registry `EditionID` is used now
- OneDrive is stopped before its uninstaller runs
- Script is plain ASCII so Windows PowerShell 5.1 can't misread characters in the BOM-less file

### Added
- Sponsored/consumer app removal: LinkedIn, Facebook, Messenger, Instagram, WhatsApp, X/Twitter, TikTok, Spotify, Disney+, Netflix, Hulu, Prime Video, Amazon, Candy Crush and other King games, Shazam, Duolingo, Pandora, Flipboard, Viber, Photoshop Express, Store McAfee, Dropbox OEM, and Microsoft News, Weather, Solitaire, Tips, Get Help, Feedback Hub, Office hub, Xbox app and Windows 10 extras
- Reinstall prevention: sponsored installs and suggestions turned off for every existing profile and the Default profile (new users), OneDrive auto-setup removed for new users, `CloudContent` consumer-experience policies written (honoured on Enterprise/Education only)
- Legacy mode for Windows 10 before 1809, Windows 8.1 and Windows 7 SP1 (WMF 5.1): removal and configuration run, app install/update is skipped; cmdlets and parameters are detected at run time
- Tests: winget table parsing, multiple-match uninstall arguments, the removal list (never matches Store, Calculator, Photos, Terminal, App Installer, etc.), ASCII-only script, execution-policy guard

### Changed
- The Store app removal list is one editable array, `$script:AppxRemovalPatterns`
- Patterns that aren't installed are reported as one summary row instead of one row each

### Known limitations
- Windows 11 Home/Pro promotional Start pins for new users are not packages and can't be uninstalled; Microsoft's policy to remove them is Enterprise/Education only
- Consumer McAfee products whose uninstaller isn't silent still need MCPR

## [5.4] - 2026-11-17

### Fixed
- McAfee removal: MSI uninstall strings got `/S /quiet` appended, which `msiexec` rejects with a hidden usage dialog — the run hung indefinitely. MSI entries now use `/X{GUID} /qn /norestart`, `QuietUninstallString` is preferred, uninstalls time out after 20 minutes, and real exit codes are checked (`3010`/`1641` = success + restart, `1605` = already gone)
- Winget bootstrap: an outdated winget was re-registered at the same old version and treated as fixed; the version is now re-checked after every step, `Repair-WinGetPackageManager` is tried as a last resort, and an un-upgradable winget runs in compatibility mode (no 1.4+ flags) instead of failing every install
- Package ID resolution no longer reports "ID not found" when `winget show` failed for another reason (offline, source error) — the install now surfaces the real error
- `0x8A150102` (install in progress) and `0x8A150008` (download failed) are retried
- Bloatware removal: `0x8A15010A` (restart required) was treated as "not installed"; restart-to-finish uninstalls are now OK + restart flag; the `winget list` exit code is used so nothing-installed patterns skip the uninstall attempt
- Appx / capability counters only count removals that actually succeeded; protected system packages (`0x80073CFA`) are reported as skipped
- HTML report showed version 5.2 and install counters during update runs
- `DeployWorkstation.bat` printed `(none - full run` and a blank line for option 1 (unescaped parenthesis)
- CI: every run failed before testing (`-OutputFormat` is not a Pester 5 parameter); test file fixed for Pester 5 discovery rules

### Added
- `-NoPause` switch for unattended runs; both launchers pass it and pause themselves
- Exit codes: `0` success, `2` completed with warnings, `1` critical error; the `.bat` launcher reports each
- Log and HTML report fall back to `%ProgramData%\DeployWorkstation` when the script folder is read-only
- Unit tests (run against the script's real functions with a fake winget) for exit-code tables, ID resolution, retries, uninstall-string parsing, bloatware exit handling and the HTML report; CI now also runs under Windows PowerShell 5.1

### Changed
- `Get-AppxProvisionedPackage` is enumerated once per run instead of once per pattern (faster bloatware phase)
- Install/update retry loops share one helper (`Invoke-WingetWithRetry`)

---

## [5.3] - 2026-08-18

### Fixed
- `.NET Framework` winget ID corrected to `Microsoft.DotNet.Framework.Runtime` (with fallback)
- Reboot exit codes `0x8A150109` / `0x8A15010A` were misclassified as network errors and retried
- Exit-code hex comments corrected against winget's `returnCodes.md`
- `--exact` and `--disable-interactivity` added to winget install/upgrade
- Update mode counted not-installed apps as failures

### Added
- Package ID auto-resolution (primary ID → fallback IDs → `winget search`)
- `--include-unknown` on upgrades; `winget source update` before retrying hash mismatches

---

## [5.2] - 2026-06-22

### Fixed
- `QuickStart.cmd` — all 4 menu options passed `-ConfigFile`, a parameter that doesn't exist in the script; rewrote to use the actual `-SkipBloatwareRemoval`, `-SkipAppInstall`, `-SkipSystemConfig`, and `-UpdateApps` flags
- `QuickStart.cmd` — `goto start` on invalid input crashed cmd.exe because no `:start` label existed; fixed by adding the label
- `tests/DeployWorkstation.Tests.ps1` — test asserted `DeployWorkstation.cmd` exists (it never did), causing permanent CI failure; changed to `QuickStart.cmd`
- `.github/workflows/test-powershell.yml` — `upload-artifact@v3` was deprecated and removed by GitHub; upgraded to `@v4`
- `DeployWorkstation.ps1` — `winget --version` can output multiple lines; casting an array to `[Version]` threw silently, bypassing the minimum-version check; fixed with `Where-Object | Select-Object -Last 1`

### Changed
- `DeployWorkstation.ps1` — `Set-ExecutionPolicy` moved from mid-script (line 529) to line 26, immediately after global preferences, so the policy is set before any function definitions run
- `DeployWorkstation.ps1` — removed unused `$script:IsWin11` variable
- `DeployWorkstation.ps1` — `Export-HtmlReport` now uses the cached `$script:OsInfo` instead of calling `Get-CimInstance Win32_OperatingSystem` a second time
- `.NET` runtime targets updated: removed EOL .NET 6 and .NET 7; kept .NET Framework 4.8; added .NET 8 Desktop Runtime (LTS, supported through November 2026) and .NET 10 Desktop Runtime (LTS, supported through November 2030)

---

## [5.11] - 2026-01-20

### Added
- `-UpdateApps` switch — upgrades already-installed managed apps in-place; safe to re-run on existing machines
- Startup banner with PNWC ASCII art, version header, computer name, and log path

---

## [5.1] - 2025-11-01

### Added
- Winget auto-bootstrap — detects missing or outdated winget and installs App Installer automatically (BITS download with WebClient fallback)
- Retry logic for transient network errors during app installation (2 retries, 10-second delay)
- Windows Update guard for capability removal — skips `Get-WindowsCapability` when `wuauserv` is disabled to avoid misleading SKIPPED results
- OEM OneDrive removal — handles OneDrive embedded in `System32\SysWOW64\OneDriveSetup.exe` (missed by Appx removal)
- Windows edition awareness — detects Home vs. Pro/Enterprise and logs a warning when writing policy-only registry keys that have no effect on Home

---

## [5.0] - 2025-09-01

### Added
- Two-tier `Write-Progress` console progress bars (ID 0 = overall deployment, ID 1 = current phase child bar)
- Embedded `en-US` and `es-ES` localization via `$script:Strings` hashtable and `T()` helper; locale auto-detected from `Get-Culture`
- `ConvertTo-HtmlSafe` function for safe HTML encoding of exception messages and paths in the report

### Changed
- Merged all prior modular `.psm1` files back into a single `DeployWorkstation.ps1` for simpler USB/standalone deployment

---

## [4.x and earlier] - 2025-06-16

### Added
- Initial release: zero-touch Windows 10/11 workstation provisioning
- UWP bloatware removal via `Get-AppxPackage` / `Remove-AppxPackage` (all users + provisioned)
- Win32/MSI enterprise software removal via winget and registry uninstall strings (McAfee)
- Windows Capabilities removal via `Get-WindowsCapability` / `Remove-WindowsCapability`
- Standard app installation via winget (`$script:ManagedApps` array)
- Self-elevating `.bat` launcher with UAC prompt
- Centralized logging (`Write-Log`) to both console and `.log` file
- Dark-themed HTML report with system info, summary counters, and full event log
- PS Core detection — relaunches in Windows PowerShell 5.1 automatically
- `#Requires -RunAsAdministrator` guard
