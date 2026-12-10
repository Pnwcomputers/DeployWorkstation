# Toolkit integration verification — December 10, 2026

This change continues draft PR #25; the earlier MiniNT boundary is retained.
It adds optional shared cases without invoking provisioning from recovery media.

## Executed locally

| Check | Windows PowerShell 5.1 | PowerShell 7.6.9 |
| --- | --- | --- |
| `tests/Invoke-CaseContractTests.ps1` | 40 checks passed | 40 checks passed |
| `toolkit/Test-PnwcToolkit.ps1` | Passed | Passed |
| Production AST parsing | Passed in the fixture suite | Passed in the fixture suite |

`git diff --check` also passed. The case suite does not load the deployment
script. It extracts reporting helpers and the actual MiniNT guard from its AST.
The guard runs in harmless child PowerShell processes with a synthetic registry
provider response (present, absent, unavailable). The integration fixtures write
only ordinary disposable files, create immutable warning/failure stage records
through the actual toolkit module, and render the consolidated case HTML.

## Not verified

- The existing Pester 5 suite was not run locally because only Pester 3.4 was
  available. CI installs exactly Pester 5.5.0 and runs the existing suite in both
  shells, together with the dependency-free case/guard and shared-contract suites.
- No elevation, package installs/removals, registry/system configuration or
  provisioning was performed. Relaunch argument forwarding is checked through
  the AST; actual elevation and full deployment remain bench tests.
- No ADK image build, WinPE/WinRE VM boot, physical boot, drive operations or
  customer-data recovery was performed.

These fixture results do not establish production readiness. A forced process
termination can leave no final stage result; inspect the original run logs and
any recorded stages before deciding what completed.
