# Pester 5+ tests. Run from the repo root:  Invoke-Pester -Path tests
#
# DeployWorkstation.ps1 performs its work as soon as it is loaded, so it is never
# executed here. Instead its function definitions and lookup tables are pulled
# out of the parsed script (AST) and exercised against a fake `winget`.

BeforeDiscovery {
    $configCases = @(
        Get-ChildItem (Join-Path (Split-Path $PSScriptRoot -Parent) 'config/Examples/*.json') -ErrorAction SilentlyContinue |
            ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } }
    )

    # The launcher asks for elevation when it isn't elevated, so only run it
    # where it already is. Never skipped on the CI runner.
    $canRunLauncher = $false
    if ($env:OS -eq 'Windows_NT') {
        $canRunLauncher = [bool]$env:CI -or ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

BeforeAll {
    $script:RepoRoot   = Split-Path $PSScriptRoot -Parent
    $script:ScriptPath = Join-Path $script:RepoRoot 'DeployWorkstation.ps1'

    $tokens      = $null
    $parseErrors = $null
    $script:Ast  = [System.Management.Automation.Language.Parser]::ParseFile($script:ScriptPath, [ref]$tokens, [ref]$parseErrors)
    $script:ParseErrors = $parseErrors

    # Lookup tables / state defined at script level
    $variableNames = @(
        '$script:Version', '$script:Strings', '$script:Summary', '$script:ManagedApps',
        '$script:WingetMinVersion', '$script:WingetModern',
        '$script:WingetOkCodes', '$script:WingetRebootOkCodes', '$script:WingetTransientCodes',
        '$script:WingetNotFoundCode', '$script:WingetInstallInProgressCode', '$script:ResolvedIds',
        '$script:AppxRemovalPatterns', '$script:WingetRemovalApps'
    )
    $assignments = $script:Ast.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
        $n.Parent -is [System.Management.Automation.Language.NamedBlockAst]
    }, $true) | Where-Object { $_.Left.Extent.Text -in $variableNames }
    foreach ($a in $assignments) { . ([scriptblock]::Create($a.Extent.Text)) }

    $functionNames = @(
        'T', 'ConvertTo-HtmlSafe', 'Format-WingetExitCode', 'Get-WingetFailReason',
        'Get-WingetVersionString', 'Test-WingetVersionOk', 'Get-WingetCompatArgs',
        'Get-WingetIdStatus', 'Test-WingetIdExists', 'Resolve-WingetPackageId',
        'Invoke-WingetWithRetry', 'Write-WingetDiagnostics', 'Get-UninstallCommand',
        'Remove-WingetApps', 'Get-WingetListRows', 'Get-WingetListIds', 'Test-AppxErrorCode', 'Remove-AppxPackages', 'Export-HtmlReport',
        'New-StructuredRunReport', 'Protect-SpreadsheetCell', 'ConvertTo-StructuredRunCsv',
        'Write-NewRunReportFile', 'Export-StructuredRunReports'
    )
    $functions = $script:Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
                 Where-Object { $_.Name -in $functionNames }
    foreach ($f in $functions) { . ([scriptblock]::Create($f.Extent.Text)) }

    $script:Lang = $script:Strings['en-US']

    # ---- Fakes for the script's side-effecting helpers ----
    function Write-Log { param([string]$Message, [string]$Level = 'INFO') $global:DWT_Log.Add("[$Level] $Message") }
    function Add-Result {
        param([string]$Section, [string]$Item, [string]$Status, [string]$Detail = '')
        $global:DWT_Results.Add(@{ Section = $Section; Item = $Item; Status = $Status; Detail = $Detail })
    }
    function Set-PhaseProgress { }
    function Clear-PhaseProgress { }

    # Fake winget: records each call and asks the current handler for an exit code / output
    function winget {
        $line = ($args | ForEach-Object { "$_" }) -join ' '
        $global:DWT_WingetCalls.Add($line)
        $r = & $global:DWT_WingetHandler $line
        $global:LASTEXITCODE = [int]$r.Code
        $r.Out
    }

    # Safety: some tests drive uninstall logic — refuse to run if `winget` would reach the real tool
    if ((Get-Command winget).CommandType -ne 'Function') { throw 'winget fake is not in effect; aborting tests' }

    function Reset-Fakes {
        param([scriptblock]$Handler = { @{ Code = 0 } })
        $global:DWT_WingetHandler = $Handler
        $global:DWT_WingetCalls   = [System.Collections.Generic.List[string]]::new()
        $global:DWT_Log           = [System.Collections.Generic.List[string]]::new()
        $global:DWT_Results       = [System.Collections.Generic.List[hashtable]]::new()
        $global:DWT_Attempt       = 0
        $script:ResolvedIds       = @{}
        $script:WingetModern      = $true
        $script:Summary.RebootNeeded = $false
    }
    Reset-Fakes
}

AfterAll {
    Remove-Variable -Scope Global -Name DWT_WingetHandler, DWT_WingetCalls, DWT_Log, DWT_Results, DWT_Attempt -ErrorAction SilentlyContinue
}

Describe 'DeployWorkstation Prerequisites' {
    Context 'System Requirements' {
        It 'Should be running on Windows 10 or 11' -Skip:($env:OS -ne 'Windows_NT') {
            [System.Environment]::OSVersion.Version.Major | Should -BeGreaterOrEqual 10
        }

        It 'Should have PowerShell 5.1 or later' {
            $PSVersionTable.PSVersion.Major | Should -BeGreaterOrEqual 5
        }

        # Connectivity is a deployment input, not a regression-suite prerequisite.
        # Offline and unavailable-source behavior is exercised with fake winget.
    }

    Context 'File Structure' {
        It 'Should have main script file' {
            Test-Path (Join-Path $script:RepoRoot 'DeployWorkstation.ps1') | Should -Be $true
        }

        It 'Should have launcher script' {
            Test-Path (Join-Path $script:RepoRoot 'DeployWorkstation.bat') | Should -Be $true
        }

        It 'Should have quick start launcher script' {
            Test-Path (Join-Path $script:RepoRoot 'QuickStart.cmd') | Should -Be $true
        }

        It 'Should have configuration directory' {
            Test-Path (Join-Path $script:RepoRoot 'Config') | Should -Be $true
        }
    }
}

