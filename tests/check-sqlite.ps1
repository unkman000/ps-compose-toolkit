# self-check for SqliteDb.psm1 (winsqlite3 pattern): store init / add-only sync / upsert / roundtrip / failure cases
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-sqlite.ps1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'framework\scripts\modules\SqliteDb.psm1') -Force

$tmp = Join-Path $env:TEMP ('ite_sqlite_' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$db = Join-Path $tmp 'app.db'
try {
    # --- exports ---
    foreach ($fn in 'New-SqliteConnection','Invoke-SqliteQuery','Invoke-SqliteNonQuery','Initialize-SqliteStore','Merge-SqliteRow','Get-SqliteLookupRows') {
        if (-not (Get-Command $fn -ErrorAction SilentlyContinue)) { throw "export missing: $fn" }
    }

    $field = @(
        [PSCustomObject]@{ name = 'Name';   type = 'text' }
        [PSCustomObject]@{ name = 'Amount'; type = 'number' }
        [PSCustomObject]@{ name = 'Since';  type = 'date' }
        [PSCustomObject]@{ name = 'Active'; type = 'bool' }
        [PSCustomObject]@{ name = 'PrefId'; type = 'lookup' }
    )
    $appJson = [PSCustomObject]@{ tables = [PSCustomObject]@{ customers = [PSCustomObject]@{ fields = $field }; prefs = [PSCustomObject]@{ fields = @([PSCustomObject]@{ name = 'Name'; type = 'text' }) } } }

    # --- 1. store init: file + base tables + app tables ---
    Initialize-SqliteStore -DbPath $db -AppJson $appJson | Out-Null
    if (!(Test-Path -LiteralPath $db)) { throw 'db file not created' }
    $cn = New-SqliteConnection -DbPath $db
    $tables = @(Invoke-SqliteQuery -Connection $cn -Sql "SELECT name FROM sqlite_master WHERE type='table'").Rows | ForEach-Object { [string]$_['name'] }
    foreach ($t in 'T_Log','M_Workflow','M_WorkflowStep','customers','prefs') {
        if ($tables -notcontains $t) { throw "table missing: $t" }
    }

    # --- 2. upsert: insert then update on same key keeps one row / same Id ---
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'INSERT INTO prefs ("Name") VALUES (?)' -Parameters @('東京都'))
    $prefs = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT "Id","Name" FROM prefs'
    $prefId = [long]$prefs.Rows[0]['Id']
    $id1 = Merge-SqliteRow -Connection $cn -Table 'customers' -KeyField 'Name' -Row @{ Name = '山田'; Amount = 100; Since = (Get-Date '2026-01-01'); Active = $true; PrefId = $prefId }
    $id2 = Merge-SqliteRow -Connection $cn -Table 'customers' -KeyField 'Name' -Row @{ Name = '山田'; Amount = 200; Since = (Get-Date '2026-01-02'); Active = $false; PrefId = $null }
    if ($id1 -ne $id2) { throw "upsert ids differ: $id1 / $id2" }
    $cust = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT * FROM customers'
    if ($cust.Rows.Count -ne 1) { throw "customers rows: $($cust.Rows.Count)" }
    if ([string]$cust.Rows[0]['Name'] -ne '山田') { throw 'japanese name roundtrip failed' }
    if ([double]$cust.Rows[0]['Amount'] -ne 200) { throw "amount not updated: $($cust.Rows[0]['Amount'])" }
    if ([long]$cust.Rows[0]['Active'] -ne 0) { throw "bool not updated to 0: $($cust.Rows[0]['Active'])" }
    if ($cust.Rows[0]['PrefId'] -ne [DBNull]::Value) { throw 'null lookup not stored as NULL' }
    if ([string]$cust.Rows[0]['Since'] -notmatch '^2026-01-02') { throw "date roundtrip failed: $($cust.Rows[0]['Since'])" }

    # --- 3. lookup rows ---
    $lk = Get-SqliteLookupRows -Connection $cn -Table 'prefs' -DisplayColumn 'Name'
    if ($lk.Rows.Count -ne 1 -or [string]$lk.Rows[0]['Name'] -ne '東京都') { throw 'lookup rows failed' }

    # --- 4. add-only sync: rerun keeps data, appends new column only ---
    $field2 = $field + [PSCustomObject]@{ name = 'Note'; type = 'text' }
    $appJson2 = [PSCustomObject]@{ tables = [PSCustomObject]@{ customers = [PSCustomObject]@{ fields = $field2 }; prefs = [PSCustomObject]@{ fields = @([PSCustomObject]@{ name = 'Name'; type = 'text' }) } } }
    Initialize-SqliteStore -DbPath $db -AppJson $appJson2 | Out-Null
    $cols = @(Invoke-SqliteQuery -Connection $cn -Sql 'PRAGMA table_info(customers)').Rows | ForEach-Object { [string]$_['name'] }
    if ($cols -notcontains 'Note') { throw 'add-only: Note column missing' }
    $again = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT "Id","Name","Amount" FROM customers'
    if ($again.Rows.Count -ne 1 -or [long]$again.Rows[0]['Id'] -ne $id1 -or [double]$again.Rows[0]['Amount'] -ne 200) { throw 'add-only sync destroyed data' }
    [void][WinSqlite]::close_v2($cn.Db)

    # --- 5. failure: corrupted db file must throw (not hang, not partial success) ---
    $bad = Join-Path $tmp 'bad.db'
    [System.IO.File]::WriteAllBytes($bad, [byte[]](0xDE,0xAD,0xBE,0xEF,0,0,0,0))
    $threw = $false
    try {
        $cnBad = New-SqliteConnection -DbPath $bad
        # SELECT 1 はファイルを読まないため、実読取を伴うクエリで発火させる
        [void](Invoke-SqliteQuery -Connection $cnBad -Sql 'SELECT name FROM sqlite_master')
        [void][WinSqlite]::close_v2($cnBad.Db)
    } catch { $threw = $true }
    if (!$threw) { throw 'corrupt db did not throw' }

    # --- 6. failure: unwritable path ( nonexistent drive ) must throw ---
    $threw = $false
    try { Initialize-SqliteStore -DbPath 'Z:\nope\app.db' | Out-Null } catch { $threw = $true }
    if (!$threw) { throw 'unwritable path did not throw' }

    Write-Host 'SQLITE CHECK: ALL PASS'
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}