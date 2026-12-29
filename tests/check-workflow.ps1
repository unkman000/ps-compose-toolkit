# self-check for Issue #4: app.json workflows → Sync-Workflows → Invoke-Workflow (GUI なし)
# 使うDBはテンポラリの捨て accdb (実DBに触れない)。
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-workflow.ps1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
foreach ($m in 'AppLoader', 'AccessDb', 'FileIo', 'Logger', 'SqlLoader', 'WorkflowRunner') {
    Import-Module (Join-Path $root "framework\scripts\modules\$m.psm1") -Force
}
$global:BaseDir = $root

# --- ETL入力フィクスチャ: 公開リポジトリはサンプルデータ非同梱の方針のため、欠落時のみ自己生成する ---
# 4行 = 有効2(山田太郎/鈴木花子) + 不正2(佐藤一郎=Amount非数値、空Name)。BOM無しUTF-8(実データと同一形式)
$fixtureCsv = Join-Path $root 'data\in\customers.csv'
if (!(Test-Path -LiteralPath $fixtureCsv)) {
    New-Item -ItemType Directory -Path (Split-Path $fixtureCsv -Parent) -Force | Out-Null
    [IO.File]::WriteAllLines($fixtureCsv, @('Name,Amount', '山田太郎,1234.5', '鈴木花子,10', '佐藤一郎,abc', ',999'))
}