Describe 'Configuration Validation' {
    Context 'JSON Configuration Files' {
        It 'Should have valid JSON format: <Name>' -ForEach $configCases {
            { Get-Content $Path -Raw | ConvertFrom-Json } | Should -Not -Throw
        }

        It 'Should have at least one example configuration' {
            @(Get-ChildItem (Join-Path $script:RepoRoot 'config/Examples/*.json')).Count | Should -BeGreaterThan 0
        }
    }
}

Describe 'WinGet Availability' {
    # winget.exe (not `winget`) so these hit the real tool rather than the fake above
    Context 'Package Manager' {
        It 'Should have WinGet available' -Skip:(-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
            { winget.exe --version } | Should -Not -Throw
        }

        It 'Should be able to search for packages' -Skip:(-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
            winget.exe search --id Google.Chrome --exact --source winget --accept-source-agreements | Should -Not -BeNullOrEmpty
        }
    }
}

Describe 'Script integrity' {
    It 'parses without syntax errors' {
        $script:ParseErrors | Should -BeNullOrEmpty
    }

    It 'keeps string literals ASCII (the file has no BOM, so PS 5.1 would print mojibake)' {
        $tokens = $null; $errs = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($script:ScriptPath, [ref]$tokens, [ref]$errs)
        $tokens | Where-Object {
            $_.Kind -in 'StringLiteral', 'StringExpandable', 'HereStringLiteral', 'HereStringExpandable' -and $_.Text -match '[^\x00-\x7F]'
        } | ForEach-Object { "L$($_.Extent.StartLineNumber): $($_.Text)" } | Should -BeNullOrEmpty
    }

    It 'is plain ASCII throughout (PS 5.1 reads BOM-less files as ANSI)' {
        $bytes = [System.IO.File]::ReadAllBytes($script:ScriptPath)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }

    It 'does not abort the whole run when winget is missing' {
        Get-Content $script:ScriptPath -Raw | Should -Not -Match "throw 'Winget not available'"
    }

    It 'does not let a Group Policy execution policy raise an error' {
        $line = Select-String -Path $script:ScriptPath -Pattern 'Set-ExecutionPolicy -Scope' | Select-Object -First 1
        $line.Line | Should -Match '^\s*try\s*\{.*-ErrorAction Stop.*catch'
    }

    It 'has the same localization keys in en-US and es-ES' {
        $en = @($script:Strings['en-US'].Keys | Sort-Object)
        $es = @($script:Strings['es-ES'].Keys | Sort-Object)
        Compare-Object $en $es | Should -BeNullOrEmpty
    }

    It 'defines every localization key the script uses' {
        $used = $script:Ast.FindAll({
                    param($n)
                    $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'T'
                }, $true) |
                ForEach-Object { $_.CommandElements[1] } |
                Where-Object { $_ -is [System.Management.Automation.Language.StringConstantExpressionAst] } |
                ForEach-Object { $_.Value } | Sort-Object -Unique
        @($used).Count | Should -BeGreaterThan 50
        $used | Where-Object { -not $script:Strings['en-US'].ContainsKey($_) } | Should -BeNullOrEmpty
    }

    It 'uses one version number across the script and launchers' {
        $v = [regex]::Escape($script:Version)
        $script:Strings['en-US'].Started | Should -Match "v$v\b"
        $script:Strings['es-ES'].Started | Should -Match "v$v\b"
        Get-Content (Join-Path $script:RepoRoot 'DeployWorkstation.bat') -Raw | Should -Match "Launcher v$v\b"
        Get-Content (Join-Path $script:RepoRoot 'QuickStart.cmd') -Raw       | Should -Match "Quick Start v$v\b"
    }

    It 'passes -NoPause from both launchers (they pause themselves)' {
        Get-Content (Join-Path $script:RepoRoot 'DeployWorkstation.bat') -Raw | Should -Match 'DeployWorkstation\.ps1" -NoPause'
        @(Select-String -Path (Join-Path $script:RepoRoot 'QuickStart.cmd') -Pattern 'powershell\.exe').Count |
            Should -Be @(Select-String -Path (Join-Path $script:RepoRoot 'QuickStart.cmd') -Pattern 'powershell\.exe.*-NoPause').Count
    }
}

Describe 'Winget exit-code tables' {
    It 'labels NO_APPLICATIONS_FOUND correctly' {
        Format-WingetExitCode $script:WingetNotFoundCode | Should -Be '0x8A150014'
    }

    It 'labels INSTALL_IN_PROGRESS correctly' {
        Format-WingetExitCode $script:WingetInstallInProgressCode | Should -Be '0x8A150102'
    }

    It 'retries download failures and install-in-progress' {
        $hex = $script:WingetTransientCodes | ForEach-Object { Format-WingetExitCode $_ }
        $hex | Should -Contain '0x8A150008'
        $hex | Should -Contain '0x8A150102'
        $hex | Should -Contain '0x8A150107'
    }

    It 'never retries restart codes as network errors' {
        $hex = $script:WingetTransientCodes | ForEach-Object { Format-WingetExitCode $_ }
        foreach ($code in '0x8A150109', '0x8A15010A', '0x8A15010B') { $hex | Should -Not -Contain $code }
    }

    It 'counts restart-to-finish as success' {
        $script:WingetRebootOkCodes | ForEach-Object { Format-WingetExitCode $_ } | Should -Contain '0x8A150109'
    }

    It 'gives a readable reason for known codes' {
        Get-WingetFailReason -ExitCode -1978334974 | Should -Match 'in progress'
        Get-WingetFailReason -ExitCode -1978335224 | Should -Match 'download'
    }

    It 'falls back to the hex code for unknown codes' {
        Get-WingetFailReason -ExitCode -1978335000 | Should -Match '0x8A1500E8'
    }
}

