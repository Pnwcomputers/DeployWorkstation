# To-do

The next steps for this project, in order. The bigger picture is in [ROADMAP.md](ROADMAP.md).

**Picking up work (people and AI sessions)**

1. Take the first open item that needs nothing and whose issue has the label `agent-ready`. Only Jon adds that label.
2. Check the item against the current code first. If it's wrong or already done, correct this file instead.
3. One item, one branch, one draft pull request. Put `Closes #<issue>` in it, and move the item to Done here in the same pull request.
4. If an earlier automated pull request is still waiting in this repository, stop. Don't start another.
5. Never merge, release, change secrets or settings, or call something tested that wasn't run. Say what was not tested.
6. Items that need Jon, hardware, Windows, a server, a live deploy or a decision wait for him. Prepare what you can and say so in the issue.

New ideas go in as proposals, at the end, marked "proposal" under From.

## Open

### DW-01: The launcher passes on the result of the run

- **Milestone:** M1
- **Needs:** nothing
- **From:** review of Dec 29
- **Why:** `DeployWorkstation.bat` shows whether the run worked, but always ends with exit code 0. A remote management tool that starts the launcher sees success after a failed run.
- **Where:** `DeployWorkstation.bat` (`:normal_exit`), `tests/`
- **Done when:** a CI step runs the launcher's ending with a stand-in script that exits 0, 1 and 2, and the launcher ends with the same code each time.
- **Issue:** none yet

### DW-02: Both launchers always have Windows line endings

- **Milestone:** M1
- **Needs:** nothing
- **From:** review of Dec 29
- **Why:** `DeployWorkstation.bat` and `QuickStart.cmd` are stored with Linux line endings and nothing converts them in a ZIP download. Both use `goto` labels, and `cmd.exe` can miss a label in a file like that. SystemTester already has a rule and a check for this.
- **Where:** `.gitattributes`, a batch check like `batch-lint.yml` in SystemTester
- **Done when:** `git check-attr eol` says `crlf` for both files, and a check fails when a `goto` or `call` has no matching label.
- **Issue:** none yet

### DW-03: An app that was only partly removed gets a warning

- **Milestone:** M1
- **Needs:** nothing
- **From:** review of Dec 29
- **Why:** when one package of an app is removed and another fails, the report marks the app OK and puts the failure in the detail text.
- **Where:** `DeployWorkstation.ps1`, `Remove-AppxPackages` (the `$failed -gt 0` branch)
- **Done when:** a Pester test with one success and one failure gets `WARN`, and all-success still gets `OK`.
- **Issue:** none yet

### DW-04: Settings reach work and school accounts

- **Milestone:** M1
- **Needs:** nothing
- **From:** review of Dec 29
- **Why:** the README promises settings for "every existing profile", but the code only picks account IDs that start with `S-1-5-21`. Microsoft Entra ID accounts start with `S-1-12-1`, so they are skipped without a message.
- **Where:** `DeployWorkstation.ps1`, the function that visits every user profile (two `S-1-5-21` patterns)
- **Done when:** a Pester test with one account of each kind visits both, and still skips the system accounts and the `_Classes` keys. A check on a PC joined to Entra ID is part of DW-08.
- **Issue:** none yet

### DW-05: The documents match the script

- **Milestone:** M1
- **Needs:** nothing
- **From:** review of Dec 29
- **Why:** the README says a missing winget ends with exit code 1, but the script carries on and ends with 2. It also says the log goes into `Logs/`, but it goes next to the script. `docs/FAQ.md` names an array, `$packagesToRemove`, that doesn't exist (it is `$script:AppxRemovalPatterns`), and the parameter table in `docs/CONFIGURATION.md` leaves out `-NoPause`, `-StructuredReportDirectory`, `-CaseRoot` and `-CaseId`.
- **Where:** `README.md`, `docs/FAQ.md`, `docs/CONFIGURATION.md`
- **Done when:** the four are corrected, and a test compares the parameter table with the script's own parameters.
- **Issue:** none yet

### DW-06: A winget that doesn't answer isn't called up to date

- **Milestone:** M1
- **Needs:** decision
- **From:** proposal
- **Why:** when `winget --version` returns nothing or something unreadable, the script takes it as current and doesn't repair it. A test says this is intended, so changing it is Jon's choice.
- **Where:** `DeployWorkstation.ps1`, `Test-WingetVersionOk`; `tests/DeployWorkstation.Tests.ps1`
- **Done when:** Jon has chosen, and the test and the log message say what happens.
- **Issue:** none yet

### DW-07: .NET 8 is kept or dropped on purpose

- **Milestone:** M1
- **Needs:** decision
- **From:** review of Dec 29
- **Why:** the README says .NET 8 is supported through November 2026, which has passed. The script still installs it beside .NET 10. Some older apps may need it.
- **Where:** `DeployWorkstation.ps1` (`$script:ManagedApps`), `README.md`, `docs/CONFIGURATION.md`
- **Done when:** Jon has chosen, and the list and the documents agree.
- **Issue:** none yet

### DW-08: Version 5.6 is run on a real PC and written down

- **Milestone:** M2
- **Needs:** Jon, hardware, Windows
- **From:** changelog, version 5.6
- **Why:** the tests use stand-ins, so nothing in the repository shows a complete 5.6 run.
- **Where:** a new page in `docs/`
- **Done when:** the page lists the date, the PC, the Windows release, the exit code and anything that went wrong, for at least one Windows 11 PC.
- **Issue:** none yet

### DW-09: The example profiles have a checked format

- **Milestone:** M3
- **Needs:** Jon
- **From:** issue #36
- **Why:** the examples in `config/Examples/` are only checked for valid JSON. Issue #36 has the full scope, and asks Jon to review the field names first.
- **Where:** see issue #36
- **Done when:** the acceptance criteria in #36 pass.
- **Issue:** #36

### DW-10: Releases are made the same way every time

- **Milestone:** M2
- **Needs:** decision
- **From:** review of Dec 29
- **Why:** `release.yml` only starts on tags with three numbers, like `v5.6.0`. The tags here have two, like `v5.6`, so it has never run and releases are made by hand.
- **Where:** `.github/workflows/release.yml`
- **Done when:** Jon has chosen to change the pattern or remove the workflow, and the next release matches the choice.
- **Issue:** none yet

## Done

Nothing yet. Work finished before this list started is in the [changelog](.github/CHANGELOG.md).
