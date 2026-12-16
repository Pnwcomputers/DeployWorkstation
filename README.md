# 🚀 DeployWorkstation
## *Automated Application Setup, Bloatware Removal & Updating Utility for Windows 10/11 Computers*

<p align="center">
  <img src="assets/deployworkstation.png" alt="A PowerShell-based, automated provisioning solution that transforms a Windows 10 or Windows 11 workstation deployment process into a single plug-and-play operation." width="600"/>
</p>

![Automation Level](https://img.shields.io/badge/Automation-Zero%20Touch-green)
![Windows Support](https://img.shields.io/badge/Windows-10%20%7C%2011-blue)
![Latest Release](https://img.shields.io/github/v/release/Pnwcomputers/DeployWorkstation)
![PowerShell Version](https://img.shields.io/badge/PowerShell-5.1%2B-blue)
![Enterprise Ready](https://img.shields.io/badge/Enterprise-Ready-purple)
![GitHub issues](https://img.shields.io/github/issues/Pnwcomputers/DeployWorkstation)
![Maintenance](https://img.shields.io/badge/Maintained-Yes-green)
<img src="https://img.shields.io/github/downloads/Pnwcomputers/DeployWorkstation/total.svg">

### **Zero-Touch Windows Workstation Provisioning & Maintenance Toolkit**

A PowerShell-based, automated provisioning solution that transforms Windows 10 & 11 workstation deployment from a 30-step manual process into a single "plug-and-play" operation. Whether you're imaging bare metal, cleaning up an existing PC, or running routine maintenance on already-deployed machines, DeployWorkstation handles bloatware removal, essential application installation, and in-place app upgrades.

---

# 📌 Version 5.6

## 🪟 Windows 11 Release Compatibility in v5.6

| # | Area | Issue | Fix |
|---|------|-------|-----|
| 1 | winget uninstall | Names were matched anywhere in an app's name, so `Outlook` or `Remote Desktop` could reach classic Outlook or Remote Desktop Manager. | A package is removed only when its winget ID is on the list, by exact ID, after a check that the ID belongs to exactly one matching app. |
| 2 | Mail and Calendar | Support ended Dec 31, 2024 and it no longer syncs, but 21H2-23H2 images still ship it. | Removed with the other Store apps. |
| 3 | Cortana | Deprecated in 2023, still on pre-24H2 images. | Removed with the other Store apps. |
| 4 | Copilot sidebar and Chat icon | Not apps, so package removal can't touch them on 21H2-23H2. | `TurnOffWindowsCopilot` per profile and `ChatIcon` = 3 (Pro and up). |
| 5 | winget bootstrap | App Installer was installed without its dependencies, which fails on fresh 21H2/22H2 and LTSC images. | Dependencies for the machine's architecture installed first; App Installer provisioned for all users. |
| 6 | 24H2 and later | Recall and Widgets stayed available. | `AllowRecallEnablement` = 0 and `AllowNewsAndInterests` = 0 (Pro and up). |
| 7 | Reporting | Only the build number was logged. | Release (e.g. 23H2), update revision and x64/ARM64 in the log, HTML and JSON reports. |

<details>
<summary>🧹 Removal & Compatibility Fixes in v5.5</summary>

## 🧹 Removal & Compatibility Fixes in v5.5

| # | Area | Issue | Fix |
|---|------|-------|-----|
| 1 | winget uninstall | `--disable-interactivity` was splatted as a bare string, which PowerShell passes **one character per argument**, so every winget uninstall failed with an argument error on current winget. | Passed as a single argument (regression test added). |
| 2 | winget uninstall | Names like `Xbox`, `Teams` and `Microsoft Family` match several packages; winget refuses with `0x8A150015` and nothing was removed. | Each match is now removed by its exact package ID. |
| 3 | Store app removal | Apps were removed before being deprovisioned, bundles (e.g. Clipchamp, new Teams) were not targeted as bundles, and `*Microsoft.Teams*` matched neither Teams package. | Deprovisioned first, then removed for every user with bundle handling and a per-user fallback; Teams patterns are now `*MSTeams*` and `*MicrosoftTeams*`. |
| 4 | Sponsored apps | LinkedIn was the only sponsored app covered. | Facebook, Messenger, Instagram, WhatsApp, X/Twitter, TikTok, Spotify, Disney+, Netflix, Hulu, Prime Video, Amazon, Candy Crush and other King games, Shazam, Duolingo, Pandora, Flipboard, Viber, Photoshop Express, Store McAfee and Dropbox OEM, plus Microsoft consumer apps (News, Weather, Solitaire, Tips, Get Help, Feedback Hub, Office hub, Xbox app and Windows 10 extras). |
| 5 | Reinstalls | Windows silently reinstalled sponsored apps and kept suggesting them. | New step turns off sponsored installs and suggestions for every existing profile **and the Default profile used for new users**, removes OneDrive auto-setup for new users, and writes the consumer-experience policies (honoured on Enterprise/Education). |
| 6 | Missing winget | No winget aborted the whole run, so nothing was removed or configured. | Only app install/update needs winget; removal and configuration always run. winget is also found in the App Installer package folder when the per-user alias is missing (different admin account). |
| 7 | Older Windows | The script assumed a current Windows 10/11. | Legacy mode for Windows 10 before 1809, 8.1 and 7 SP1 (see [Compatibility](#-compatibility)); cmdlets and parameters are detected at run time. |
| 8 | Execution policy | A Group Policy execution policy made `Set-ExecutionPolicy` print a red error at start-up. | Error suppressed (the launchers already pass `-ExecutionPolicy Bypass`). |
| 9 | Edition detection | Home edition was detected from the localized OS name, so non-English Home installs were treated as Pro. | Uses the registry `EditionID`. |
| 10 | PowerShell 5.1 | Non-ASCII characters in a BOM-less file can be misread by Windows PowerShell 5.1. | Script is plain ASCII (test enforces it). |

</details>

<details>
<summary>🐛 Reliability Fixes in v5.4</summary>

## 🐛 Reliability Fixes in v5.4

| # | Area | Issue | Fix |
|---|------|-------|-----|
| 1 | McAfee removal | `/S /quiet` was appended to MSI uninstall strings too; `msiexec` rejects `/S`, shows a hidden usage dialog, and the run hung forever. Every product was also logged "Removed" regardless of result. | MSI entries now run `msiexec /X{GUID} /qn /norestart`; `QuietUninstallString` is preferred when present; 20-minute timeout; real exit codes (`3010`/`1641` = success + restart). |
| 2 | Winget bootstrap | An *outdated* winget was "re-registered" (same old version) and treated as fixed, so every install failed on the 1.4+ flags. | Version is re-checked after each bootstrap step; new last-resort step uses Microsoft's `Repair-WinGetPackageManager` (installs the VCLibs/UI.Xaml dependencies). If winget still can't be upgraded, the run continues in compatibility mode without the newer flags instead of failing every install. |
| 3 | Package ID check | When the machine was offline, every app was reported as "Package ID not found". | Only a real "not found" result counts as a bad ID; anything else hands the install the original ID so the true (network) error and its retries surface. |
| 4 | Retries | "Another installation is in progress" (`0x8A150102`, common right after first boot) and download failures (`0x8A150008`) were not retried. | Both are retried; install-in-progress waits 3× longer. |
| 5 | Bloatware removal | `0x8A15010A` (restart required) was logged as "not installed"; restart-to-finish uninstalls were WARNs; the "nothing installed" check never fired. | Restart codes handled correctly and flagged; `winget list` exit code used to skip needless uninstall attempts. |
| 6 | Counters | Appx and capability removals were counted even when they failed silently. | Counted only on success; protected system packages are reported as such. Fewer Get-AppxProvisionedPackage scans (one per run instead of one per pattern). |
| 7 | Exit codes | Launcher always said "completed successfully", even when apps failed. | Script exits `0` (success), `2` (completed with warnings), `1` (critical error); the `.bat` launcher reports each. |
| 8 | HTML report | Showed version 5.2; update runs showed install counters (always 0). | Real version; update counters (updated / failed / skipped) and a restart banner. |
| 9 | Unattended use | Always waited for Enter, blocking RMM/scheduled runs; a critical error closed the window before it could be read. | New `-NoPause` switch (the launchers pass it and pause themselves); critical errors now pause too. |
| 10 | Read-only media | A write-protected USB stick or share broke logging. | Log/report fall back to `%ProgramData%\DeployWorkstation`. |
| 11 | CI | Every CI run since v5.3 failed before running a single test (`-OutputFormat` isn't valid in Pester 5). | Workflow uses the Pester 5 configuration API (PowerShell 7 and Windows PowerShell 5.1); 59 tests incl. new unit tests of exit-code handling, ID resolution, retries, uninstall-string parsing and the report. |

</details>

<details>
<summary>🐛 Bugs Fixed in v5.3</summary>

## 🐛 Bugs Fixed in v5.3

| # | File | Issue | Fix |
|---|------|-------|-----|
| 1 | `DeployWorkstation.ps1` | `Microsoft.DotNet.Framework.4.8` was never a valid winget package ID, so every run failed that install with `0x8A150014 NO_APPLICATIONS_FOUND`. | Corrected to `Microsoft.DotNet.Framework.Runtime` (currently 4.8.1), with `Microsoft.DotNet.Framework.DeveloperPack_4` as a fallback ID. On Win10 1903+ / Win11 the runtime ships in-box, so this typically resolves to a fast no-op. |
| 2 | `DeployWorkstation.ps1` | Reboot exit codes `0x8A150109` (restart to finish) and `0x8A15010A` (restart before install) were misclassified as *network errors*; successful installs that only needed a reboot (Adobe Reader does this regularly) were retried twice, then logged as network failures. | Reboot-to-finish now counts as **success**, sets a `RebootNeeded` flag, and a restart notice is shown in the summary and at end of run. Reboot-before-install fails with the correct reason. |
| 3 | `DeployWorkstation.ps1` | Several exit-code hex comments were wrong (`-1978335212` labeled `0x8A15002C` is actually `0x8A150014`; `-1978334960` labeled "blocked by policy" is actually a dependency failure). | Exit-code tables rebuilt against the official winget `returnCodes.md`; unknown codes now log their hex form for easy lookup. |
| 4 | `DeployWorkstation.ps1` | `winget install`/`upgrade` ran without `--exact`, so a substring ID match could hit the wrong package or fail as ambiguous. | Added `--exact` (plus `--disable-interactivity` to prevent hangs on prompts) to all winget install/upgrade calls. |
| 5 | `DeployWorkstation.ps1` | In update mode, apps not installed on the machine were counted as update *failures*. | `0x8A150014` from `winget upgrade --id` is now logged as **SKIPPED** (not installed) and tracked separately in the summary. |

### 🆕 New in v5.3: Package ID Auto-Resolution

Winget package IDs get renamed and retired over time. v5.3 verifies every ID against the winget source before installing, and recovers automatically when one has changed:

1. **Primary ID** — checked with `winget show --exact`
2. **Fallback IDs** — an optional per-app list of known alternates, tried in order
3. **`winget search` by display name** — adopted automatically only if the result is unambiguous; otherwise candidate IDs are logged so you can update the app list

Results are cached per run (install + update share the cache), adding only a few seconds to a full deployment.

Other reliability improvements: `--include-unknown` on upgrades (handles apps whose installed version winget can't read — common after Windows Update services .NET runtimes out from under winget), and installer hash-mismatch errors now trigger a `winget source update` before retrying, since they're usually caused by a stale manifest.

</details>

<details>
<summary>🐛 Bugs Fixed in v5.2</summary>

| # | File | Issue | Fix |
|---|------|-------|-----|
| 1 | `QuickStart.cmd` | All 4 menu options passed `-ConfigFile` — a parameter that doesn't exist in the PS1. Every choice errored immediately. | Rewrote to use the actual `-SkipBloatwareRemoval`, `-SkipAppInstall`, `-SkipSystemConfig`, and `-UpdateApps` params. |
| 2 | `QuickStart.cmd` | `goto start` on invalid input → no `:start` label existed → `cmd.exe` crashed the script. | Added `:start` label at the top of the menu block. |
| 3 | `tests/DeployWorkstation.Tests.ps1:42` | Test asserted `DeployWorkstation.cmd` exists — it never did — permanent CI failure. | Changed to check `QuickStart.cmd` which actually exists. |
| 4 | `.github/workflows/test-powershell.yml:37` | `upload-artifact@v3` was deprecated and removed by GitHub. | Upgraded to `@v4`. |
| 5 | `DeployWorkstation.ps1:587` | `winget --version` can output multiple lines; `-replace` on an array returns an array; `[Version]` cast on an array throws and silently skips the minimum version check. | Added `Where-Object` + `Select-Object -Last 1` before the replace. |

#### Code Quality Updates/Fixes:

| # | File | Issue | Fix |
|---|------|-------|-----|
| 6 | `DeployWorkstation.ps1:529` | `Set-ExecutionPolicy` was placed mid-file after all function definitions — if it threw, the machine would be left partially configured. | Moved to line 26, right after `$ProgressPreference`. |
| 7 | `DeployWorkstation.ps1:535` | `$script:IsWin11` computed but never referenced anywhere. | Removed. |
| 8 | `Export-HtmlReport` | Called `Get-CimInstance Win32_OperatingSystem` a second time at report generation, even though it was already cached as `$script:OsInfo`. | Replaced with `$script:OsInfo`. |

</details>

---

## ✨ Key Features

- **🔐 Self-Elevating & Policy-Bypassing** — Automatically relaunches under Windows PowerShell 5.1 with `-ExecutionPolicy Bypass` and UAC elevation
- **🗑️ UWP "Bloatware" Purge** — Comprehensive removal of built-in apps including Copilot, Teams, New Outlook, Clipchamp, OneDrive, Xbox, Mail and Calendar, Cortana, and more
- **🎯 ID-Only winget Removal** *(new in 5.6)* — winget packages are removed only when their exact ID is on `$script:WingetRemovalApps` and belongs to one matching app, so look-alikes such as classic Outlook or Remote Desktop Manager are left alone
- **🛑 Windows 11 Policy Cleanup** *(new in 5.6)* — Turns off the legacy Copilot sidebar, Teams Chat icon, Widgets and, on 24H2 and later, Recall (Pro, Enterprise and Education)
- **⚙️ Win32/MSI Removal & DISM Cleanup** — Enterprise software removal via WinGet, DISM, and registry manipulation
- **📦 Standard App Installation & Upgrade** — Automated install and in-place upgrade of essential third-party tools via WinGet
- **🔎 Package ID Auto-Resolution** *(new in 5.3)* — Verifies every winget ID before install; recovers from renamed/retired IDs via per-app fallbacks and `winget search`, and logs replacement candidates
- **🔄 Reboot-Aware Exit Handling** *(new in 5.3)* — Installs that succeed but require a restart are counted as success, flagged in the summary, and surfaced with a restart notice at end of run
- **📋 Centralized Logging** — Detailed operation logs plus a dark-themed HTML report with system info summary and full event log; the Windows release (e.g. 23H2), update revision and architecture are recorded since 5.6
- **🔄 App Update Support** — Detects and upgrades already-installed applications in-place; safe to re-run on existing machines
- **🛡️ Winget Auto-Bootstrap** — Automatically downloads and installs winget on OEM machines where it's missing or outdated (winget 1.4+ required). Since 5.6 it installs winget's dependencies for x64, ARM64 or x86 first and provisions App Installer for all users
- **🔁 Smart Retry Logic** — Automatic retries with delay on genuinely transient errors (network faults, stale-manifest hash mismatches); reboot and policy errors are correctly identified instead of blindly retried
- **🖥️ Windows Edition Awareness** — Detects Home vs. Pro/Enterprise and warns when policy keys will have no effect
- **🗑️ OEM OneDrive Removal** — Three-path removal covering both Appx and embedded OEM binaries
- **🌐 Multi-Language Support** — Auto-detects locale via `Get-Culture`; ships with `en-US` and `es-ES`
- **✅ Real-time Progress** — `Write-Progress` console bars throughout all major operations

<a id="automated-removal-capabilities"></a>

## 🛡️ Automated Removal Capabilities

### UWP Applications Removed

Store apps are deprovisioned (so new users don't get them) and removed for **every** user profile. The full list is `$script:AppxRemovalPatterns` in `DeployWorkstation.ps1`; delete a line there to keep an app.

- 📧 New Outlook (Microsoft.OutlookForWindows)
- 🤖 Copilot Assistant
- 👥 Microsoft Teams (new Teams `MSTeams` and Windows 11 Teams chat `MicrosoftTeams`)
- 🎬 Clipchamp Video Editor
- 👨‍👩‍👧‍👦 Family Safety & Parental Controls
- ☁️ OneDrive Sync Client (Appx + OEM binary)
- 💼 LinkedIn Integration
- 📞 Skype for Windows
- 🎮 Xbox Gaming Suite
- 🥽 Mixed Reality Portal
- 🖥️ Remote Desktop App
- 🆘 Quick Assist
- ✉️ Mail and Calendar (support ended December 31, 2024; still on 21H2-23H2 images)
- 🎙️ Cortana (standalone app, deprecated in 2023; still on pre-24H2 images)
- 📰 Microsoft consumer apps: News, Weather, Solitaire, Tips, Get Help, Feedback Hub, Microsoft 365 (Office) hub, Xbox app, and on Windows 10 People, Maps, Messaging, Mobile Plans, 3D Builder, 3D Viewer, Print 3D
- 📣 Sponsored apps: LinkedIn, Facebook, Messenger, Instagram, WhatsApp, X/Twitter, TikTok, Spotify, Disney+, Netflix, Hulu, Prime Video, Amazon, Candy Crush and other King games, Shazam, Duolingo, Pandora, Flipboard, Viber, Photoshop Express, McAfee (Store edition), Dropbox OEM

Never removed: Microsoft Store, App Installer (winget), Calculator, Photos, Camera, Notepad, Paint, Snipping Tool, Terminal, Media Player, Windows Security.

### Sponsored App Reinstall Prevention

- Turns off silent installs of "suggested" apps and Start/Settings/tips suggestions for every existing profile and the **Default profile** that new accounts are created from (works on Home and Pro)
- Removes the OneDrive auto-setup entry from the Default profile so new users don't get OneDrive reinstalled
- Writes the `CloudContent` consumer-experience policies (`DisableWindowsConsumerFeatures` and related). Windows honours these on Enterprise and Education only
- Turns off the legacy Copilot sidebar for every profile (`TurnOffWindowsCopilot`), the Teams Chat icon (`ChatIcon` = 3), Widgets (`AllowNewsAndInterests` = 0) and, on 24H2 and later, Recall (`AllowRecallEnablement` = 0). These policies apply on Pro, Enterprise and Education; turning Recall off deletes saved snapshots and needs a restart

> **What can't be removed this way:** on Windows 11 Home and Pro, the Instagram / LinkedIn / Spotify style icons in a *new* user's Start menu are often not installed apps but promotional pins that download the app on first click. They aren't packages, so there is nothing to uninstall; Microsoft only offers a policy to remove them on Enterprise and Education. They can be unpinned, or replaced by deploying a custom Start layout. Protected Windows components (error `0x80073CFA`) are reported and left in place.

### Windows Capabilities Removed

- 🆘 Quick Assist capability
- 🎮 Xbox TCUI, Game Overlay & Speech-to-Text overlays
- 🔑 OpenSSH Client

### Enterprise Software Removal

- 🛡️ McAfee Security Suite (registry-based uninstall)

### Privacy & Telemetry Hardening

- Disables Windows telemetry collection
- Disables Windows Error Reporting
- Disables CEIP (Customer Experience Improvement Program)
- Disables Advertising ID

## 📥 Essential Applications Installed

### Security & Maintenance

- 🦠 **Malwarebytes** — Malware protection
- 🧹 **BleachBit** — System cleanup and privacy tool

### Productivity Suite

- 🌐 **Google Chrome** — Web browser
- 🗜️ **7-Zip** — Universal archive manager
- 📄 **Adobe Acrobat Reader DC** (64-bit) — PDF viewer
- 📹 **VLC Media Player** — Universal media player

### Development Runtimes

- ⚙️ **.NET Framework Runtime** (4.8.1) — Legacy app compatibility; ships in-box on Win10 1903+/Win11, so this is usually a no-op
- ⚙️ **.NET 8 Desktop Runtime** — LTS, supported through November 2026
- ⚙️ **.NET 10 Desktop Runtime** — LTS, supported through November 2030
- 🔧 **Visual C++ 2015–2022 Redistributables** (x64 & x86)

## 🚀 Installation & Usage

### Prerequisites

- 💻 Windows 10/11 (Most Editions); older systems run in legacy mode (see below)
- 🐚 Windows PowerShell 5.1 (in-box on Windows 10/11; Windows 7 SP1 and 8.1 need WMF 5.1)
- 🌐 Internet Connection (for WinGet packages — Winget 1.4+ auto-installs if missing or outdated)
- 👤 Administrator Access
- 💾 USB Drive or Network Share (Optional)

### Quick Start

1. **📥 Download the Repository**
   ```bash
   git clone https://github.com/Pnwcomputers/DeployWorkstation.git
   cd DeployWorkstation
   ```
   Or download `DeployWorkstation.ps1` and `DeployWorkstation.bat` from the [latest release](https://github.com/Pnwcomputers/DeployWorkstation/releases/latest). Technician case runs (`-CaseRoot`) also need the `toolkit` folder, so use a clone or the release's source zip for those.

2. **💾 Prepare Deployment Media**
   ```cmd
   copy DeployWorkstation.ps1 E:\
   copy DeployWorkstation.bat E:\
   ```

3. **▶️ Execute Deployment**
   ```cmd
   :: Method 1: Double-click the .bat launcher (recommended)
   DeployWorkstation.bat

   :: Method 2: Direct PowerShell execution
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\DeployWorkstation.ps1
   ```

4. **⏳ Select Deployment Mode**

   The launcher presents six options:

   | Option | Description |
   |--------|-------------|
   | **1 - Full Deployment** | Bloatware removal + app install + system config |
   | **2 - Bloatware Removal Only** | Skips app installation and system config |
   | **3 - App Installation Only** | Skips bloatware removal and system config |
   | **4 - System Config Only** | Registry/policy hardening only |
   | **5 - Update Installed Apps** | Upgrades managed apps in-place |
   | **6 - Exit** | |

5. **✅ Review & Reboot**
   - Script pauses for final review on completion
   - HTML report generated: `DeployWorkstation.html`
   - Detailed log available: `DeployWorkstation.log`
   - If any install requires a restart to finish, the summary and end-of-run output say so explicitly
   - System reboot recommended for a clean finish

### Re-Running on Existing Machines

DeployWorkstation is safe to run on already-deployed workstations. The upgrade logic updates any managed apps with newer versions available via winget, skips apps that aren't installed on the machine, and picks up apps whose installed version winget can't read (`--include-unknown`).

```powershell
# Update managed apps only
.\DeployWorkstation.ps1 -SkipBloatwareRemoval -SkipSystemConfig -UpdateApps

# Re-run app install on a previously cleaned machine
.\DeployWorkstation.ps1 -SkipBloatwareRemoval
```

## 🔧 Advanced Configuration

### Command-Line Parameters

| Parameter | Description |
|-----------|-------------|
| `-SkipAppInstall` | Skip all application installation |
| `-SkipBloatwareRemoval` | Skip bloatware and UWP removal |
| `-SkipSystemConfig` | Skip registry/policy hardening |
| `-UpdateApps` | Upgrade already-installed managed apps in-place |
| `-LogPath <path>` | Custom path for the log file |
| `-ReportPath <path>` | Custom path for the HTML report |
| `-StructuredReportDirectory <path>` | Optional directory for a paired, run-specific JSON and CSV export |
| `-NoPause` | Don't wait for Enter at the end (for RMM, scheduled tasks, or scripted runs) |

### Exit Codes

| Code | Meaning |
|------|---------|
| `0` | Completed successfully |
| `2` | Completed with warnings — one or more apps or config keys failed (see log / HTML report) |
| `1` | Critical error — the run stopped early (e.g. winget unavailable) |

### Adding Applications

To add or change which apps are installed, edit the `$script:ManagedApps` array near the top of `DeployWorkstation.ps1`. Each entry needs a winget ID and a display name; an optional `Fallbacks` list holds alternate IDs to try if the primary one is ever renamed or retired:

```powershell
$script:ManagedApps = @(
    @{ Id = 'Google.Chrome';        Name = 'Google Chrome'
       Fallbacks = @('Google.Chrome.EXE')                    },
    @{ Id = 'Notepad++.Notepad++';  Name = 'Notepad++'       },
    # add more entries here
)
```

The `Name` field doubles as the `winget search` term of last resort, so keep it close to the app's actual display name in the winget catalog.

Find winget IDs with: `winget search <AppName>`

## 🎪 Configuration Profiles

| Profile | Use Case | Applications | Configuration |
|---------|----------|--------------|---------------|
| **[Corporate](config/Examples/Corporate.json)** | Business workstations | Office tools, security software | [Details](docs/CONFIGURATION.md#corporate) |
| **[Developer](config/Examples/Developer.json)** | Programming workstations | IDEs, development tools | [Details](docs/CONFIGURATION.md#developer) |
| **[Home User](config/Examples/HomeUser.json)** | Personal computers | Media, communication apps | [Details](docs/CONFIGURATION.md#home-user) |

## 📊 Feature Comparison

| Feature | Manual Deployment | Other Tools | DeployWorkstation |
|---------|------------------|-------------|-------------------|
| **Automation Level** | ❌ Manual (8+ hours) | ⚠️ Partial (2-4 hours) | ✅ Full Automation (30 minutes) |
| **Bloatware Removal** | ❌ Manual deletion | ⚠️ Basic removal | ✅ Comprehensive purge |
| **Enterprise Software** | ❌ Manual uninstall | ❌ Often skipped | ✅ Registry-based removal |
| **App Updates** | ❌ Manual per-app | ⚠️ Separate tool needed | ✅ In-place upgrade on re-run |
| **Package ID Drift** | ❌ Silent failures | ❌ Silent failures | ✅ Auto-resolution + logged candidates |
| **Error Handling** | ❌ Manual intervention | ⚠️ Basic logging | ✅ Smart retry logic + HTML report |
| **Multi-Language** | ❌ | ❌ | ✅ en-US & es-ES auto-detected |

## 📈 Performance Metrics

| Metric | Traditional Method | DeployWorkstation |
|--------|-------------------|-------------------|
| **Total Time** | 4-8 hours | 30-45 minutes |
| **Manual Steps** | 30+ operations | 1 double-click |
| **Error Rate** | ~15% (human error) | <2% (automated) |
| **Consistency** | Variable | 100% standardized |

## 🎯 Use Cases

### **🏢 Enterprise Deployment**

- New employee workstation setup
- Hardware refresh projects
- Standardized corporate imaging
- Remote office provisioning

### **🔧 IT Service Providers**

- Client workstation deployment and routine maintenance
- Malware cleanup and rebuild
- Hardware upgrade services
- Maintenance contract fulfillment — re-run to keep apps current

### **🏫 Educational Institutions**

- Lab computer preparation
- Student workstation imaging
- Faculty equipment setup
- Semester refresh operations

### **🏠 Home & Small Business**

- Personal computer setup
- Family PC maintenance
- Small office standardization

## 🧭 Compatibility

| System | Support | What runs |
|--------|---------|-----------|
| Windows 11 21H2 - 25H2 and later (x64, ARM64) | ✅ Full | Everything. Release-specific items are listed in [docs/COMPATABILITY.md](docs/COMPATABILITY.md) |
| Windows 10 1809 (build 17763) and later | ✅ Full | Everything |
| Windows 10 1507 - 1803 | ⚠️ Legacy mode | Store app removal (current user only on 1607 and earlier, which lack `Remove-AppxPackage -AllUsers`), McAfee removal, reinstall prevention, configuration. No app install/update: winget requires 1809+ |
| Windows 8.1 | ⚠️ Legacy mode | Store app removal (current user + deprovisioning), McAfee removal, configuration |
| Windows 7 SP1 (with WMF 5.1) | ⚠️ Legacy mode | McAfee removal, OneDrive OEM removal, configuration |
| PowerShell 3.0 / 4.0 | ❌ | Install WMF 5.1 |

Cmdlet parameters that only exist on newer builds (`Remove-AppxPackage -AllUsers`, `-PackageTypeFilter`, `Get-WindowsCapability`) are detected at run time, so a missing one is skipped instead of producing errors.

## 🔍 Troubleshooting

### Common Issues

**Script won't execute**

- Ensure PowerShell execution policy allows scripts
- Verify UAC elevation is working
- Check Windows PowerShell 5.1 is available

**WinGet installation failures**

- The script will attempt to auto-install/repair winget on OEM machines (winget 1.4+ required; the current release is bootstrapped automatically, with its dependencies for the machine's architecture)
- Verify internet connectivity if bootstrap also fails
- Update Windows to latest version

**Bloatware returns after reboot**

- Run script as Administrator
- Since v5.5 the script deprovisions apps and updates every existing profile and the Default profile; check the HTML report's "Block sponsored app reinstalls" rows for a profile that could not be updated
- Promotional Start pins on Windows 11 Home/Pro are not apps and come back for new users (see "What can't be removed this way" above)
- Check Group Policy restrictions

**Log says "Legacy mode" or "Continuing without winget"**

- winget needs Windows 10 1809 (build 17763) or later. On older builds, and when App Installer can't be installed, bloatware removal and configuration still run and app install/update is skipped (exit code `2`)

**App install fails with "Package ID not found in winget source"**

- v5.3 tries fallback IDs and a `winget search` automatically before reporting this
- Check the log for a "Possible replacement IDs" line; it lists candidates when the search was ambiguous
- Verify the current ID manually (`winget search <AppName>`), then update the `Id` (or add a `Fallbacks` entry) in `$script:ManagedApps`
- Run `winget source update` to refresh the package index

**Install marked OK but says "restart required to finish"**

- This is success, not an error — some installers (Adobe Reader in particular) finish on the next boot
- Reboot the machine; re-running the script afterward will confirm the app as already installed

### Log Analysis

```powershell
# Check for errors and warnings in the deployment log
Get-Content .\DeployWorkstation.log | Select-String "ERROR|WARN"

# Verify WinGet package status
winget list --source winget
```

The HTML report (`DeployWorkstation.html`) provides the same information in a readable format — open it in any browser after the run completes.

## 🛠️ Project Structure

```text
DeployWorkstation/
├── DeployWorkstation.ps1      # Main PowerShell script
├── DeployWorkstation.bat      # Self-elevating launcher with full menu
├── QuickStart.cmd             # Simplified quick-launch menu
├── Installers/                # Place offline installers here (optional)
├── Logs/                      # Auto-created; holds log and HTML report
│   ├── DeployWorkstation.log
│   └── DeployWorkstation.html # Post-run HTML report
├── Config/
│   └── Examples/
│       ├── Corporate.json     # Example corporate profile
│       ├── Developer.json     # Example developer profile
│       └── HomeUser.json      # Example home user profile
├── docs/
│   ├── CONFIGURATION.md
│   ├── INSTALLATION.md
│   ├── TROUBLESHOOTING.md
│   ├── FAQ.md
│   └── COMPATABILITY.md
└── tests/
    └── DeployWorkstation.Tests.ps1
```

---

## PNWC WinPE Integration:

You can use the [PNWC WinPE Builder](https://github.com/Pnwcomputers/PNWC-WinPE-Builder)
for authorized recovery and installation preparation. Export required reports,
verify recovered files and obtain approval before reinstalling Windows.
DeployWorkstation runs only after booting the installed full Windows OS;
it explicitly refuses environments advertising the WinPE/WinRE MiniNT marker
before configuration or logging. It does not execute automatically from WinPE.

After Windows boots, review the normal DeployWorkstation options and choose
the intended configuration. Save logs to the approved technician case folder
using the existing `-StructuredReportDirectory` option. After provisioning and
any required restart, use [SystemTester](https://github.com/Pnwcomputers/SystemTester)
for an authorized baseline assessment; review execution results rather than
treating them as a health certification.

### Shared Technician Case(s): _(Optional)_

```powershell
.\DeployWorkstation.ps1 -CaseRoot 'D:\PNWC-Cases' -CaseId 'PNWC-20261210-001' -NoPause
```

Supply both options to use the adjacent `toolkit/PNWC.Toolkit.psm1` module.
The case is opened before provisioning begins; a missing module, invalid case,
or inaccessible case destination stops provisioning. Existing single-file use
without these options continues to work. The same case ID can be passed to
SystemTester and the recovery tools. Case IDs use 1-64 ASCII letters, digits,
underscores or hyphens, beginning with a letter or digit.

The case receives a schema-versioned deployment result containing tool version,
run counters, item results, restart requirement and failure detail. Shared
`Succeeded`/`Partial`/`Failed` statuses use the toolkit contract; `nativeExitCode`
retains this utility's existing 0 (success), 1 (critical failure), or 2 (warnings)
interface. An item warning produces a shared `Partial` result even when legacy
counters return 0. A case-result write failure returns warning exit 2 after an
otherwise completed deployment. Legacy logs and HTML retain their existing
locations; choose `-LogPath`, `-ReportPath` and `-StructuredReportDirectory`
explicitly when collecting those files in the case. Forced termination can
leave no final stage result. A successful execution result is not a deployment
or health certification.

The central [technician operations manual](https://github.com/Pnwcomputers/PNWC-WinPE-Builder/blob/a410c1f909c858ebe45ba3afafed342d2aaf1aed/docs/OPERATIONS.md)
describes the case workflow and remaining bench validation. These changes do
not establish production readiness or physical WinPE compatibility.

Run the safe case/guard regression checks without provisioning:

```powershell
.\tests\Invoke-CaseContractTests.ps1
```

The suite parses the deployment script and exercises extracted reporting
helpers plus the MiniNT guard in harmless child processes. All written data is
disposable fixture data; it never executes provisioning or package management.

---

## 🔮 Roadmap

- 🖥️ GUI Configuration Interface (pre-run checkbox dialog)
- 🌐 Web-based Management Console
- 🚀 Domain Integration
- 🚀 Cloud Configuration Sync
- 🚀 Windows Server Hardening Mode (no app install)
- 📊 Fleet analytics: opt-in local [CSV/JSON export](docs/TROUBLESHOOTING.md#structured-run-reports) implemented here; [local aggregation](docs/TROUBLESHOOTING.md#summarize-collected-run-reports) is available; centralized collection remains a follow-up

## 🤝 Contributing

We welcome contributions! Here's how to get started:

- **📖 Documentation** — Improve README clarity, add configuration examples, create troubleshooting guides
- **🐛 Bug Reports** — Open issues with detailed descriptions, system info, and log excerpts
- **💡 Feature Requests** — Open issues with `[FEATURE]` tag, describe use case and benefits
- **🔒 Security Issues** — Email [pnwcomputers@pm.me](mailto:pnwcomputers@pm.me) with proof of concept; allow reasonable disclosure time

## 📄 License

This project is licensed under the MIT License — See the [LICENSE](LICENSE.md) file for details.

## 📞 Support & Contact

- 📖 **Documentation**: Check this README and the [project wiki](docs/)
- 🐛 **Bug Reports**: Open an issue on GitHub
- 💡 **Feature Requests**: Open an issue with `[FEATURE]` tag
- 💬 **General Support**: [pnwcomputers@pm.me](mailto:pnwcomputers@pm.me)

---

## 📊 Statistics

![GitHub stars](https://img.shields.io/github/stars/Pnwcomputers/DeployWorkstation)
![GitHub forks](https://img.shields.io/github/forks/Pnwcomputers/DeployWorkstation)
![GitHub issues](https://img.shields.io/github/issues/Pnwcomputers/DeployWorkstation)
![GitHub license](https://img.shields.io/github/license/Pnwcomputers/DeployWorkstation)

**🎯 Transform your Windows deployment process from hours to minutes, and keep it current with every re-run.**

Built with ❤️ for efficiency, reliability, and zero-touch automation.

[⭐ Star this repo](https://github.com/Pnwcomputers/DeployWorkstation) if it saved you time and effort!

---

*Updated December 2026*
*Tested on Windows 10 (1909+) and Windows 11 — Pro & Home Editions*
