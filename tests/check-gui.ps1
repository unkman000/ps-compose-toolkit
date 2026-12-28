# GUI check: requires the app started by dev.cmd.
# Verifies: jobs registered / hello job run / completion status / BOM-fixed greeting text (F6 + R3 regression).
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
$uia = Join-Path $root 'tools\uia-app.ps1'
if (-not (Test-Path $uia)) { throw ('uia tool not found: ' + $uia) }

$helloTitle = [string]([char]0x6328) + [string]([char]0x62F6)  # "Aisatsu" title of the hello app
$doneMark   = [string]([char]0x5B8C) + [string]([char]0x4E86)  # "complete"
$konnichiwa = [string]([char]0x3053) + [string]([char]0x3093) + [string]([char]0x306B) + [string]([char]0x3061) + [string]([char]0x306F)

& $uia -Command dismiss | Out-Null

$jobs = & $uia -Command list
if (-not ($jobs | Where-Object { $_ -eq ('job: ' + $helloTitle) })) {
    throw ('hello job not registered in the combo: ' + ($jobs -join ' / '))
}

$sel = & $uia -Command select -Value $helloTitle
if ($sel -notlike ('selected: ' + $helloTitle)) { throw ('select failed: ' + $sel) }

$run = & $uia -Command run
if ($run -ne 'run clicked') { throw ('run failed: ' + $run) }

$out = & $uia -Command status -TimeoutSec 20
$final = ($out | Where-Object { $_ -like 'final: *' } | Select-Object -First 1) -replace '^final: ', ''
if (-not $final.StartsWith($doneMark)) { throw ('status did not reach completion: ' + $final) }
if (-not $final.Contains($konnichiwa)) { throw ('greeting text is wrong (BOM regression?): ' + $final) }

Write-Output ('GUI CHECK: ALL PASS (status=' + $final + ')')