Describe 'Winget version handling' {
    BeforeEach { Reset-Fakes }

    It 'treats "<Version>" as up to date = <Expected>' -ForEach @(
        @{ Version = '1.9.25200'; Expected = $true  }
        @{ Version = '1.10.340';  Expected = $true  }
        @{ Version = '1.4.0';     Expected = $true  }
        @{ Version = '1.3.2691';  Expected = $false }
        @{ Version = '1.2';       Expected = $false }
        @{ Version = '';          Expected = $true  }
        @{ Version = 'garbage';   Expected = $true  }
    ) {
        Test-WingetVersionOk -VersionString $Version | Should -Be $Expected
    }

    It 'reads the version from noisy multi-line output' {
        Reset-Fakes -Handler { @{ Code = 0; Out = @('', 'v1.9.25200') } }
        Get-WingetVersionString | Should -Be '1.9.25200'
    }

    It 'adds the newer flags when winget is current' {
        (Get-WingetCompatArgs -Verb 'upgrade') -join ' ' | Should -Be '--include-unknown --disable-interactivity'
        (Get-WingetCompatArgs -Verb 'install') -join ' ' | Should -Be '--disable-interactivity'
    }

    It 'omits the newer flags in compatibility mode' {
        $script:WingetModern = $false
        @(Get-WingetCompatArgs -Verb 'install').Count | Should -Be 0
        @(Get-WingetCompatArgs -Verb 'upgrade').Count | Should -Be 0
    }
}

Describe 'Resolve-WingetPackageId' {
    BeforeAll {
        $script:Chrome = @{ Id = 'Google.Chrome'; Name = 'Google Chrome'; Fallbacks = @('Google.Chrome.EXE') }
    }
    BeforeEach { Reset-Fakes }

    It 'returns the primary ID when it exists' {
        Reset-Fakes -Handler { @{ Code = 0 } }
        Resolve-WingetPackageId -App $script:Chrome | Should -Be 'Google.Chrome'
    }

    It 'uses a fallback ID when the primary ID is gone' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -match '^show --id Google\.Chrome\.EXE ') { return @{ Code = 0 } }
            @{ Code = -1978335212 }
        }
        Resolve-WingetPackageId -App $script:Chrome | Should -Be 'Google.Chrome.EXE'
    }

    It 'adopts an unambiguous winget search result' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'search*')                   { return @{ Code = 0; Out = @('Name     Id       Version Source', '------', 'Foo App  Foo.App  1.2.3   winget') } }
            if ($line -match '^show --id Foo\.App ')      { return @{ Code = 0 } }
            @{ Code = -1978335212 }
        }
        Resolve-WingetPackageId -App @{ Id = 'Old.Foo'; Name = 'Foo App' } | Should -Be 'Foo.App'
    }

    It 'returns $null (and caches it) when the ID is confirmed missing everywhere' {
        Reset-Fakes -Handler { @{ Code = -1978335212 } }
        Resolve-WingetPackageId -App $script:Chrome | Should -BeNullOrEmpty
        $script:ResolvedIds.ContainsKey('Google.Chrome') | Should -Be $true
    }

    It 'does not misreport an offline machine as "ID not found"' {
        Reset-Fakes -Handler { @{ Code = -2147012894 } }   # 0x80072EE2 WinHTTP timeout
        Resolve-WingetPackageId -App $script:Chrome | Should -Be 'Google.Chrome'
        $script:ResolvedIds.ContainsKey('Google.Chrome') | Should -Be $false
        ($global:DWT_Log -join "`n") | Should -Match 'Could not verify'
        ($global:DWT_Log -join "`n") | Should -Not -Match 'not found in winget source'
    }
}

Describe 'Invoke-WingetWithRetry' {
    BeforeEach { Reset-Fakes }

    It 'returns immediately on success' {
        Reset-Fakes -Handler { @{ Code = 0; Out = 'ok' } }
        $r = Invoke-WingetWithRetry -Arguments @('install', '--id', 'A') -AppName 'A' -RetryDelaySec 0
        $r.ExitCode | Should -Be 0
        $global:DWT_WingetCalls.Count | Should -Be 1
    }

    It 'retries a transient error and then succeeds' {
        Reset-Fakes -Handler { $global:DWT_Attempt++; if ($global:DWT_Attempt -eq 1) { @{ Code = -1978334974 } } else { @{ Code = 0 } } }
        $r = Invoke-WingetWithRetry -Arguments @('install', '--id', 'A') -AppName 'A' -RetryDelaySec 0
        $r.ExitCode | Should -Be 0
        $global:DWT_WingetCalls.Count | Should -Be 2
    }

    It 'gives up after MaxRetries' {
        Reset-Fakes -Handler { @{ Code = -1978335224 } }
        $r = Invoke-WingetWithRetry -Arguments @('install', '--id', 'A') -AppName 'A' -MaxRetries 2 -RetryDelaySec 0
        $r.ExitCode | Should -Be -1978335224
        $global:DWT_WingetCalls.Count | Should -Be 3
    }

    It 'does not retry permanent errors' {
        Reset-Fakes -Handler { @{ Code = -1978334961 } }   # blocked by policy
        $null = Invoke-WingetWithRetry -Arguments @('install', '--id', 'A') -AppName 'A' -RetryDelaySec 0
        $global:DWT_WingetCalls.Count | Should -Be 1
    }

    It 'stops on caller-supplied stop codes' {
        Reset-Fakes -Handler { @{ Code = -1978335212 } }
        $r = Invoke-WingetWithRetry -Arguments @('upgrade', '--id', 'A') -AppName 'A' -StopCodes @(-1978335212) -RetryDelaySec 0
        $r.ExitCode | Should -Be -1978335212
        $global:DWT_WingetCalls.Count | Should -Be 1
    }

    It 'refreshes the winget source before retrying a hash mismatch' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'source*') { return @{ Code = 0 } }
            $global:DWT_Attempt++
            if ($global:DWT_Attempt -eq 1) { @{ Code = -1978335215 } } else { @{ Code = 0 } }
        }
        $null = Invoke-WingetWithRetry -Arguments @('install', '--id', 'A') -AppName 'A' -RetryDelaySec 0
        $global:DWT_WingetCalls | Should -Contain 'source update --name winget'
    }

    It 'passes the exact argument list, with no blanks in compatibility mode' {
        $script:WingetModern = $false
        $wingetArgs = @('install', '--id', 'A', '--exact') + @(Get-WingetCompatArgs -Verb 'install')
        $null = Invoke-WingetWithRetry -Arguments $wingetArgs -AppName 'A' -RetryDelaySec 0
        $global:DWT_WingetCalls[0] | Should -Be 'install --id A --exact'
    }
}

