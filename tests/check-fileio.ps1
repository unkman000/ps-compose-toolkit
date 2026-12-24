# self-check for FileIo.psm1 (Task 2): CSV/Excel roundtrip incl. Japanese + Shift_JIS CSV
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-fileio.ps1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'framework\scripts\modules\FileIo.psm1') -Force

$tmp = Join-Path $env:TEMP ('ite_fileio_' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try {
    $rows = @(
        [PSCustomObject][ordered]@{ Name = '山田太郎'; Amount = '1234.5'; Note = 'テスト1' }
        [PSCustomObject][ordered]@{ Name = '鈴木花子'; Amount = '10';    Note = '' }
    )

    # --- CSV roundtrip ---
    $csv = Join-Path $tmp 'out.csv'
    Save-FileRows -Path $csv -Rows $rows
    $back = @(Get-FileRows -Path $csv)
    if ($back.Count -ne 2) { throw "csv rows: $($back.Count)" }
    if ($back[0].Name -ne '山田太郎' -or $back[0].Amount -ne '1234.5') { throw 'csv roundtrip failed' }

    # --- Shift_JIS (BOM-less) CSV input, like Japanese Excel ---
    $sjis = Join-Path $tmp 'sjis.csv'
    [System.IO.File]::WriteAllLines($sjis, @('氏名,金額', '山田,100'), [System.Text.Encoding]::GetEncoding(932))
    $sj = @(Get-FileRows -Path $sjis)
    if ($sj.Count -ne 1 -or $sj[0].'氏名' -ne '山田') { throw 'shift_jis csv failed' }

    # --- UTF-8 (BOM-less) CSV input ---
    $u8 = Join-Path $tmp 'utf8.csv'
    [System.IO.File]::WriteAllLines($u8, @('氏名,金額', '花子,200'), (New-Object System.Text.UTF8Encoding($false)))
    $u = @(Get-FileRows -Path $u8)
    if ($u.Count -ne 1 -or $u[0].'氏名' -ne '花子') { throw 'utf8 csv failed' }

    # --- Excel roundtrip ---
    $xls = Join-Path $tmp 'out.xlsx'
    Save-FileRows -Path $xls -Rows $rows
    if (!(Test-Path $xls)) { throw 'xlsx not created' }
    $xback = @(Get-FileRows -Path $xls)
    if ($xback.Count -ne 2) { throw "xlsx rows: $($xback.Count)" }
    if ($xback[0].Name -ne '山田太郎' -or $xback[0].Note -ne 'テスト1') { throw 'xlsx roundtrip failed' }

    Write-Host 'TASK2 CHECK: ALL PASS'
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
