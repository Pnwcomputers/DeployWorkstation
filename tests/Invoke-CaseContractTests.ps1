#Requires -Version 5.1
# Dependency-free, disposable-fixture tests. Never load the deployment script:
# only its guard and reporting helper AST nodes are evaluated.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$tokens = $null
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repo 'DeployWorkstation.ps1'), [ref]$tokens, [ref]$parseErrors)
$script:Checks = 0
function Assert-CaseTest {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
    $script:Checks++
}
function Assert-CaseThrows {
    param([scriptblock]$Action, [string]$Message)
    $threw = $false
    try { & $Action | Out-Null } catch { $threw = $true }
    Assert-CaseTest $threw $Message
}
Assert-CaseTest (@($parseErrors).Count -eq 0) 'Production script failed to parse.'

$fixtureParent = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Temp'
$fixture = Join-Path $fixtureParent ('pnwc-deploy-case-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($fixture)
try {
    $guard = @($ast.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.IfStatementAst] -and $_.Extent.Text -match 'Control\\MiniNT'
    })
    Assert-CaseTest ($guard.Count -eq 1) 'Expected exactly one top-level MiniNT guard.'
    $guard = $guard[0]
    $firstSetup = $ast.Find({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Set-ExecutionPolicy' }, $true)
    Assert-CaseTest ($guard.Extent.StartOffset -lt $firstSetup.Extent.StartOffset) 'MiniNT guard must precede setup changes.'

    # Run only the actual guard in harmless child processes; no deployment code.
    $shell = Join-Path $PSHOME 'powershell.exe'
    if (-not [IO.File]::Exists($shell)) { $shell = Join-Path $PSHOME 'pwsh.exe' }
    foreach ($state in @('Present','Absent','Unavailable')) {
        $probePath = Join-Path $fixture ($state + '.ps1')
        $return = switch ($state) { 'Present' { '$true' }; 'Absent' { '$false' }; default { "throw 'Provider unavailable'" } }
        $probe = @"
function Test-Path { param(`$LiteralPath,`$ErrorAction) $return }
$($guard.Extent.Text)
[Console]::WriteLine('AFTER_GUARD')
exit 0
"@
        [IO.File]::WriteAllText($probePath, $probe, [Text.Encoding]::UTF8)
        # Windows PowerShell represents native stderr as ErrorRecords. These
        # expected rejected-guard messages must not abort the fixture runner.
        $savedPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $output = & $shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $probePath 2>&1
            $native = $LASTEXITCODE
        } finally { $ErrorActionPreference = $savedPreference }
        if ($state -eq 'Absent') {
            Assert-CaseTest ($native -eq 0 -and ($output -join '') -match 'AFTER_GUARD') 'Full Windows guard did not permit continuation.'
        } else {
            Assert-CaseTest ($native -ne 0 -and ($output -join '') -notmatch 'AFTER_GUARD') 'PE or unavailable provider guard permitted continuation.'
        }
    }

    foreach ($name in @('CaseRoot','CaseId')) {
        $binding = $ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq $name }
        Assert-CaseTest ($null -ne $binding) "Missing $name parameter."
        $probe = [scriptblock]::Create("param($($binding.Extent.Text)) `$$name")
        $valid = if ($name -eq 'CaseRoot') { 'C:\Case root\' } else { 'PNWC-20261210-001' }
        Assert-CaseTest ((& $probe $valid) -ceq $valid) "$name changed a valid value."
        $bad = if ($name -eq 'CaseRoot') { 'C:\unsafe"root' } else { '..\other' }
        Assert-CaseThrows { & $probe $bad } "$name accepted an unsafe value."
    }
    $handoff = $ast.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.IfStatementAst] -and $_.Extent.Text -match "PSEdition -eq 'Core'"
    }
    Assert-CaseTest ($handoff.Extent.Text -match "'-CaseRoot'.*'-CaseId'") 'Case identity is not forwarded across the shell handoff.'

    foreach ($name in @('Initialize-RequestedDeploymentCase','New-StructuredRunReport','Export-DeploymentCaseResult')) {
        $node = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
        Assert-CaseTest ($null -ne $node) "Missing reporting function $name."
        . ([scriptblock]::Create($node.Extent.Text))
    }
    Assert-CaseTest ($null -eq (Initialize-RequestedDeploymentCase)) 'Default mode attempted case initialization.'
    Assert-CaseThrows { Initialize-RequestedDeploymentCase -Root $fixture } 'Unpaired case options were accepted.'
    Assert-CaseThrows { Initialize-RequestedDeploymentCase -Root $fixture -Id CASE-1 -ModulePath (Join-Path $fixture 'missing.psm1') } 'Missing requested toolkit was ignored.'

    $main = @($ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.TryStatementAst] })[-1]
    Assert-CaseTest ($main.Body.Statements[0].Extent.Text -match 'Initialize-RequestedDeploymentCase') 'Case initialization must precede main provisioning actions.'
    $script:Version = '5.5'
    $script:StartTime = Get-Date
    $script:OsBuild = 26100
    $script:UpdateMode = $false
    $script:Summary = @{ RebootNeeded = $false }
    $script:Results = @()
    $script:ToolkitCase = $null
    function Write-Log { param($Message,$Level) $script:LastCaseWarning = $Message }
    # Exercise the actual vendored contract through the extracted deployment
    # adapter, including append-only stage files and consolidated rendering.
    $case = Initialize-RequestedDeploymentCase -Root $fixture -Id 'DEPLOY-FIXTURE' -ModulePath (Join-Path $repo 'toolkit\PNWC.Toolkit.psm1')
    $script:ToolkitCase = $case
    Assert-CaseTest (Export-DeploymentCaseResult -OverallStatus WARNING -ExitCode 2) 'Real shared-case export failed.'
    Assert-CaseTest (Export-DeploymentCaseResult -OverallStatus FAILED -ExitCode 1 -FatalError 'Synthetic failure') 'Failed outcome did not reach the real shared case.'
    $files = @(Get-ChildItem -LiteralPath $case.ResultsDirectory -Filter '*.json')
    Assert-CaseTest ($files.Count -eq 2) 'Repeated deployment outcomes did not create separate immutable records.'
    $records = @($files | ForEach-Object { [IO.File]::ReadAllText($_.FullName) | ConvertFrom-Json })
    $failed = @($records | Where-Object { $_.status -eq 'Failed' })
    Assert-CaseTest ($failed.Count -eq 1 -and $failed[0].exitCode -eq 20 -and $failed[0].nativeExitCode -eq 1 -and $failed[0].details.run.FatalError -eq 'Synthetic failure') 'Failure contract/evidence changed.'
    $rendered = Export-PnwcCaseReport -CaseDirectory $case.CaseDirectory -ReportName 'deployment-fixture'
    Assert-CaseTest ($rendered.StageCount -eq 2 -and [IO.File]::ReadAllText($rendered.Html).Contains('DeployWorkstation')) 'Deployment case rendering lost recorded outcomes.'
    $script:ToolkitCase = $null
    function Write-PnwcStageResult {
        [CmdletBinding()]
        param($CaseDirectory,$Tool,$ToolVersion,$Status,$Summary,$NativeExitCode,$Details)
        $script:CapturedCase = $PSBoundParameters
    }
    Assert-CaseTest (Export-DeploymentCaseResult -OverallStatus SUCCESS -ExitCode 0) 'Default mode failed without a toolkit case.'
    Assert-CaseTest ($null -eq $script:CapturedCase) 'Default mode emitted a case result.'
    $script:ToolkitCase = [pscustomobject]@{ CaseDirectory = $fixture }
    foreach ($example in @(
        @{ Overall = 'SUCCESS'; Native = 0; Expected = 'Succeeded' },
        @{ Overall = 'WARNING'; Native = 2; Expected = 'Partial' },
        @{ Overall = 'FAILED'; Native = 1; Expected = 'Failed' }
    )) {
        Assert-CaseTest (Export-DeploymentCaseResult -OverallStatus $example.Overall -ExitCode $example.Native -FatalError 'Fixture failure') 'Case export failed unexpectedly.'
        Assert-CaseTest ($script:CapturedCase.Status -eq $example.Expected -and $script:CapturedCase.NativeExitCode -eq $example.Native) 'Case outcome/native exit mapping changed.'
        Assert-CaseTest ($script:CapturedCase.Tool -eq 'DeployWorkstation' -and $script:CapturedCase.ToolVersion -eq '5.5') 'Case tool identity was lost.'
    }
    $script:Results = @(@{ Section = 'Removal'; Item = 'Fixture'; Status = 'WARN'; Detail = 'Incomplete' })
    $null = Export-DeploymentCaseResult -OverallStatus SUCCESS -ExitCode 0
    Assert-CaseTest ($script:CapturedCase.Status -eq 'Partial' -and $script:CapturedCase.NativeExitCode -eq 0) 'Item warning was lost or established native exit was changed.'
    Assert-CaseTest ($script:CapturedCase.Details.run.Results[0].Detail -eq 'Incomplete') 'Detailed execution evidence was lost.'
    function Write-PnwcStageResult { [CmdletBinding()] param($CaseDirectory,$Tool,$ToolVersion,$Status,$Summary,$NativeExitCode,$Details) throw 'Fixture write failure' }
    Assert-CaseTest (-not (Export-DeploymentCaseResult -OverallStatus SUCCESS -ExitCode 0)) 'Case write failure reported success.'
    Assert-CaseTest ($script:LastCaseWarning -match 'Fixture write failure') 'Case write failure was not surfaced.'
    Write-Output ("PASS: {0} deployment case/guard checks; fixture-only, no provisioning." -f $script:Checks)
} finally {
    # Only the generated fixture tree is removed, never a caller-supplied path.
    $resolved = [IO.Path]::GetFullPath($fixture)
    if ((Split-Path $resolved -Leaf) -like 'pnwc-deploy-case-*' -and (Split-Path $resolved -Parent) -eq ([IO.Path]::GetFullPath($fixtureParent).TrimEnd('\'))) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

# Guard fixtures intentionally set native failures; clear them for CI wrappers.
exit 0