Describe 'Remove-WingetApps' {
    BeforeEach { Reset-Fakes }

    It 'skips the uninstall when winget list finds nothing' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'list*') { return @{ Code = -1978335212; Out = 'No installed package found matching input criteria.' } }
            @{ Code = 0 }
        }
        Remove-WingetApps -Apps @(@{ Name = 'Clipchamp'; Ids = @('*Clipchamp*') })
        $global:DWT_WingetCalls | Where-Object { $_ -like 'uninstall*' } | Should -BeNullOrEmpty
        $global:DWT_Results[0].Status | Should -Be 'SKIPPED'
    }

    It 'counts a restart-to-finish uninstall as removed and flags a restart' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'list*') { return @{ Code = 0; Out = @('Name      Id                   Version', 'Clipchamp Clipchamp.Clipchamp  1.0') } }
            @{ Code = -1978334967 }   # 0x8A150109
        }
        Remove-WingetApps -Apps @(@{ Name = 'Clipchamp'; Ids = @('*Clipchamp*') })
        $global:DWT_Results[0].Status | Should -Be 'OK'
        $script:Summary.RebootNeeded  | Should -Be $true
    }

    It 'does not report restart-required-first as "not installed"' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'list*') { return @{ Code = 0; Out = @('Name      Id                   Version', 'Clipchamp Clipchamp.Clipchamp  1.0') } }
            @{ Code = -1978334966 }   # 0x8A15010A
        }
        Remove-WingetApps -Apps @(@{ Name = 'Clipchamp'; Ids = @('*Clipchamp*') })
        $global:DWT_Results[0].Status | Should -Be 'WARN'
        $script:Summary.RebootNeeded  | Should -Be $true
    }
}

Describe 'Get-WingetListIds' {
    It 'reads IDs from a table whose names contain spaces' {
        $out = @(
            'Name                         Id                          Version   Source',
            '---------------------------------------------------------------------------',
            'Xbox                         9MV0B5HZVK9Z                1.0       msstore',
            'Xbox Game Bar Plugin         Microsoft.XboxGameOverlay   1.54.4001',
            'Xbox Identity Provider       Microsoft.XboxIdentityProv  12.95.3001'
        )
        Get-WingetListIds -Lines $out | Should -Be @('9MV0B5HZVK9Z', 'Microsoft.XboxGameOverlay', 'Microsoft.XboxIdentityProv')
    }

    It 'ignores the progress spinner and works without a separator line' {
        $out = @("   - `r   \ `rName      Id                   Version", 'Clipchamp Clipchamp.Clipchamp  1.0')
        Get-WingetListIds -Lines $out | Should -Be @('Clipchamp.Clipchamp')
    }

    It 'accepts a localized upper-case ID header' {
        $out = @('Name    ID            Version', '-------------------------', 'Teams   MSTeams_8wek  1.0')
        Get-WingetListIds -Lines $out | Should -Be @('MSTeams_8wek')
    }

    It 'returns nothing for output without a table' {
        @(Get-WingetListIds -Lines @('No installed package found matching input criteria.')).Count | Should -Be 0
    }

    It 'returns each row with its name, keeping rows that share an ID' {
        $out = @(
            'Name                              Id               Version',
            '-------------------------------------------------------------',
            'Microsoft Edge                    Microsoft.Teams  131.0',
            'Microsoft Teams (work or school)  Microsoft.Teams  25.1'
        )
        $rows = @(Get-WingetListRows -Lines $out)
        $rows.Count   | Should -Be 2
        $rows[0].Name | Should -Be 'Microsoft Edge'
        $rows[1].Name | Should -Be 'Microsoft Teams (work or school)'
        @(Get-WingetListIds -Lines $out) | Should -Be @('Microsoft.Teams')
    }
}

Describe 'Remove-WingetApps only removes listed package IDs' {
    BeforeEach { Reset-Fakes }

    It 'removes listed IDs by exact ID and leaves other name matches alone' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'list --name*') {
                return @{ Code = 0; Out = @(
                    'Name                          Id                                Version',
                    '-------------------------------------------------------------------------',
                    'Remote Desktop                Microsoft.RemoteDesktopClient     1.2.6',
                    'Remote Desktop Manager        Devolutions.RemoteDesktopManager  2025.1') }
            }
            if ($line -like 'list --id Microsoft.RemoteDesktopClient*') {
                return @{ Code = 0; Out = @(
                    'Name            Id                             Version',
                    '-------------------------------------------------------',
                    'Remote Desktop  Microsoft.RemoteDesktopClient  1.2.6') }
            }
            @{ Code = 0 }
        }
        Remove-WingetApps -Apps @(@{ Name = 'Remote Desktop'; Ids = @('*Microsoft.RemoteDesktop*') })
        # --disable-interactivity must arrive as ONE argument (5.4 splatted a bare string,
        # which passes it one character per argument and makes every uninstall fail)
        $global:DWT_WingetCalls | Should -Contain 'uninstall --id Microsoft.RemoteDesktopClient --exact --silent --force --accept-source-agreements --disable-interactivity'
        $global:DWT_WingetCalls | Where-Object { $_ -like '*Devolutions*' -and $_ -like 'uninstall*' } | Should -BeNullOrEmpty
        $global:DWT_WingetCalls | Where-Object { $_ -like 'uninstall --name*' } | Should -BeNullOrEmpty
        @($global:DWT_Results | Where-Object { $_.Status -eq 'OK' }).Count | Should -Be 1
        ($global:DWT_Log -join "`n") | Should -Match 'Devolutions\.RemoteDesktopManager'
    }

    It 'skips when only unrelated apps match the name (classic Outlook)' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'list*') {
                return @{ Code = 0; Out = @(
                    'Name                                Id               Version',
                    '-------------------------------------------------------------',
                    'Microsoft Outlook LTSC              Microsoft.Office 16.0') }
            }
            @{ Code = 0 }
        }
        Remove-WingetApps -Apps @(@{ Name = 'Outlook'; Ids = @('*Microsoft.OutlookForWindows*') })
        $global:DWT_WingetCalls | Where-Object { $_ -like 'uninstall*' } | Should -BeNullOrEmpty
        $global:DWT_Results[0].Status | Should -Be 'SKIPPED'
    }

    It 'does not uninstall an ID that winget also reports for another app' {
        # winget has listed Microsoft Edge under the Microsoft.Teams ID (winget-cli issue 4312)
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'list --name*') {
                return @{ Code = 0; Out = @(
                    'Name                              Id               Version',
                    '-------------------------------------------------------------',
                    'Microsoft Teams (work or school)  Microsoft.Teams  25.1') }
            }
            if ($line -like 'list --id*') {
                return @{ Code = 0; Out = @(
                    'Name                              Id               Version',
                    '-------------------------------------------------------------',
                    'Microsoft Edge                    Microsoft.Teams  131.0',
                    'Microsoft Teams (work or school)  Microsoft.Teams  25.1') }
            }
            @{ Code = 0 }
        }
        Remove-WingetApps -Apps @(@{ Name = 'Teams'; Ids = @('Microsoft.Teams*') })
        $global:DWT_WingetCalls | Where-Object { $_ -like 'uninstall*' } | Should -BeNullOrEmpty
        $global:DWT_Results[0].Status | Should -Be 'WARN'
    }

    It 'does not uninstall when the exact-ID check returns a differently named app' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'list --name*') {
                return @{ Code = 0; Out = @('Name             Id               Version', '-------------------------------------------', 'Microsoft Teams  Microsoft.Teams  25.1') }
            }
            if ($line -like 'list --id*') {
                return @{ Code = 0; Out = @('Name             Id               Version', '-------------------------------------------', 'Microsoft Edge   Microsoft.Teams  131.0') }
            }
            @{ Code = 0 }
        }
        Remove-WingetApps -Apps @(@{ Name = 'Teams'; Ids = @('Microsoft.Teams*') })
        $global:DWT_WingetCalls | Where-Object { $_ -like 'uninstall*' } | Should -BeNullOrEmpty
    }

    It 'does not guess by name when the ID column cannot be read' {
        Reset-Fakes -Handler {
            param($line)
            if ($line -like 'list*') { return @{ Code = 0; Out = @('something unexpected') } }
            @{ Code = 0 }
        }
        Remove-WingetApps -Apps @(@{ Name = 'Clipchamp'; Ids = @('*Clipchamp*') })
        $global:DWT_WingetCalls | Where-Object { $_ -like 'uninstall*' } | Should -BeNullOrEmpty
        $global:DWT_Results[0].Status | Should -Be 'SKIPPED'
    }
}

