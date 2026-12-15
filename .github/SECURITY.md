# Security Policy

DeployWorkstation runs as Administrator, relaunches itself with `-ExecutionPolicy Bypass`, downloads and installs software through winget, removes apps, and writes machine-wide registry and policy settings. A flaw here can change every PC it is pointed at, so please report security problems privately.

## Supported versions

| Version | Supported |
| --- | --- |
| Latest release (v5.6) | Yes |
| `main` branch | Yes (fixes land here first) |
| v5.5 and older | No. Please upgrade and re-test before reporting |
| Forks and modified copies | No |

## How to report

Email **pnwcomputers@pm.me** with the subject `Security: DeployWorkstation - <short summary>`.

Please do not open a public issue, discussion or pull request for a vulnerability until it has been fixed.

DeployWorkstation is maintained by one person at Pacific Northwest Computers. Reports are read and handled as quickly as possible, but there is no guaranteed response time.

### What to include

- DeployWorkstation version (from the log or HTML report) or the commit you tested
- Windows edition, release and build (for example Windows 11 Pro 24H2, build 26100), and x64 or ARM64
- How it was launched (`DeployWorkstation.bat`, `QuickStart.cmd` or the `.ps1` directly) and the parameters or JSON config used
- What happened, what you expected, and the steps to reproduce on a test machine or VM
- Relevant lines from the log, with names, serials and anything identifying removed

Please do not send customer data, license keys, credentials or full unredacted reports.

## In scope

- Code execution or privilege escalation through the script, its launchers, config files or anything it downloads
- The winget / App Installer bootstrap fetching or trusting a file it should not (wrong source, missing or bypassable verification)
- Removal logic uninstalling something other than the documented targets (for example a look-alike winget ID or Appx name)
- Registry or policy changes that weaken security beyond what the README documents
- Logs, HTML or JSON reports exposing secrets or sensitive data
- Unsafe file handling when run from USB sticks, shares or read-only media

## Out of scope

- Bugs in winget, Windows, or the third-party apps it installs. Please report those to their vendors.
- The documented behaviour itself: elevation, execution-policy bypass for this process, and removal of the listed apps
- Problems that require an attacker who already has administrator rights on the machine
- Ordinary install failures and compatibility bugs. Please use [Issues](https://github.com/Pnwcomputers/DeployWorkstation/issues) for those.

## Disclosure

Please give a reasonable chance to release a fix before sharing details publicly. Reporters are credited in the release notes unless they prefer not to be.
