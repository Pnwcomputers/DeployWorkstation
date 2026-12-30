# Checks the batch launchers without running them. Fails when a batch file has
# no eol=crlf rule in .gitattributes, has a line without a Windows line ending,
# or jumps (goto, call :label) to a label it doesn't have.
# Works in Windows PowerShell 5.1 and PowerShell 7. Default: every tracked file.
param([string[]]$Path)

$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$problems = New-Object System.Collections.Generic.List[string]

if (-not $Path) {
    Push-Location $repoRoot
    try {
        $tracked = @(git ls-files -- '*.bat' '*.cmd')
        foreach ($file in $tracked) {
            $eol = "$(git check-attr eol -- $file)" -replace '^.*: eol: ', ''
            if ($eol -ne 'crlf') { $problems.Add("file=$file::No eol=crlf rule in .gitattributes (got '$eol')") }
        }
    } finally { Pop-Location }
    if ($tracked.Count -eq 0) { $problems.Add('::No tracked batch files found, so nothing was checked') }
    $Path = @($tracked | ForEach-Object { Join-Path $repoRoot $_ })
}

foreach ($file in $Path) {
    $name = Split-Path $file -Leaf
    $text = [IO.File]::ReadAllText($file)
    $bare = [regex]::Matches($text, '(?<!\r)\n').Count
    if ($bare -gt 0) { $problems.Add("file=${name}::$bare line(s) without a Windows line ending") }

    $lines = $text -split '\r?\n'
    $labels = @($lines | ForEach-Object { if ($_ -match '^\s*:([\w.-]+)') { $Matches[1] } })
    for ($i = 0; $i -lt $lines.Count; $i++) {
        # Comments and printed text may mention goto.
        if ($lines[$i] -match '^\s*(::|@?rem(\s|$)|@?echo[\s.:])') { continue }
        foreach ($jump in [regex]::Matches($lines[$i], '(?i)\b(?:goto(?:\s*:|\s+)|call\s+:)([\w.-]+)')) {
            $target = $jump.Groups[1].Value
            if ($target -ne 'eof' -and $labels -notcontains $target) {
                $problems.Add("file=$name,line=$($i + 1)::Jump to a label that doesn't exist: $target")
            }
        }
    }
    "Checked $name ($($labels.Count) labels)"
}

$problems | ForEach-Object { "::error $_" }
if ($problems.Count -gt 0) { exit 1 }
'No batch file problems.'
exit 0
