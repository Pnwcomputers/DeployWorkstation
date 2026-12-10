#Requires -Version 5.1
# Disposable ordinary files only. No native tools, elevation, network or disk APIs.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'PNWC.Toolkit.psm1') -Force
$root = Join-Path ((Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Temp')) ('pnwc-contract-' + [guid]::NewGuid().ToString('N'))
$script:checks = 0
function Check([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }; $script:checks++
}
function Refuses([scriptblock]$Action, [string]$Message) {
    $rejected = $false; try { & $Action | Out-Null } catch { $rejected = $true }
    Check $rejected $Message
}
try {
    $case = Initialize-PnwcCase -CaseRoot $root -CaseId 'PNWC-20261210-001'
    Check (Test-Path -LiteralPath $case.RecoveryDirectory -PathType Container) 'Recovery folder missing.'
    $identity = [IO.File]::ReadAllBytes((Join-Path $case.CaseDirectory 'case.json'))
    $again = Initialize-PnwcCase -CaseRoot $root -CaseId $case.CaseId
    Check ($again.CaseDirectory -eq $case.CaseDirectory) 'Case rejoin changed folder.'
    Check ([Convert]::ToBase64String($identity) -eq [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $case.CaseDirectory 'case.json')))) 'Case identity overwritten.'
    foreach ($id in @('../escape','bad space','CON','case.','a/b')) { Refuses { Initialize-PnwcCase -CaseRoot $root -CaseId $id } "Accepted unsafe ID $id" }
    Refuses { Initialize-PnwcCase -CaseRoot '\\server\share' -CaseId test } 'Accepted UNC root.'
    Refuses { Initialize-PnwcCase -CaseRoot ($root + '\..\other') -CaseId test } 'Accepted traversal.'
    Refuses { Initialize-PnwcCase -CaseRoot ($root + '\SHORT~1') -CaseId test } 'Accepted ambiguous short alias.'
    Refuses { Initialize-PnwcCase -CaseRoot ($root + '\trailing.') -CaseId test } 'Accepted trailing dot alias.'
    $r = Write-PnwcStageResult -CaseDirectory $case.CaseDirectory -Tool SystemTester -ToolVersion 'test-1' -Status Partial -Summary '<script>alert("x")</script>&' -NativeExitCode 2 -Details @{ unavailable = @('BitLocker') }
    Check ($r.Result.exitCode -eq 10 -and $r.Result.nativeExitCode -eq 2) 'Exit mapping lost native status.'
    [void](Write-PnwcStageResult -CaseDirectory $case.CaseDirectory -Tool Fix-DriveAccess -ToolVersion '=1+1' -Status Succeeded -Summary ' =HYPERLINK("https://example.invalid")')
    [void](Write-PnwcStageResult -CaseDirectory $case.CaseDirectory -Tool DeployWorkstation -ToolVersion 'test-1' -Status Failed -Summary 'Fixture only' -NativeExitCode 1)
    Check (@(Get-ChildItem -LiteralPath $case.LogsDirectory -Filter '*.jsonl').Count -eq 3) 'Missing structured stage logs.'
    Refuses { Write-PnwcStageResult -CaseDirectory $case.CaseDirectory -Tool tester -ToolVersion test -Status Succeeded -Summary bad -Artifacts @('../outside') } 'Accepted escaping artifact.'
    $report = Export-PnwcCaseReport -CaseDirectory $case.CaseDirectory -ReportName fixture
    Check ($report.StageCount -eq 3) 'Lost stages in unified report.'
    $html = [IO.File]::ReadAllText($report.Html)
    Check ($html.Contains('&lt;script&gt;') -and -not $html.Contains('<script>')) 'Report allowed HTML injection.'
    Check ($html.Contains('PACIFIC NORTHWEST COMPUTERS')) 'Brand absent.'
    Check (@(Import-Csv -LiteralPath $report.Csv).Count -eq 3) 'CSV row count mismatch.'
    $formulaRow = @(Import-Csv -LiteralPath $report.Csv | Where-Object tool -eq 'Fix-DriveAccess')[0]
    Check ($formulaRow.summary.StartsWith("'") -and $formulaRow.toolVersion.StartsWith("'")) 'Formula-like CSV cell was not protected.'
    $json = [IO.File]::ReadAllText($report.Json) | ConvertFrom-Json
    Check ($json.results.Count -eq 3 -and $json.caseId -eq $case.CaseId) 'Unified JSON mismatch.'
    Check (@($json.results | Where-Object tool -eq 'Fix-DriveAccess')[0].toolVersion -ceq '=1+1') 'JSON content was changed by CSV protection.'
    $previous = [IO.File]::ReadAllText($report.Html)
    Refuses { Export-PnwcCaseReport -CaseDirectory $case.CaseDirectory -ReportName fixture } 'Report overwritten.'
    Check ([IO.File]::ReadAllText($report.Html) -ceq $previous) 'Previous report bytes changed.'
    $bad = Join-Path $case.ResultsDirectory 'bad.json'
    [IO.File]::WriteAllText($bad, '{"schemaVersion":"2.0"}')
    Refuses { Export-PnwcCaseReport -CaseDirectory $case.CaseDirectory } 'Malformed/unknown schema silently accepted.'
    Remove-Item -LiteralPath $bad
    $metadataPath = Join-Path $case.CaseDirectory 'case.json'
    [IO.File]::WriteAllText($metadataPath, '{"schemaVersion":"1.0","caseId":"wrong"}')
    Refuses { Initialize-PnwcCase -CaseRoot $root -CaseId $case.CaseId } 'Mismatched case identity accepted.'
    Write-Host "$script:checks toolkit contract fixture checks passed."
} finally {
    $resolved = [IO.Path]::GetFullPath($root)
    $tempRoot = [IO.Path]::GetFullPath((Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Temp'))
    if (-not $resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($resolved) -notlike 'pnwc-contract-*') { throw 'Unsafe fixture cleanup path.' }
    if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
