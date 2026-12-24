# self-check for AccessDb.psm1 additions (temp db; never touches data/data.accdb)
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-access.ps1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'framework\scripts\modules\AccessDb.psm1') -Force

$tmpDb = Join-Path $env:TEMP 'ite_check.accdb'
Remove-Item $tmpDb -Force -ErrorAction SilentlyContinue

$appJson = @{
    tables = @{
        customers = @{ fields = @(
            @{ name = 'Name';   type = 'text';   required = $true }
            @{ name = 'Amount'; type = 'number' }
            @{ name = 'Since';  type = 'date' }
            @{ name = 'Active'; type = 'bool' }
            @{ name = 'PrefId'; type = 'lookup' }
        ) }
        prefs = @{ fields = @( @{ name = 'Name'; type = 'text' } ) }
    }
}

$db = Initialize-Store -DbPath $tmpDb -AppJson $appJson
if (!(Test-Path $db)) { throw 'accdb not created' }

$conn = New-AccessConnection -DbPath $db
try {
    # base tables exist
    $tables = @(); foreach ($t in $conn.GetSchema('Tables').Rows) { if ([string]$t['TABLE_TYPE'] -eq 'TABLE') { $tables += [string]$t['TABLE_NAME'] } }
    foreach ($t in 'T_Log', 'M_Workflow', 'M_WorkflowStep', 'customers', 'prefs') {
        if ($tables -notcontains $t) { throw "missing table: $t" }
    }

    # typed roundtrip via Merge-Row (upsert insert path)
    $id1 = Merge-Row -Connection $conn -Table 'customers' -KeyField 'Name' -Row @{ Name = '山田太郎'; Amount = 1234.5; Since = (Get-Date '2020-04-01'); Active = $true;  PrefId = 1 }
    $id2 = Merge-Row -Connection $conn -Table 'customers' -KeyField 'Name' -Row @{ Name = '鈴木花子'; Amount = 10;    Since = (Get-Date '2021-08-15'); Active = $false; PrefId = 2 }
    if ($id1 -lt 1 -or $id2 -le $id1) { throw "ids not increasing: $id1, $id2" }

    $dt = Invoke-AccessQuery -Connection $conn -Sql 'SELECT * FROM [customers] ORDER BY Id'
    if ($dt.Rows.Count -ne 2) { throw "expected 2 rows, got $($dt.Rows.Count)" }
    if ([string]$dt.Rows[0]['Name'] -ne '山田太郎') { throw 'text roundtrip failed' }
    if ($dt.Rows[0]['Amount'] -ne 1234.5) { throw 'number roundtrip failed' }
    if ($dt.Rows[0]['Since'] -isnot [datetime]) { throw 'date roundtrip failed' }
    if ($dt.Rows[0]['Active'] -ne $true) { throw 'bool roundtrip failed' }

    # merge update path (no duplicate)
    $mid = Merge-Row -Connection $conn -Table 'customers' -KeyField 'Name' -Row @{ Name = '山田太郎'; Amount = 777 }
    if ($mid -ne $id1) { throw 'merge should update existing' }
    if ((Invoke-AccessQuery -Connection $conn -Sql 'SELECT COUNT(*) AS C FROM [customers]').Rows[0]['C'] -ne 2) { throw 'merge duplicated' }

    # null handling: lookup with null survives
    [void](Invoke-AccessNonQuery -Connection $conn -Sql "INSERT INTO [prefs] ([Name]) VALUES (?)" -Parameters @('東京都'))
    $nullRow = Merge-Row -Connection $conn -Table 'customers' -KeyField 'Name' -Row @{ Name = '佐藤'; PrefId = $null }
    $row = Invoke-AccessQuery -Connection $conn -Sql 'SELECT [PrefId] FROM [customers] WHERE [Name] = ?' -Parameters @('佐藤')
    if ($row.Rows[0]['PrefId'] -isnot [DBNull]) { throw 'null roundtrip failed' }

    # schema sync: add a column to an existing table (add-only)
    $appJson2 = @{ tables = @{ customers = @{ fields = @( @{ name = 'Name'; type = 'text' }, @{ name = 'NewCol'; type = 'text' } ) } } }
    Initialize-Store -DbPath $tmpDb -AppJson $appJson2 | Out-Null
    $dt2 = Invoke-AccessQuery -Connection $conn -Sql 'SELECT * FROM [customers] WHERE 1=0'
    if (-not ($dt2.Columns | Where-Object { $_.ColumnName -eq 'NewCol' })) { throw 'column sync failed' }
    if ((Invoke-AccessQuery -Connection $conn -Sql 'SELECT COUNT(*) AS C FROM [customers]').Rows[0]['C'] -lt 3) { throw 'rows lost after re-sync' }

    # idempotent second run: no error, no duplicates
    Initialize-Store -DbPath $tmpDb -AppJson $appJson2 | Out-Null
} finally { $conn.Close() }

Write-Host 'TASK1-V4 CHECK: ALL PASS'