Describe 'Winget removal list' {
    It 'gives every entry a name and at least one ID pattern' {
        foreach ($app in $script:WingetRemovalApps) {
            $app.Name | Should -Not -BeNullOrEmpty
            @($app.Ids).Count | Should -BeGreaterThan 0
        }
    }

    It 'never matches the unrelated package ID <Id>' -ForEach @(
        @{ Id = 'Devolutions.RemoteDesktopManager' }, @{ Id = 'Microsoft.Sysinternals.RDCMan' },
        @{ Id = 'Microsoft.Office' }, @{ Id = 'Microsoft.Edge' }, @{ Id = 'Microsoft.EdgeWebView2Runtime' },
        @{ Id = 'GitHub.Copilot' }, @{ Id = 'Microsoft.WindowsTerminal' }, @{ Id = 'Microsoft.DesktopAppInstaller' }
    ) {
        $hits = foreach ($app in $script:WingetRemovalApps) { @($app.Ids | Where-Object { $Id -like $_ }) }
        @($hits) | Should -BeNullOrEmpty
    }

    It 'matches the package ID <Id>' -ForEach @(
        @{ Id = 'Microsoft.Teams' }, @{ Id = 'Microsoft.Teams.Classic' }, @{ Id = 'MSIX\MSTeams_25.1.0.0_x64__8wekyb3d8bbwe' },
        @{ Id = 'MSIX\Microsoft.OutlookForWindows_1.2025.0.0_x64__8wekyb3d8bbwe' }, @{ Id = 'Microsoft.RemoteDesktopClient' },
        @{ Id = 'Microsoft.OneDrive' }, @{ Id = 'Clipchamp.Clipchamp' }
    ) {
        $hits = foreach ($app in $script:WingetRemovalApps) { @($app.Ids | Where-Object { $Id -like $_ }) }
        @($hits).Count | Should -BeGreaterThan 0
    }
}

Describe 'Appx removal list' {
    It 'includes <Pattern>' -ForEach @(
        @{ Pattern = '*LinkedIn*' }, @{ Pattern = '*Facebook*' }, @{ Pattern = '*Instagram*' },
        @{ Pattern = '*TikTok*' },   @{ Pattern = '*king.com.*' }, @{ Pattern = '*MSTeams*' },
        @{ Pattern = '*MicrosoftTeams*' }, @{ Pattern = '*microsoft.windowscommunicationsapps*' },
        @{ Pattern = '*Microsoft.549981C3F5F10*' }
    ) {
        $script:AppxRemovalPatterns | Should -Contain $Pattern
    }

    It 'never matches core Windows app <Name>' -ForEach @(
        @{ Name = 'Microsoft.WindowsStore' }, @{ Name = 'Microsoft.WindowsCalculator' },
        @{ Name = 'Microsoft.Windows.Photos' }, @{ Name = 'Microsoft.WindowsCamera' },
        @{ Name = 'Microsoft.WindowsNotepad' }, @{ Name = 'Microsoft.WindowsTerminal' },
        @{ Name = 'Microsoft.DesktopAppInstaller' }, @{ Name = 'Microsoft.ZuneMusic' },
        @{ Name = 'Microsoft.Paint' }, @{ Name = 'Microsoft.ScreenSketch' },
        @{ Name = 'Microsoft.SecHealthUI' }, @{ Name = 'Microsoft.StorePurchaseApp' }
    ) {
        @($script:AppxRemovalPatterns | Where-Object { $Name -like $_ }) | Should -BeNullOrEmpty
    }

    It 'recognises Appx error codes from the message or the HResult' {
        $byText = [System.Management.Automation.ErrorRecord]::new([Exception]::new('Deployment failed with HRESULT: 0x80073CFA'), 'x', 'NotSpecified', $null)
        Test-AppxErrorCode $byText '0x80073CFA' | Should -Be $true
        # HResult is read-only on .NET Framework (Windows PowerShell 5.1); set it via the constructor
        $ex = [System.Runtime.InteropServices.COMException]::new('Removal failed', -2147009286)
        $byHr = [System.Management.Automation.ErrorRecord]::new($ex, 'x', 'NotSpecified', $null)
        Test-AppxErrorCode $byHr '0x80073CFA' | Should -Be $true
        Test-AppxErrorCode $byHr '0x80073CF1' | Should -Be $false
    }
}

