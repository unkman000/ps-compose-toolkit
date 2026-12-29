# self-check for Task 4+5: AppLoader + sample app + ITE job (uses the REAL data.accdb)
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-apps.ps1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
foreach ($m in 'AppLoader', 'AccessDb', 'FileIo', 'Logger') {
    Import-Module (Join-Path $root "framework\scripts\modules\$m.psm1") -Force
}

# --- ETL入力フィクスチャ: 公開リポジトリはサンプルデータ非同梱の方針のため、欠落時のみ自己生成する ---
# 4行 = 有効2(山田太郎/鈴木花子) + 不正2(佐藤一郎=Amount非数値、空Name)。BOM無しUTF-8(実データと同一形式)
$fixtureCsv = Join-Path $root 'data\in\customers.csv'
if (!(Test-Path -LiteralPath $fixtureCsv)) {
    New-Item -ItemType Directory -Path (Split-Path $fixtureCsv -Parent) -Force | Out-Null
    [IO.File]::WriteAllLines($fixtureCsv, @('Name,Amount', '山田太郎,1234.5', '鈴木花子,10', '佐藤一郎,abc', ',999'))
}

# --- AppLoader ---
$apps = Import-Apps -AppsDir (Join-Path $root 'apps')
if ($apps.Count -lt 1 -or -not $apps['sample']) { throw 'sample app not loaded' }
$m = Get-MergedTables
if (-not $m.tables['customers'] -or -not $m.tables['prefs']) { throw 'merged tables missing' }
$job = $apps['sample'].jobs[0]
if ($job.name -ne 'import-customers') { throw 'job definition missing' }

# --- store sync against the real DB (add-only) ---
$global:BaseDir = $root
$global:DbPath = Join-Path $root 'data\data.accdb'
Initialize-Store -DbPath $global:DbPath -AppJson $m | Out-Null
$global:Cn = New-AccessConnection -DbPath $global:DbPath

try {
    # --- run the ITE job (via the GUI button path) ---
    $before = (Invoke-AccessQuery -Connection $global:Cn -Sql 'SELECT COUNT(*) AS C FROM [customers]').Rows[0]['C']
    $result = & (Join-Path $apps['sample'].Dir $job.script)
    "job result: $result"

    # --- DB reflects the 2 valid rows (skip rows are NOT inserted) ---
    $dt = Invoke-AccessQuery -Connection $global:Cn -Sql 'SELECT [Name], [Amount] FROM [customers] ORDER BY [Id]'
    $names = @(); foreach ($r in $dt.Rows) { $names += [string]$r['Name'] }
    if ($names -notcontains '山田太郎' -or $names -notcontains '鈴木花子') { throw 'valid rows missing in DB' }
    if ($names -contains '佐藤一郎') { throw 'invalid row was inserted (should be skipped)' }
    "customers rows: $($dt.Rows.Count) (was $before) -> $names -join ', '"

    # --- idempotency: rerun does not duplicate ---
    & (Join-Path $apps['sample'].Dir $job.script) | Out-Null
    $after = (Invoke-AccessQuery -Connection $global:Cn -Sql 'SELECT COUNT(*) AS C FROM [customers]').Rows[0]['C']
    if ($after -ne $dt.Rows.Count) { throw "rerun duplicated rows: $before -> $after" }

    # --- export file exists with OK/SKIP statuses ---
    $outCsv = Join-Path $root 'data\out\customers_result.csv'
    if (!(Test-Path $outCsv)) { throw 'output csv missing' }
    $outRows = @(Get-FileRows -Path $outCsv)
    if ($outRows.Count -ne 4) { throw "output rows: $($outRows.Count) (expected 4 = 2 OK + 2 SKIP)" }
    $skips = @($outRows | Where-Object { $_.Status -like 'SKIP*' })
    if ($skips.Count -ne 2) { throw "skip count: $($skips.Count)" }

    # --- log recorded in T_Log ---
    $lg = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT COUNT(*) AS C FROM [T_Log] WHERE [Source] = 'import-customers'"
    if ($lg.Rows[0]['C'] -lt 1) { throw 'no log rows written' }

    Write-Host 'TASK4+5 CHECK: ALL PASS'
} finally { $global:Cn.Close(); $global:Cn = $null }
