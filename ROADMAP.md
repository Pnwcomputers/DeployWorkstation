# Roadmap

DeployWorkstation sets up a Windows 10 or 11 PC in one run: it removes unwanted apps, installs and updates the standard ones, applies settings and writes a report.

Last checked against the code: Dec 29, 2026. The next steps, in order, are in [TODO.md](TODO.md).

## Where it stands

**Works, with proof:**

- Every script parses, and the unit tests, case-record tests and report summary tests pass in PowerShell 7 and Windows PowerShell 5.1 ([PowerShell Testing](https://github.com/Pnwcomputers/DeployWorkstation/actions/workflows/test-powershell.yml?query=branch%3Amain) and [CI](https://github.com/Pnwcomputers/DeployWorkstation/actions/workflows/ci.yml?query=branch%3Amain), last run on `main` Dec 16, 2026, commit `4297e97`).

These tests use stand-ins for winget and Windows. They don't set up a PC.

**Not proven yet:**

- Version 5.6 on real hardware. Its changelog entry says "Not yet run on hardware", and no later record is in the repository.
- PCs with Microsoft Entra ID (work or school) accounts, ARM64 PCs and Windows 10 releases older than the current ones.

## Milestones

### M1: The report matches what happened

A technician can trust the exit code, the launcher and the report without reading the log.

- **Status:** in progress, DW-01 and DW-02 are done
- **Done when:** DW-01 to DW-05 are done, each with a test that fails on the old behavior.

### M2: Version 5.6 proven on real PCs

- **Status:** not started
- **Done when:** a dated record in `docs/` lists the PCs, the Windows release and the result of a full run.

### M3: Profiles that a tool can check

One checked file format for the example profiles, so a future settings window has something stable to read.

- **Status:** proposed in [#36](https://github.com/Pnwcomputers/DeployWorkstation/issues/36)
- **Done when:** #36 is closed.

### M4: Choose before the run

The GUI configuration interface from the README: a window with checkboxes before anything changes.

- **Status:** not started, waits for M3
- **Done when:** a technician can pick apps and settings in a window, save the choice as a checked profile and run it.

## Later

Ideas with no order yet. Nobody starts these until they move into a milestone.

- Web-based management console (README roadmap)
- Domain integration (README roadmap)
- Cloud configuration sync (README roadmap)
- Windows Server hardening mode, with no app install (README roadmap)
- Collecting run reports from many PCs in one place (README roadmap). [Saving a report as JSON and CSV](docs/TROUBLESHOOTING.md#structured-run-reports) and [summarizing a folder of them](docs/TROUBLESHOOTING.md#summarize-collected-run-reports) already work.
