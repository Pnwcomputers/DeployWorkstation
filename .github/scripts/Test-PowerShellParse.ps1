# Fails if any .ps1/.psm1/.psd1 file in the repo has a parse error.
# Written to run under both Windows PowerShell 5.1 and PowerShell 7.
$root  = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$files = Get-ChildItem -Path $root -Recurse -File -Include *.ps1, *.psm1, *.psd1 |
         Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' }

$failed = 0
foreach ($file in $files) {
    $tokens = $null; $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
    foreach ($e in $parseErrors) {
        $failed++
        $rel = $file.FullName.Substring($root.Path.Length + 1)
        Write-Output "::error file=$rel,line=$($e.Extent.StartLineNumber)::$($e.Message)"
    }
}

Write-Output ("PowerShell {0}: parsed {1} file(s), {2} parse error(s)" -f $PSVersionTable.PSVersion, $files.Count, $failed)
if ($failed -gt 0) { exit 1 }
