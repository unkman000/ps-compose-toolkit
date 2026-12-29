# parse-check every ps1/psm1 in the tree; prints file:line for any syntax error
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
$bad = 0
Get-ChildItem $root -Recurse -Include *.ps1, *.psm1 | Where-Object { $_.FullName -notmatch '\\\.backup\\' } | ForEach-Object {
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$errors)
    if ($errors.Count -gt 0) {
        $bad++
        foreach ($e in $errors) { "PARSE ERR: {0}:{1} {2}" -f $_.Name, $e.Extent.StartLineNumber, $e.Message }
    }
}
if ($bad -eq 0) { "PARSE CHECK: ALL CLEAN" } else { exit 1 }