Describe 'Remove-AppxPackages result status' {
    BeforeAll {
        # Shadow every Appx/DISM command that the extracted function can call.
        # These stand-ins are used on both Windows and non-Windows runners.
        function Get-AppxPackage {
            [CmdletBinding()]
            param([switch]$AllUsers, [string]$Name, [string]$PackageTypeFilter)
            if ($PackageTypeFilter -eq 'Bundle') { return }
            @(
                [pscustomobject]@{ Name = 'Fixture.App.One'; PackageFullName = 'Fixture.App.One_1'; NonRemovable = $false; IsFramework = $false; PackageUserInformation = @() }
                [pscustomobject]@{ Name = 'Fixture.App.Two'; PackageFullName = 'Fixture.App.Two_1'; NonRemovable = $false; IsFramework = $false; PackageUserInformation = @() }
            ) | Where-Object { $_.Name -like $Name }
        }
        function Remove-AppxPackage {
            [CmdletBinding()]
            param([string]$Package, [switch]$AllUsers, [string]$User)
            $script:AppxFixtureCalls.Add($Package)
            if ($Package -in $script:AppxFixtureFailures) { throw 'Fixture removal failed' }
        }
        function Get-AppxProvisionedPackage {
            [CmdletBinding()]
            param([switch]$Online)
        }
        function Remove-AppxProvisionedPackage {
            [CmdletBinding()]
            param([switch]$Online, [string]$PackageName, [switch]$AllUsers)
            throw 'Unexpected provisioned package in fixture'
        }

        # Never permit a test to reach the workstation's real removal commands.
        foreach ($name in @('Get-AppxPackage', 'Remove-AppxPackage', 'Get-AppxProvisionedPackage', 'Remove-AppxProvisionedPackage')) {
            if ((Get-Command $name).CommandType -ne 'Function') { throw "$name fake is not in effect; aborting tests" }
        }
    }

    BeforeEach {
        Reset-Fakes
        $script:SavedAppxPatterns = $script:AppxRemovalPatterns
        $script:SavedAppxRemoved = $script:Summary.AppxRemoved
        $script:AppxRemovalPatterns = @('Fixture.App.*')
        $script:Summary.AppxRemoved = 0
        $script:AppxFixtureCalls = [System.Collections.Generic.List[string]]::new()
        $script:AppxFixtureFailures = @()
    }

    AfterEach {
        $script:AppxRemovalPatterns = $script:SavedAppxPatterns
        $script:Summary.AppxRemoved = $script:SavedAppxRemoved
    }

    It 'reports WARN when one package is removed and another fails' {
        $script:AppxFixtureFailures = @('Fixture.App.Two_1')
        Remove-AppxPackages
        $script:AppxFixtureCalls.Count | Should -Be 2
        $script:Summary.AppxRemoved | Should -Be 1
        $global:DWT_Results.Count | Should -Be 1
        $global:DWT_Results[0].Status | Should -Be 'WARN'
        $global:DWT_Results[0].Detail | Should -Match 'Fixture removal failed'
    }

    It 'reports OK when both packages are removed' {
        Remove-AppxPackages
        $script:AppxFixtureCalls.Count | Should -Be 2
        $script:Summary.AppxRemoved | Should -Be 2
        $global:DWT_Results.Count | Should -Be 1
        $global:DWT_Results[0].Status | Should -Be 'OK'
    }

    It 'still reports WARN when both package removals fail' {
        $script:AppxFixtureFailures = @('Fixture.App.One_1', 'Fixture.App.Two_1')
        Remove-AppxPackages
        $script:AppxFixtureCalls.Count | Should -Be 2
        $script:Summary.AppxRemoved | Should -Be 0
        $global:DWT_Results.Count | Should -Be 1
        $global:DWT_Results[0].Status | Should -Be 'WARN'
    }
}

Describe 'Get-UninstallCommand' {
    It 'turns an MSI /I entry into a silent /X uninstall' {
        $c = Get-UninstallCommand -UninstallString 'MsiExec.exe /I{12345678-1234-1234-1234-123456789ABC}'
        $c.IsMsi     | Should -Be $true
        $c.FilePath  | Should -Be 'MsiExec.exe'
        $c.Arguments | Should -Be '/X{12345678-1234-1234-1234-123456789ABC} /qn /norestart'
    }

    It 'adds silent switches to a quoted EXE uninstaller' {
        $c = Get-UninstallCommand -UninstallString '"C:\Program Files\McAfee\MSC\mcuihost.exe" /body:misp://MSCJsRes.dll::uninstall.html /id:uninstall'
        $c.IsMsi     | Should -Be $false
        $c.FilePath  | Should -Be 'C:\Program Files\McAfee\MSC\mcuihost.exe'
        $c.Arguments | Should -Be '/body:misp://MSCJsRes.dll::uninstall.html /id:uninstall /S /quiet'
    }

    It 'leaves existing silent switches alone' {
        (Get-UninstallCommand -UninstallString '"C:\x\uninst.exe" /silent').Arguments | Should -Be '/silent'
    }

    It 'handles an unquoted path that contains spaces' {
        $c = Get-UninstallCommand -UninstallString 'C:\Program Files\McAfee\uninst.exe /x'
        $c.FilePath  | Should -Be 'C:\Program Files\McAfee\uninst.exe'
        $c.Arguments | Should -Be '/x /S /quiet'
    }

    It 'adds silent switches when the uninstaller has no arguments' {
        (Get-UninstallCommand -UninstallString '"C:\x\uninst.exe"').Arguments | Should -Be '/S /quiet'
    }

    It 'prefers QuietUninstallString and uses it unchanged' {
        $c = Get-UninstallCommand -UninstallString '"C:\x\uninst.exe"' -QuietUninstallString '"C:\x\uninst.exe" --mode unattended'
        $c.Arguments | Should -Be '--mode unattended'
    }

    It 'returns $null when there is no uninstall string' {
        Get-UninstallCommand -UninstallString '' | Should -BeNullOrEmpty
    }
}

