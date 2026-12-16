# Troubleshooting

## Common Issues

### Script won't execute

- Verify you are running as Administrator (right-click → Run as administrator)
- Ensure Windows PowerShell 5.1 is installed (`$PSVersionTable.PSVersion` must be ≥ 5.1)
- The `.bat` launcher handles execution policy automatically — if running the `.ps1` directly, use:
  ```powershell
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\DeployWorkstation.ps1
  ```

---

### Winget installation fails or "winget not found"

- The script attempts to auto-install/repair winget on OEM machines
- If the auto-bootstrap also fails, verify internet connectivity
- Ensure Windows is up to date — winget ships as part of App Installer via Windows Update
- On LTSC or air-gapped builds, install App Installer manually from the Microsoft Store

---

### App install fails with "package not found"

- Run `winget source update` to refresh the package index
- Verify the winget ID is current: `winget search <AppName>`
- Check the `$script:ManagedApps` array in `DeployWorkstation.ps1` for the correct ID

---

### Bloatware returns after reboot

- Ensure the script ran as Administrator
- Some OEM builds re-provision removed Appx packages on next login — run the script after all user profiles have been created
- Check Group Policy restrictions (WSUS/MDM policies can block Appx removal)

---

### Windows Capabilities not removed (Quick Assist, Xbox, OpenSSH)

- `Get-WindowsCapability` requires Windows Update to be accessible
- The script skips capability removal when the `wuauserv` service is disabled
- Ensure Windows Update is not blocked by policy, then re-run

---

### OneDrive returns after removal

- OEM-embedded OneDrive (in `System32\OneDriveSetup.exe`) is handled separately from the Appx version
- If OEM OneDrive re-installs, run the script again — it checks both the Appx package and the OEM binary
- Windows Update may re-install OneDrive; a recurring scheduled task or GPO setting is needed to prevent this permanently

---

### HTML report not generated

- Check that the script has write access to the output path (default: same folder as the script)
- Use `-ReportPath` to redirect: `.\DeployWorkstation.ps1 -ReportPath C:\Temp\report.html`
- Review `DeployWorkstation.log` for `ReportFail` entries

---

## Log Analysis

```powershell
# Check for errors and warnings in the deployment log
Get-Content .\DeployWorkstation.log | Select-String "ERROR|WARN"

# Show only failed app installs
Get-Content .\DeployWorkstation.log | Select-String "Failed|InstallFail"

# Verify installed winget packages
winget list --source winget
```

The HTML report (`DeployWorkstation.html`) provides the same information in a dark-themed, browser-readable format — open it after the run completes.

---

## Getting Help

- Open a [GitHub issue](https://github.com/Pnwcomputers/DeployWorkstation/issues) with the log file attached
- Email [pnwcomputers@pm.me](mailto:pnwcomputers@pm.me) for direct support


## Structured Run Reports

Use the optional `-StructuredReportDirectory` argument on a normal deployment command to write one JSON and one CSV file alongside the existing log and HTML outputs:

```powershell
.\DeployWorkstation.ps1 -UpdateApps -SkipBloatwareRemoval -SkipSystemConfig -NoPause -StructuredReportDirectory 'C:\ProgramData\DeployWorkstation\Reports'
```

The example updates managed apps; it is not a dry run. For a report-only smoke test of the export, use `-SkipAppInstall -SkipBloatwareRemoval -SkipSystemConfig` instead of `-UpdateApps`. Follow the normal administrator prerequisites.

- **Filenames:** `DeployWorkstation-<run-id>.json` and `DeployWorkstation-<run-id>.csv`. The two files share a run ID. Each file is published only after writing to a temporary file in the same directory; a rerun does not overwrite a previous report.
- **JSON schema v1:** UTC start/finish, script version, computer name, OS build, run mode, deployment outcome, numeric deployment exit code, reboot needed, counters, and item results. `Results` is always an array; a fatal run can contain partial results. `FatalError` captures the terminating failure message, when available.
- **CSV schema v1:** One `RUN` row even when nothing ran, followed by a `RESULT` row per item. Filter by `RecordType`, `RunId`, and `Status`. Cells that could be parsed as spreadsheet formulas are escaped; use JSON for unaltered values. Section labels and detail text can be localized.
- **Troubleshooting:** Check for a “Structured report saved” line per file. An unwritable destination logs the reason as a warning without changing the deployment exit code; confirm both files exist if your workflow requires both. Choose a writable local folder; double quotes and control characters are rejected during argument binding. No export is expected if PowerShell rejects prerequisites before execution or if the process is forcibly stopped.
- **Privacy:** Reports are local and opt-in. Nothing uploads automatically. They do not contain the full event log, but can contain computer names, application names, paths, and error text. Restrict the destination and review reports before sharing.

JSON parsing reference: [Microsoft PowerShell documentation](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/convertto-json?view=powershell-5.1).

### Summarize Collected Run Reports

On a machine with Python 3.9 or later, summarize one or more directories of
collected schema-v1 JSON reports. This command does not run DeployWorkstation,
modify inputs, upload reports, read CSVs, or process shared case results.

```powershell
python tools/summarize_run_reports.py 'C:\Reports\Batch A' 'C:\Reports\Batch B'
```

The tool reads matching `DeployWorkstation-<run-id>.json` files directly in each
directory (not subdirectories), including UTF-8 with or without a BOM. It emits
aggregate counts to stdout without computer names, report paths, run IDs, or
error text. Reports over 8 MiB, malformed files, unsupported schemas, and
inconsistent fields used by the rollup are counted as invalid. Equivalent
copies of a run count once. If accepted files with the same run ID disagree,
the entire run is excluded and counted as a conflict. A readable folder may
still be missing exports; this tool cannot count machines that never wrote a
report. A valid failed deployment may contain few or no item results and
still counts as a failed run.

The summarizer's exit status describes input coverage, not deployment success:
`0` means complete with at least one counted run, `1` means no matching reports
were found, and `2` means partial coverage from invalid files, unreadable
directories, or conflicting IDs. Use the coverage counts before relying on
partial results. Keep the raw reports private.
