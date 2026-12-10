#Requires -Version 5.1
# Vendored contract 1.0.0. Authoritative source: PNWC-WinPE-Builder/toolkit.
Set-StrictMode -Version 2
$script:StatusCodes = @{ Succeeded = 0; Partial = 10; Failed = 20; Unavailable = 30; Cancelled = 40 }

function Assert-PnwcPath {
    param([Parameter(Mandatory)][string]$Path)
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path -match '(^|[\\/])\.\.?([\\/]|$)' -or
        $Path -match '[*?"<>|\x00-\x1f]|[. ]([\\/]|$)|(^|[\\/])(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\.|[\\/]|$)' -or
        $Path.Substring(2).Contains(':')) { throw 'Use an absolute local path without traversal or streams.' }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    if ($full -match '~[0-9]') { throw 'Use a long local path; short aliases are refused.' }
    $cursor = $full
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Redirected path refused: $cursor" }
        }
        $parent = [IO.Path]::GetDirectoryName($cursor)
        if ($parent -eq $cursor) { break }; $cursor = $parent
    }
    return $full
}

function Write-PnwcNewText {
    param([string]$Path, [string]$Text)
    [void](Assert-PnwcPath $Path)
    $stream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($Text)
        $stream.Write($bytes, 0, $bytes.Length); $stream.Flush()
    } finally { $stream.Dispose() }
}