# --- 1) 捨てDB + Sync-Workflows (app.json → マスタ) ---
# 出力先もテンポラリに隔離 (リポジトリ内 data/out/ には触らない: レビュー指摘)
$tmpDb  = Join-Path ([IO.Path]::GetTempPath()) ("wf_check_"     + [guid]::NewGuid().ToString('N') + '.accdb')
$tmpOut = Join-Path ([IO.Path]::GetTempPath()) ("wf_check_out_" + [guid]::NewGuid().ToString('N') + '.csv')
try {
$apps = Import-Apps -AppsDir (Join-Path $root 'apps')
if (-not $apps['sample']) { throw 'sample app not loaded' }
Initialize-Store -DbPath $tmpDb -AppJson (Get-MergedTables) | Out-Null
$global:Cn = New-AccessConnection -DbPath $tmpDb
Sync-Workflows -Connection $global:Cn | Out-Null

$w = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT [WorkflowId], [Name] FROM [M_Workflow] WHERE [WorkflowId] = 'import-customers'"
if ($w.Rows.Count -ne 1) { throw 'M_Workflow seed missing' }
$steps = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT [StepOrder], [ActionName] FROM [M_WorkflowStep] WHERE [WorkflowId] = 'import-customers' ORDER BY [StepOrder]"
if ($steps.Rows.Count -ne 3) { throw "M_WorkflowStep rows: $($steps.Rows.Count) (expected 3)" }
$actions = @(); foreach ($r in $steps.Rows) { $actions += [string]$r['ActionName'] }
if (($actions -join ',') -ne 'Import-Customers,Transfer-Customers,Export-Customers') { throw "step actions mismatch: $($actions -join ',')" }
"seed OK: import-customers / 3 steps ($($actions -join ' -> '))"

# --- 2) 再同期で増殖しない (DELETE→INSERT) ---
# 全件数の前後比較で全 Workflow の重複を検出しつつ、sample のステップ数も個別に確認する
$allBefore = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT COUNT(*) AS C FROM [M_WorkflowStep]"
Sync-Workflows -Connection $global:Cn | Out-Null
$c = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT COUNT(*) AS C FROM [M_WorkflowStep] WHERE [WorkflowId] = 'import-customers'"
if ([int]$c.Rows[0]['C'] -ne 3) { throw "resync left $($c.Rows[0]['C']) step rows for import-customers (expected 3)" }
$allAfter = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT COUNT(*) AS C FROM [M_WorkflowStep]"
if ([int]$allAfter.Rows[0]['C'] -ne [int]$allBefore.Rows[0]['C']) { throw "resync changed total step rows: $($allBefore.Rows[0]['C']) -> $($allAfter.Rows[0]['C'])" }
"resync OK: no duplicates"

# --- 3) 実Workflowを実行 (Invoke-Workflow → Action 順次実行) ---
# Export の出力先を DB マスタ側でテンポラリへ差し替え
# (リポジトリ内 data/out/ を保護しつつ「実行時は DB マスタの Parameters を使う」ことの検証も兼ねる)
$exportParams = @{ OutputPath = $tmpOut } | ConvertTo-Json -Compress
[void](Invoke-AccessNonQuery -Connection $global:Cn `
    -Sql "UPDATE [M_WorkflowStep] SET [Parameters] = ? WHERE [WorkflowId] = 'import-customers' AND [ActionName] = 'Export-Customers'" `
    -Parameters @($exportParams))
$outCsv = $tmpOut
$result = Invoke-Workflow -WorkflowId 'import-customers'
"workflow result: $result"
if (([string]$result) -notmatch 'imported ok=2 skip=2') { throw "unexpected result: $result" }

# DB反映 (有効2行のみ。skip行は入らない)
$dt = Invoke-AccessQuery -Connection $global:Cn -Sql 'SELECT [Name] FROM [customers] ORDER BY [Id]'
$names = @(); foreach ($r in $dt.Rows) { $names += [string]$r['Name'] }
if ($names -notcontains '山田太郎' -or $names -notcontains '鈴木花子') { throw "valid rows missing (workflow path): $($names -join ',')" }
if ($names -contains '佐藤一郎') { throw 'invalid row was inserted via workflow path' }

# 再実行で二重登録されない
Invoke-Workflow -WorkflowId 'import-customers' | Out-Null
$cnt = Invoke-AccessQuery -Connection $global:Cn -Sql 'SELECT COUNT(*) AS C FROM [customers]'
if ([int]$cnt.Rows[0]['C'] -ne $dt.Rows.Count) { throw "workflow rerun duplicated rows: $($dt.Rows.Count) -> $($cnt.Rows[0]['C'])" }

# Export成果物
if (!(Test-Path -LiteralPath $outCsv)) { throw 'export csv missing' }
$outRows = @(Get-FileRows -Path $outCsv)
if ($outRows.Count -ne 4) { throw "output rows: $($outRows.Count) (expected 4 = 2 OK + 2 SKIP)" }
"run OK: 2 ok / 2 skip, idempotent, exported $($outRows.Count) rows"

# --- 4) T_Log に記録される (WorkflowRunner / 各Action) ---
$wfDone = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT COUNT(*) AS C FROM [T_Log] WHERE [Source] = 'WorkflowRunner' AND [Message] LIKE 'Workflow complete%'"
if ([int]$wfDone.Rows[0]['C'] -lt 2) { throw "WorkflowRunner complete logs: $($wfDone.Rows[0]['C']) (expected >= 2)" }
$stepLogs = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT [Message] FROM [T_Log] WHERE [Source] = 'WorkflowRunner' AND [Message] LIKE 'Step %'"
$msgs = @(); foreach ($r in $stepLogs.Rows) { $msgs += [string]$r['Message'] }
foreach ($n in 0..2) {
    if ($msgs -notcontains "Step $($n + 1) : $($actions[$n])") { throw "step log missing: Step $($n + 1) : $($actions[$n])" }
}
"t_log OK: workflow + step records present"

# --- 4b) Sync-Workflows のログも T_Log に入る (Commit後のログ書き込み確認: レビュー指摘) ---
$swLogs = Invoke-AccessQuery -Connection $global:Cn -Sql "SELECT COUNT(*) AS C FROM [T_Log] WHERE [Source] = 'Sync-Workflows'"
if ([int]$swLogs.Rows[0]['C'] -lt 2) { throw "Sync-Workflows T_Log entries: $($swLogs.Rows[0]['C']) (expected >= 2 = initial + resync)" }
"sync log OK: T_Log has Sync-Workflows records"

# --- 5) 未定義Actionはエラーになる (ガード確認) ---
[void](Invoke-AccessNonQuery -Connection $global:Cn -Sql "INSERT INTO [M_WorkflowStep] ([WorkflowId], [StepOrder], [ActionName], [Parameters], [IsActive]) VALUES ('wf_bad', 1, 'NoSuchAction-XYZ', '', True)")
$err = $null
try { Invoke-Workflow -WorkflowId 'wf_bad' -Connection $global:Cn } catch { $err = $_ }
if (-not $err -or $err -notmatch 'Action not found') { throw 'missing action did not throw' }
"guard OK: missing action throws"

# --- 6) 未定義Workflow と 有効Step 0件 は別メッセージでエラー (レビュー指摘) ---
$err1 = $null
try { Invoke-Workflow -WorkflowId 'wf_undefined' -Connection $global:Cn } catch { $err1 = $_ }
if (-not $err1 -or $err1 -notmatch 'not defined') { throw "undefined workflow did not throw 'not defined': $err1" }
[void](Invoke-AccessNonQuery -Connection $global:Cn -Sql "INSERT INTO [M_Workflow] ([WorkflowId], [Name], [IsActive]) VALUES ('wf_empty', '空Workflow', True)")
$err2 = $null
try { Invoke-Workflow -WorkflowId 'wf_empty' -Connection $global:Cn } catch { $err2 = $_ }
if (-not $err2 -or $err2 -notmatch 'no active steps') { throw "empty workflow did not throw 'no active steps': $err2" }
"guard OK: undefined / no-active-steps errors are distinct"

} finally {
    # --- 後片付け (失敗時も必ず実施: レビュー指摘) ---
    # ACEの接続プールがファイルハンドルを掴むため、プール解放してから削除(リトライ付き)
    if ($global:Cn) { try { $global:Cn.Close(); $global:Cn.Dispose() } catch { Write-Warning ("cn dispose failed: " + $_.Exception.Message) }; $global:Cn = $null }
    [System.Data.OleDb.OleDbConnection]::ReleaseObjectPool()
    [GC]::Collect(); [GC]::WaitForPendingFinalizers(); Start-Sleep -Milliseconds 300
    foreach ($f in @($tmpDb, $tmpOut)) {
        for ($i = 0; $i -lt 3 -and (Test-Path -LiteralPath $f); $i++) {
            Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $f) { Start-Sleep -Milliseconds 300 }
        }
        if (Test-Path -LiteralPath $f) { Write-Warning "cleanup failed (left in temp dir): $f" }
    }
}
''
'check-workflow: ALL OK'