Describe 'Export-HtmlReport' {
    BeforeAll {
        # Report rendering takes deterministic host metadata on every test OS.
        function Get-CimInstance {
            param([string]$ClassName)
            if ($ClassName -ne 'Win32_Processor') { throw "Unexpected CIM class: $ClassName" }
            [pscustomobject]@{ Name = 'Synthetic test CPU' }
        }
        $script:OsInfo       = [pscustomobject]@{ Caption = 'Microsoft Windows 11 Pro'; TotalVisibleMemorySize = 16777216; LastBootUpTime = (Get-Date).AddHours(-5) }
        $script:OsBuild      = 26100
        $script:OsBuildFull  = '26100.4946'
        $script:OsDisplayVersion = '24H2'
        $script:OsArch       = 'arm64'
        $script:StartTime    = (Get-Date).AddMinutes(-3)
        $script:resolvedLang = 'en-US'
        $script:EventLog     = [System.Collections.Generic.List[hashtable]]::new()
        $script:Results      = [System.Collections.Generic.List[hashtable]]::new()
        $script:Results.Add(@{ Section = 'APP UPDATE'; Item = '<7-Zip>'; Status = 'OK'; Detail = 'Updated' })
    }
    BeforeEach {
        Reset-Fakes
        $script:ReportPath = Join-Path $TestDrive 'report.html'
    }

    It 'shows update counters and the restart notice in update mode' {
        $script:UpdateMode           = $true
        $script:Summary.AppsUpdated  = 3
        $script:Summary.AppsSkipped  = 2
        $script:Summary.RebootNeeded = $true
        Export-HtmlReport -OverallStatus 'WARNING'
        $html = Get-Content $script:ReportPath -Raw
        $html | Should -Match 'Apps Updated / OK'
        $html | Should -Match 'Apps Skipped'
        $html | Should -Match 'class="reboot"'
        $html | Should -Not -Match 'Apps Installed / OK'
        $html | Should -Match '&lt;7-Zip&gt;'
    }

    It 'shows install counters and the real script version in install mode' {
        $script:UpdateMode = $false
        Export-HtmlReport -OverallStatus 'SUCCESS'
        $html = Get-Content $script:ReportPath -Raw
        $html | Should -Match 'Apps Installed / OK'
        $html | Should -Match ">$([regex]::Escape($script:Version))<"
        $html | Should -Not -Match 'class="reboot"'
    }

    It 'shows the release, update revision and architecture' {
        $script:UpdateMode = $false
        Export-HtmlReport -OverallStatus 'SUCCESS'
        $html = Get-Content $script:ReportPath -Raw
        $html | Should -Match '>26100\.4946 \(24H2\)<'
        $html | Should -Match 'Architecture</div><div class="value">arm64<'
    }
}

Describe 'Opt-in structured run reports' {
    BeforeEach {
        Reset-Fakes
        $script:StartTime = (Get-Date).AddMinutes(-2)
        $script:OsBuild = 26100
        $script:OsUbr = 4946
        $script:OsDisplayVersion = '24H2'
        $script:OsArch = 'x64'
        $script:UpdateMode = $true
        $script:Summary.RebootNeeded = $true
        $script:Results = [System.Collections.Generic.List[hashtable]]::new()
    }

    It 'accepts an ordinary path with spaces and a trailing separator' {
        $binding = $script:Ast.ParamBlock.Parameters |
            Where-Object { $_.Name.VariablePath.UserPath -eq 'StructuredReportDirectory' }
        $probe = [scriptblock]::Create("param($($binding.Extent.Text)) `$StructuredReportDirectory")
        $path = 'C:\Report folder\'
        (& $probe -StructuredReportDirectory $path) | Should -BeExactly $path
    }

    It 'rejects quotes and control characters during binding before elevated handoff' {
        $binding = $script:Ast.ParamBlock.Parameters |
            Where-Object { $_.Name.VariablePath.UserPath -eq 'StructuredReportDirectory' }
        $probe = [scriptblock]::Create("param($($binding.Extent.Text)) `$StructuredReportDirectory")
        foreach ($bad in @('C:\Ordinary"folder', ("C:\Report" + [char]10 + 'folder'), ("C:\Report" + [char]0))) {
            { & $probe -StructuredReportDirectory $bad } | Should -Throw '*double quotes or control characters*'
        }
    }

    It 'exports warning outcomes to paired files without copying raw event logs' {
        $script:EventLog = @(@{ Message = 'Do not copy this raw log line' })
        $script:Results.Add(@{ Section = 'APP UPDATE'; Item = 'Demo'; Status = 'WARN'; Detail = " =1+1" })
        $report = New-StructuredRunReport -OverallStatus 'WARNING' -ExitCode 2
        $directory = Join-Path $TestDrive 'shared run reports'
        Export-StructuredRunReports -Directory $directory -Report $report
        $files = @(Get-ChildItem -LiteralPath $directory -File)
        $files.Count | Should -Be 2
        $rawJson = Get-Content -LiteralPath (Join-Path $directory "DeployWorkstation-$($report.RunId).json") -Raw
        $decoded = ConvertFrom-Json -InputObject $rawJson
        $decoded.SchemaVersion | Should -Be 1
        $decoded.OsBuild | Should -Be 26100
        $decoded.OsRelease | Should -Be '24H2'
        $decoded.OsUbr | Should -Be 4946
        $decoded.OsArchitecture | Should -Be 'x64'
        $decoded.ExitCode | Should -Be 2
        $decoded.OverallStatus | Should -Be 'WARNING'
        $decoded.Mode | Should -Be 'UPDATE'
        $decoded.RebootNeeded | Should -BeTrue
        @($decoded.Results).Count | Should -Be 1
        $decoded.Results[0].Detail | Should -BeExactly ' =1+1'
        $rawJson | Should -Not -Match 'Do not copy this raw log line'
        $rows = @(Import-Csv -LiteralPath (Join-Path $directory "DeployWorkstation-$($report.RunId).csv"))
        $rows.Count | Should -Be 2
        $rows[0].RecordType | Should -Be 'RUN'
        $rows[1].RecordType | Should -Be 'RESULT'
        $rows[1].Detail | Should -BeExactly "' =1+1"
        $rows[1].RunId | Should -Be $decoded.RunId
    }

    It 'represents a failed run without item rows and preserves CSV multiline text' {
        $failure = "Error writing x,`nLine with `"quotes`""
        $report = New-StructuredRunReport -OverallStatus 'FAILED' -ExitCode 1 -FatalError $failure
        $report.Results.Count | Should -Be 0
        $json = ConvertTo-Json -InputObject $report -Depth 6
        $json | Should -Match '"Results":\s*\[\s*\]'
        $row = ConvertTo-StructuredRunCsv -Report $report | ConvertFrom-Csv
        $row.RecordType | Should -Be 'RUN'
        $row.ExitCode | Should -Be '1'
        $row.Detail | Should -BeExactly $failure
    }

    It 'does not overwrite a file or leave a temporary file on a collision' {
        $directory = Join-Path $TestDrive 'collision'
        New-Item -Path $directory -ItemType Directory | Out-Null
        $path = Join-Path $directory 'existing.json'
        Set-Content -LiteralPath $path -Value 'first'
        { Write-NewRunReportFile -Path $path -Content 'second' -Encoding ([Text.Encoding]::UTF8) } | Should -Throw
        (Get-Content -LiteralPath $path) | Should -Be 'first'
        @(Get-ChildItem -LiteralPath $directory -Force).Count | Should -Be 1
    }

    It 'reports write failures without throwing from the optional exporter' {
        $path = Join-Path $TestDrive 'ordinary-file'
        Set-Content -LiteralPath $path -Value 'not a directory'
        $report = New-StructuredRunReport -OverallStatus 'SUCCESS' -ExitCode 0
        { Export-StructuredRunReports -Directory $path -Report $report } | Should -Not -Throw
        ($global:DWT_Log -join "`n") | Should -Match '\[WARN\] Could not save structured report'
        (Get-Content -LiteralPath $path) | Should -Be 'not a directory'
    }
}