function Initialize-PnwcCase {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CaseRoot, [Parameter(Mandatory)][string]$CaseId)
    if ($CaseId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$' -or
        $CaseId -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$') { throw 'CaseId must be a safe 1-64 character identifier.' }
    $root = Assert-PnwcPath $CaseRoot
    if ($root -eq [IO.Path]::GetPathRoot($root).TrimEnd('\')) { throw 'Choose a dedicated case parent directory.' }
    $directory = Assert-PnwcPath (Join-Path $root $CaseId)
    [void][IO.Directory]::CreateDirectory($directory)
    $metadataPath = Join-Path $directory 'case.json'
    if (-not (Test-Path -LiteralPath $metadataPath)) {
        # CreateNew arbitrates simultaneous initialization. Never replace case identity.
        try {
            Write-PnwcNewText $metadataPath (([ordered]@{ schemaVersion = '1.0'; caseId = $CaseId; createdUtc = [DateTime]::UtcNow.ToString('o') }) | ConvertTo-Json)
        } catch [IO.IOException] { if (-not (Test-Path -LiteralPath $metadataPath -PathType Leaf)) { throw } }
    }
    [void](Assert-PnwcPath $metadataPath)
    if ((Get-Item -LiteralPath $metadataPath -Force).Length -gt 16KB) { throw 'Case metadata exceeds size limit.' }
    $metadata = [IO.File]::ReadAllText($metadataPath) | ConvertFrom-Json -ErrorAction Stop
    if ($metadata.schemaVersion -cne '1.0' -or $metadata.caseId -cne $CaseId) { throw 'Case identity/schema mismatch.' }
    $result = [ordered]@{ CaseId = $CaseId; SchemaVersion = '1.0'; CaseDirectory = $directory }
    foreach ($name in @('Results', 'Logs', 'Reports', 'Recovery')) {
        $path = Assert-PnwcPath (Join-Path $directory $name)
        [void][IO.Directory]::CreateDirectory($path)
        $result[$name + 'Directory'] = $path
    }
    [pscustomobject]$result
}

function Get-PnwcCase {
    param([string]$CaseDirectory)
    $directory = Assert-PnwcPath $CaseDirectory
    if (-not (Test-Path -LiteralPath (Join-Path $directory 'case.json') -PathType Leaf)) { throw 'Initialize the case before writing or rendering results.' }
    Initialize-PnwcCase -CaseRoot ([IO.Path]::GetDirectoryName($directory)) -CaseId ([IO.Path]::GetFileName($directory))
}

function Assert-PnwcResult {
    param($Result, [string]$CaseId)
    foreach ($field in @('schemaVersion','caseId','resultId','timestampUtc','tool','toolVersion','status','exitCode','nativeExitCode','summary','artifacts','details')) {
        if (-not $Result.PSObject.Properties[$field]) { throw "Missing result field: $field" }
    }
    $guid = [guid]::Empty; $date = [DateTimeOffset]::MinValue
    if ($Result.schemaVersion -cne '1.0' -or $Result.caseId -cne $CaseId -or
        -not [guid]::TryParse($Result.resultId, [ref]$guid) -or
        -not [DateTimeOffset]::TryParse($Result.timestampUtc, [ref]$date) -or
        $Result.status -cnotin @('Succeeded','Partial','Failed','Unavailable','Cancelled') -or
        ($Result.exitCode -isnot [int] -and $Result.exitCode -isnot [long]) -or
        $Result.exitCode -ne $script:StatusCodes[[string]$Result.status] -or
        $Result.tool -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$' -or
        -not ($Result.toolVersion -is [string]) -or [string]::IsNullOrWhiteSpace($Result.toolVersion) -or
        -not ($Result.summary -is [string]) -or $Result.summary.Length -gt 8192 -or
        $Result.artifacts -isnot [Array]) { throw 'Invalid stage result contract.' }
    if ($Result.toolVersion.Length -gt 128 -or ($null -ne $Result.nativeExitCode -and
        $Result.nativeExitCode -isnot [int] -and $Result.nativeExitCode -isnot [long])) { throw 'Invalid version or native exit code.' }
    foreach ($artifact in $Result.artifacts) {
        if ($artifact -isnot [string] -or $artifact -match '(^[\\/]|:|(^|[\\/])\.\.?([\\/]|$))') { throw 'Artifacts must be relative case paths without traversal.' }
    }
}

function Write-PnwcStageResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CaseDirectory,
        [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$')][string]$Tool,
        [Parameter(Mandatory)][ValidateLength(1,128)][string]$ToolVersion,
        [Parameter(Mandatory)][ValidateSet('Succeeded','Partial','Failed','Unavailable','Cancelled')][string]$Status,
        [Parameter(Mandatory)][ValidateLength(0,8192)][AllowEmptyString()][string]$Summary,
        [string[]]$Artifacts = @(), [object]$Details = $null, [Nullable[int]]$NativeExitCode = $null
    )
    $case = Get-PnwcCase $CaseDirectory
    $Status = @('Succeeded','Partial','Failed','Unavailable','Cancelled') | Where-Object { $_ -ieq $Status }
    $id = [guid]::NewGuid().ToString('D')
    $result = [pscustomobject][ordered]@{
        schemaVersion = '1.0'; caseId = $case.CaseId; resultId = $id; timestampUtc = [DateTime]::UtcNow.ToString('o')
        tool = $Tool; toolVersion = $ToolVersion; status = $Status; exitCode = $script:StatusCodes[$Status]
        nativeExitCode = $NativeExitCode; summary = $Summary; artifacts = @($Artifacts); details = $Details
    }
    Assert-PnwcResult $result $case.CaseId
    foreach ($artifact in $Artifacts) { [void](Assert-PnwcPath (Join-Path $case.CaseDirectory $artifact)) }
    $json = $result | ConvertTo-Json -Depth 20
    if ([Text.Encoding]::UTF8.GetByteCount($json) -gt 2MB) { throw 'Stage result exceeds 2 MiB limit.' }
    $path = Join-Path $case.ResultsDirectory ($id + '.json')
    Write-PnwcNewText $path $json
    # One immutable JSONL log per stage avoids shared-file append races.
    Write-PnwcNewText (Join-Path $case.LogsDirectory ($id + '.jsonl')) (($result | Select-Object schemaVersion,caseId,resultId,timestampUtc,tool,toolVersion,status,exitCode,nativeExitCode,summary | ConvertTo-Json -Compress) + "`n")
    [pscustomobject]@{ Path = $path; Result = $result }
}

function Export-PnwcCaseReport {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CaseDirectory, [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9_-]{0,100}$')][string]$ReportName = ('case-' + [guid]::NewGuid().ToString('N')))
    $case = Get-PnwcCase $CaseDirectory
    $results = New-Object 'System.Collections.Generic.List[object]'
    $totalBytes = 0L
    $enumerator = [IO.Directory]::EnumerateFiles($case.ResultsDirectory, '*.json', [IO.SearchOption]::TopDirectoryOnly).GetEnumerator()
    try {
        while ($enumerator.MoveNext()) {
            if ($results.Count -ge 1000) { throw 'More than 1000 stage results; split/archive the case before rendering.' }
            $path = Assert-PnwcPath $enumerator.Current
            $size = (Get-Item -LiteralPath $path -Force).Length
            $totalBytes += $size
            if ($size -gt 2MB -or $totalBytes -gt 32MB) { throw 'Stage input exceeds the 2 MiB per-result or 32 MiB case limit; split/archive this case.' }
            $result = [IO.File]::ReadAllText($path) | ConvertFrom-Json -ErrorAction Stop
            Assert-PnwcResult $result $case.CaseId
            $results.Add($result)
        }
    } finally { if ($enumerator -is [IDisposable]) { $enumerator.Dispose() } }
    $ordered = @($results | Sort-Object timestampUtc,resultId)
    $prefix = Join-Path $case.ReportsDirectory $ReportName
    foreach ($extension in @('.json','.csv','.html')) {
        [void](Assert-PnwcPath ($prefix + $extension))
        if (Test-Path -LiteralPath ($prefix + $extension)) { throw 'Report already exists; choose a new ReportName.' }
    }
    function Encode([object]$Value) { [Net.WebUtility]::HtmlEncode([string]$Value) }
    $rows = @($ordered | ForEach-Object {
        '<tr><td>' + (Encode $_.timestampUtc) + '</td><td>' + (Encode $_.tool) + '</td><td>' + (Encode $_.toolVersion) + '</td><td>' + (Encode $_.status) + '</td><td>' + (Encode $_.exitCode) + '</td><td>' + (Encode $_.summary) + '<details><summary>Recorded details</summary><pre>' + (Encode (ConvertTo-Json -InputObject $_.details -Depth 20)) + '</pre><p>' + (Encode ($_.artifacts -join ', ')) + '</p></details></td></tr>'
    }) -join "`n"
    $html = '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>PNWC case ' + (Encode $case.CaseId) + '</title><style>body{font:16px system-ui,sans-serif;margin:2rem;color:#173047;background:#f4f7fa}header{background:#173047;color:white;padding:1.5rem;border-bottom:5px solid #38a89a}table{border-collapse:collapse;width:100%;background:white}th,td{padding:.7rem;text-align:left;border:1px solid #ccd8df;overflow-wrap:anywhere}small{display:block;margin:1rem 0}</style><header><b>PACIFIC NORTHWEST COMPUTERS</b><h1>Technician case ' + (Encode $case.CaseId) + '</h1></header><p>Recorded stage outcomes. Missing stages and unavailable observations are not passes.</p><small>Contract 1.0 · Generated ' + (Encode ([DateTime]::UtcNow.ToString('o'))) + ' · Physical WinPE build/boot and customer recovery are unverified.</small><table><thead><tr><th>UTC</th><th>Tool</th><th>Version</th><th>Status</th><th>Contract exit</th><th>Summary</th></tr></thead><tbody>' + $rows + '</tbody></table><p>See the companion JSON for native exit codes, details and artifact references. No external assets or scripts are loaded.</p></html>'
    Write-PnwcNewText ($prefix + '.json') (([ordered]@{ schemaVersion = '1.0'; caseId = $case.CaseId; results = $ordered }) | ConvertTo-Json -Depth 24)
    function CsvCell([object]$Value) {
        $s = [string]$Value
        if ($s -match '^\s*[=+@-]' -or $s -match '^[\t\r\n]') { return "'" + $s }
        return $s
    }
    $csv = @($ordered | ForEach-Object {
        [pscustomobject][ordered]@{ caseId = (CsvCell $_.caseId); resultId = $_.resultId; timestampUtc = $_.timestampUtc; tool = (CsvCell $_.tool); toolVersion = (CsvCell $_.toolVersion); status = $_.status; exitCode = $_.exitCode; nativeExitCode = $_.nativeExitCode; summary = (CsvCell $_.summary) }
    } | ConvertTo-Csv -NoTypeInformation) -join "`r`n"
    Write-PnwcNewText ($prefix + '.csv') $csv
    Write-PnwcNewText ($prefix + '.html') $html
    [pscustomobject]@{ Html = $prefix + '.html'; Json = $prefix + '.json'; Csv = $prefix + '.csv'; StageCount = $ordered.Count }
}

Export-ModuleMember -Function Initialize-PnwcCase,Write-PnwcStageResult,Export-PnwcCaseReport