Describe 'Batch file check' {
    BeforeAll {
        $script:BatchCheck = Join-Path $script:RepoRoot '.github/scripts/Test-BatchFiles.ps1'
        $script:BatchCopy  = Join-Path $TestDrive 'copy.cmd'
        $script:BatchText  = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'QuickStart.cmd'))
    }

    It 'passes the launchers in the repository' {
        & $script:BatchCheck | Out-Null
        $LASTEXITCODE | Should -Be 0
    }

    It 'fails when a goto has no matching label' {
        [IO.File]::WriteAllText($script:BatchCopy, $script:BatchText.Replace(':start', ':begin'))
        (& $script:BatchCheck -Path $script:BatchCopy) -join "`n" | Should -Match "label that doesn't exist: start"
        $LASTEXITCODE | Should -Be 1
    }

    It 'fails when a call has no matching label' {
        [IO.File]::WriteAllText($script:BatchCopy, "@echo off`r`ncall :missing`r`nexit /b 0`r`n")
        (& $script:BatchCheck -Path $script:BatchCopy) -join "`n" | Should -Match "label that doesn't exist: missing"
        $LASTEXITCODE | Should -Be 1
    }

    It 'fails on Linux line endings' {
        [IO.File]::WriteAllText($script:BatchCopy, $script:BatchText.Replace("`r`n", "`n"))
        (& $script:BatchCheck -Path $script:BatchCopy) -join "`n" | Should -Match 'without a Windows line ending'
        $LASTEXITCODE | Should -Be 1
    }
}

Describe 'Launcher exit code' {
    BeforeAll {
        # Runs a copy of the launcher next to a stand-in script, in a folder of
        # its own. DeployWorkstation.ps1 itself is never copied or started.
        function Invoke-LauncherCopy {
            param([string]$Choice, [string]$StandIn)
            $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            New-Item -Path $folder -ItemType Directory | Out-Null
            Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'DeployWorkstation.bat') -Destination $folder
            if ($StandIn) { Set-Content -LiteralPath (Join-Path $folder 'DeployWorkstation.ps1') -Value $StandIn -Encoding Ascii }
            $menuInput = Join-Path $folder 'input.txt'
            Set-Content -LiteralPath $menuInput -Value $Choice -Encoding Ascii
            $process = Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList '/d', '/c', '.\DeployWorkstation.bat' `
                -WorkingDirectory $folder -RedirectStandardInput $menuInput -RedirectStandardOutput (Join-Path $folder 'output.txt') `
                -NoNewWindow -PassThru
            $null = $process.Handle   # keeps ExitCode readable in Windows PowerShell 5.1
            if (-not $process.WaitForExit(60000)) {
                & "$env:SystemRoot\System32\taskkill.exe" /T /F /PID $process.Id | Out-Null
                throw 'The launcher did not end within 60 seconds.'
            }
            return [pscustomobject]@{
                ExitCode = $process.ExitCode
                Output   = [IO.File]::ReadAllText((Join-Path $folder 'output.txt'))
            }
        }
    }

    It 'ends with <Code> when the script ends with <Code>' -Skip:(-not $canRunLauncher) -ForEach @(
        @{ Code = 0; Message = 'completed successfully' }
        @{ Code = 1; Message = 'finished with errors' }
        @{ Code = 2; Message = 'completed with warnings' }
    ) {
        $run = Invoke-LauncherCopy -Choice '1' -StandIn "Write-Output 'stand-in ran'; exit $Code"
        $run.Output   | Should -Match 'stand-in ran'
        $run.Output   | Should -Match $Message
        $run.ExitCode | Should -Be $Code
    }

    It 'ends with 0 when the user picks Exit' -Skip:(-not $canRunLauncher) {
        $run = Invoke-LauncherCopy -Choice '6' -StandIn 'exit 2'
        $run.Output   | Should -Match 'Exiting'
        $run.ExitCode | Should -Be 0
    }

    It 'ends with 1 when the script is missing' -Skip:(-not $canRunLauncher) {
        (Invoke-LauncherCopy -Choice '1').ExitCode | Should -Be 1
    }
}
