# self-check for SqliteDb.psm1 (NuGet pattern): provider switch / roundtrip / failure
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-sqlite-nuget.ps1
# 前提: packages/ に System.Data.SQLite.Core が復元済み不在の場合は SKIP(非ゼロ終了にしない)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'framework\scripts\modules\SqliteDb.psm1') -Force

$pkgRoot = Join-Path $root 'packages'
$dll = $null
if (Test-Path -LiteralPath $pkgRoot) {
    $dll = Get-ChildItem -LiteralPath $pkgRoot -Recurse -Filter 'System.Data.SQLite.dll' -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match 'net4' } | Select-Object -First 1
}
if (-not $dll) {
    Write-Host 'SQLITE NUGET CHECK: SKIP (packages/ に System.Data.SQLite.Core 未復元。nuget install System.Data.SQLite.Core -OutputDirectory packages で取得)'
    exit 0
}

$tmp = Join-Path $env:TEMP ('ite_sqlite_nuget_' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$db = Join-Path $tmp 'app.db'
try {
    $field = [PSCustomObject]@{ name = 'Name'; type = 'text' }
    $fieldNote = [PSCustomObject]@{ name = 'Note'; type = 'text' }
    $tables = [PSCustomObject]@{ prefs = [PSCustomObject]@{ fields = @($field, $fieldNote) } }
    $appJson = [PSCustomObject]@{ tables = $tables }

    # --- 1. nuget プロバイダで store 生成 + 接続 ---
    Initialize-SqliteStore -DbPath $db -AppJson $appJson -Provider nuget | Out-Null
    if (!(Test-Path -LiteralPath $db)) { throw 'db file not created' }
    $cn = New-SqliteConnection -DbPath $db -Provider nuget
    if ($cn.Provider -ne 'nuget') { throw 'provider mismatch' }

    # --- 2. 往復(日本語 + upsert + count) ---
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'INSERT INTO prefs ("Name") VALUES (?)' -Parameters @('東京都'))
    $lk = Get-SqliteLookupRows -Connection $cn -Table 'prefs' -DisplayColumn 'Name'
    if ($lk.Rows.Count -ne 1 -or [string]$lk.Rows[0]['Name'] -ne '東京都') { throw 'japanese roundtrip failed' }
    $id1 = Merge-SqliteRow -Connection $cn -Table 'prefs' -KeyField 'Name' -Row @{ Name = '大阪'; Note = 'v1' }
    $id2 = Merge-SqliteRow -Connection $cn -Table 'prefs' -KeyField 'Name' -Row @{ Name = '大阪'; Note = 'v2' }
    if ($id1 -ne $id2) { throw "upsert ids differ: $id1 / $id2" }
    # UPDATE が実際に走ったことを別値の再取得で検証(0 行更新でも Id 一致するだけだと検出できないため)
    $osaka = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT "Note" FROM prefs WHERE "Name" = ?' -Parameters @('大阪')
    if ([string]$osaka.Rows[0]['Note'] -ne 'v2') { throw "nuget upsert did not update: Note=$($osaka.Rows[0]['Note'])" }
    # --- upsert 影響行数チェック: トリガーが書き込みをスキップした場合(RAISE(IGNORE))は成功として Id を返さない ---
    # (Assert-SqliteSingleStatement は CREATE TRIGGER 本体の BEGIN...END/CASE...END を認識する。2027-01-02 修正)
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TABLE guarded (Id INTEGER PRIMARY KEY AUTOINCREMENT, Name TEXT, Note TEXT)')
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TRIGGER trg_block_ins BEFORE INSERT ON guarded BEGIN SELECT RAISE(IGNORE); END')
    $threw = $false
    try { Merge-SqliteRow -Connection $cn -Table 'guarded' -KeyField 'Name' -Row @{ Name = 'x'; Note = 'y' } } catch { $threw = $true }
    if (!$threw) { throw 'INSERT affected 0 rows (trigger RAISE(IGNORE)) was not rejected (nuget)' }
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TABLE guarded2 (Id INTEGER PRIMARY KEY AUTOINCREMENT, Name TEXT, Note TEXT)')
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TRIGGER trg_block_upd BEFORE UPDATE ON guarded2 BEGIN SELECT RAISE(IGNORE); END')
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'INSERT INTO guarded2 (Name, Note) VALUES (?, ?)' -Parameters @('z', 'v1'))
    $threw = $false
    try { Merge-SqliteRow -Connection $cn -Table 'guarded2' -KeyField 'Name' -Row @{ Name = 'z'; Note = 'v2' } } catch { $threw = $true }
    if (!$threw) { throw 'UPDATE affected 0 rows (trigger RAISE(IGNORE)) was not rejected (nuget)' }
    # トリガー本体内の CASE...END も本体の一部(複数文と誤判定しない)
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TRIGGER trg_case_ok BEFORE UPDATE ON guarded2 BEGIN SELECT CASE WHEN 1 THEN 2 ELSE 3 END; END')
    # トリガー定義の後に重ね投げクエリは引き続き拒否(本体認識でガードが弱まっていないことの回帰防止)
    $threw = $false
    try { [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TRIGGER trg_stack BEFORE INSERT ON guarded BEGIN SELECT RAISE(IGNORE); END; SELECT 1') } catch { $threw = $true }
    if (!$threw) { throw 'stacked query after CREATE TRIGGER was not rejected (nuget)' }
    # トリガーなしの BEGIN TRANSACTION 重ね投げも引き続き拒否(BEGIN 単語は CREATE TRIGGER 外では深度に入らない)
    $threw = $false
    try { [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'BEGIN TRANSACTION; SELECT 1') } catch { $threw = $true }
    if (!$threw) { throw 'BEGIN TRANSACTION stacking was not rejected (nuget)' }
    # N1(GLM レビュー): 冪等(同値)マージは同じ Id を返し throw しない(matched UPDATE は SQLite で変更として count され、影響行数チェックが誤検出しないこと)
    $idSame = Merge-SqliteRow -Connection $cn -Table 'prefs' -KeyField 'Name' -Row @{ Name = '大阪'; Note = 'v2' }
    if ($idSame -ne $id2) { throw "idempotent merge id differs: $idSame / $id2" }
    # N2(GLM レビュー)回帰: トリガー本体内の引用符/コメント内 BEGIN/END は深度を増やさない(深度水増し攻撃形)
    # 本体内の引用符 'BEGIN' + 後の重ね投げ → 引き続き拒否(引用符内は深度に入らない)
    $threw = $false
    try { [void](Invoke-SqliteNonQuery -Connection $cn -Sql "CREATE TRIGGER trg_q1 BEFORE INSERT ON guarded BEGIN SELECT 'BEGIN'; END; SELECT 1") } catch { $threw = $true }
    if (!$threw) { throw 'quoted BEGIN inside trigger body did not prevent stacked-query rejection (nuget)' }
    # コメント内 BEGIN + 後の重ね投げ → 引き続き拒否(コメント内は深度に入らない)
    $threw = $false
    try { [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TRIGGER trg_q2 BEFORE INSERT ON guarded BEGIN SELECT RAISE(IGNORE); END /* BEGIN */; SELECT 1') } catch { $threw = $true }
    if (!$threw) { throw 'comment BEGIN did not prevent stacked-query rejection (nuget)' }
    # 引用符付き文字列にセミコロンを含む有効なトリガー本体は受理(引用符内の ; は文終了でない)
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TRIGGER trg_q3 BEFORE UPDATE ON guarded2 BEGIN SELECT ''a;b''; END')
    # パラメータ数不足は拒否(winsqlite3 経路と同じ契約: 未束縛 ? が NULL 化して黙らない)
    $threw = $false
    try { [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'INSERT INTO prefs ("Name","Note") VALUES (?,?)' -Parameters @('only')) } catch { $threw = $true }
    if (!$threw) { throw 'missing parameters were not rejected (nuget)' }
    # バッククォート引用の ? はプレースホルダと数えない(有効な SQL を誤拒否しない)
    [void](Invoke-SqliteQuery -Connection $cn -Sql 'SELECT 1 AS `?`')
    # 番号付きパラメータ ?1 の再利用(1 個として数え、値 1 個で成功する)
    $numN = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT ?1 AS x' -Parameters @(42)
    if ([long]$numN.Rows[0]['x'] -ne 42) { throw "numbered parameter failed (nuget): $($numN.Rows[0]['x'])" }
    $cnt = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT COUNT(*) AS c FROM prefs'
    if ([long]$cnt.Rows[0]['c'] -ne 2) { throw "count: $($cnt.Rows[0]['c'])" }
    # 名前付きプレースホルダー :v(スキャナが 1 個として数え、辞書形式の参数名でバインドされること)
    $namedN = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT :v AS x' -Parameters @{ v = 42 }
    if ([long]$namedN.Rows[0]['x'] -ne 42) { throw "named param failed (nuget): $($namedN.Rows[0]['x'])" }
    # 複数文 SQL は拒否される(nuget 経路も後続文を黙って実行しない。winsqlite3 と同じ契約)
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TABLE victims (a TEXT)')
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'INSERT INTO victims (a) VALUES (?)' -Parameters @('keep'))
    foreach ($comment in '-- note ?', '/* note ; ? */') {
        $single = Invoke-SqliteQuery -Connection $cn -Sql "SELECT 1 AS x; $comment"
        if ([long]$single.Rows[0]['x'] -ne 1) { throw 'query with a trailing comment failed (nuget)' }
        $updated = Invoke-SqliteNonQuery -Connection $cn -Sql "UPDATE victims SET a = 'keep'; $comment"
        if ($updated -ne 1) { throw 'update with a trailing comment failed (nuget)' }
    }
    foreach ($separator in ' ', " -- note`n", ' /* note */ ') {
        $threw = $false
        try { [void](Invoke-SqliteQuery -Connection $cn -Sql "SELECT 1 AS x;${separator}DELETE FROM victims") }
        catch {
            if ($_.Exception.Message -notlike 'multiple statements in one SQL are not supported*') { throw }
            $threw = $true
        }
        if (!$threw) { throw 'multi-statement SQL was not rejected (nuget)' }
    }
    $vc = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT COUNT(*) AS c FROM victims'
    if ([long]$vc.Rows[0]['c'] -ne 1) { throw "trailing DELETE executed: $($vc.Rows[0]['c'])" }
    # :v と :V は別パラメータとして数えられる(大小区別。Ordinal 辞書 2 キーで誤拒否しない)
    $odCase = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
    $odCase['v'] = 7; $odCase['V'] = 8
    $caseN = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT :v AS a, :V AS b' -Parameters $odCase
    if ([long]$caseN.Rows[0]['a'] -ne 7 -or [long]$caseN.Rows[0]['b'] -ne 8) { throw "case-distinct named params wrong (nuget): a=$($caseN.Rows[0]['a']) b=$($caseN.Rows[0]['b'])" }
    $unicodeN = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT :名前 AS x' -Parameters @{ 名前 = 42 }
    if ([long]$unicodeN.Rows[0]['x'] -ne 42) { throw "Unicode named param failed (nuget): $($unicodeN.Rows[0]['x'])" }
    # 辞書形式の名前付きはキー-値対応を保持(順序に依らない。winsqlite3 経路と同じ結果)
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'CREATE TABLE np (a TEXT, b TEXT)')
    [void](Invoke-SqliteNonQuery -Connection $cn -Sql 'INSERT INTO np (a,b) VALUES (:a,:b)' -Parameters ([ordered]@{ b = 'B'; a = 'A' }))
    $npN = Invoke-SqliteQuery -Connection $cn -Sql 'SELECT "a","b" FROM np'
    if ([string]$npN.Rows[0]['a'] -ne 'A' -or [string]$npN.Rows[0]['b'] -ne 'B') { throw "named dict binding wrong (nuget): a=$($npN.Rows[0]['a']) b=$($npN.Rows[0]['b'])" }
    $cn.Connection.Close()

    # --- 3a. 失敗系: SQLite 以外のファイルは winsqlite3 と同じメッセージで拒否(プロバイダ非依存) ---
    $fake = Join-Path $tmp 'fake.accdb'
    [System.IO.File]::WriteAllBytes($fake, [System.Text.Encoding]::ASCII.GetBytes('Standard ACE DB'))
    $threw = $false
    $msg = ''
    try { $cnBad0 = New-SqliteConnection -DbPath $fake -Provider nuget } catch { $threw = $true; $msg = $_.Exception.Message }
    if (!$threw) { throw 'non-SQLite file was accepted (nuget provider)' }
    if ($msg -notmatch 'not a SQLite database') { throw "rejection message mismatch: $msg" }

    # --- 3. 失敗系: 正常ヘッダ(100 バイト)を保持したままスキーマページを破損し、実読取エラーを検証 ---
    # NuGet 初期化直後に排他的に書き込みを開けることも確認する
    $bad = Join-Path $tmp 'bad.db'
    Initialize-SqliteStore -DbPath $bad -Provider nuget | Out-Null
    $fs = [System.IO.File]::Open($bad, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write)
    try {
        $junk = New-Object byte[] 2000
        (New-Object System.Random(42)).NextBytes($junk)
        $fs.Seek(100, [System.IO.SeekOrigin]::Begin) | Out-Null
        $fs.Write($junk, 0, $junk.Length)
    } finally { $fs.Close() }
    $threw = $false
    $cnBad = $null
    try {
        $cnBad = New-SqliteConnection -DbPath $bad -Provider nuget
        [void](Invoke-SqliteQuery -Connection $cnBad -Sql 'SELECT name FROM sqlite_master')
    } catch { $threw = $true }
    finally { if ($cnBad) { $cnBad.Connection.Close() } }   # 成否に関わらず接続を解放
    if (!$threw) { throw 'corrupt db did not throw' }

    # --- 4. Set-SqliteNuGetDir 経路: packages 以外のカスタムディレクトリから接続+クエリ ---
    # 新プロセスで実行する(同プロセスだと packages 経路で型が読み込み済みになり Add-Type が
    # 省略され、自動コピーが壊れていても成功してしまうため)
    $vendor = Join-Path $tmp 'vendor'
    New-Item -ItemType Directory -Path $vendor -Force | Out-Null
    Copy-Item -LiteralPath $dll.FullName -Destination (Join-Path $vendor 'System.Data.SQLite.dll')
    $archDir = if ([Environment]::Is64BitProcess) { 'x64' } else { 'x86' }
    $interopSrc = Get-ChildItem -LiteralPath (Join-Path $root 'packages') -Recurse -Filter 'SQLite.Interop.dll' -ErrorAction SilentlyContinue |
        Where-Object { $_.Directory.Name -eq $archDir } | Select-Object -First 1
    if ($interopSrc) { Copy-Item -LiteralPath $interopSrc.FullName -Destination (Join-Path $vendor 'SQLite.Interop.dll') }
    $vendorDb = Join-Path $tmp 'vendor.db'
    $vendorScript = Join-Path $tmp 'vendor-test.ps1'
    $scriptContent = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$($root -replace "'","''")\framework\scripts\modules\SqliteDb.psm1' -Force
Set-SqliteNuGetDir -Path '$($vendor -replace "'","''")'
`$cnV = New-SqliteConnection -DbPath '$($vendorDb -replace "'","''")' -Provider nuget
[void](Invoke-SqliteNonQuery -Connection `$cnV -Sql 'CREATE TABLE t (a TEXT)')
`$cntV = Invoke-SqliteQuery -Connection `$cnV -Sql 'SELECT COUNT(*) AS c FROM t'
if ([long]`$cntV.Rows[0]['c'] -ne 0) { throw 'vendor path query failed' }
`$cnV.Connection.Close()
Write-Host 'VENDOR PATH OK'
"@
    [System.IO.File]::WriteAllText($vendorScript, $scriptContent, (New-Object System.Text.UTF8Encoding $true))
    $vout = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $vendorScript 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $vout -notmatch 'VENDOR PATH OK') { throw "vendor path test failed: $vout" }

    # --- 5. Set-SqliteNuGetDir: flat 配置の誤ビット数 Interop は拒否される(PE ヘッダ検証) ---
    $vendor2 = Join-Path $tmp 'vendor2'
    New-Item -ItemType Directory -Path $vendor2 -Force | Out-Null
    Copy-Item -LiteralPath $dll.FullName -Destination (Join-Path $vendor2 'System.Data.SQLite.dll')
    # プロセスと反対のビット数を主張する最小 PE ヘッダ(machine: x64=0x8664 / x86=0x014C)
    $wrongMachine = if ([Environment]::Is64BitProcess) { [uint16]0x014C } else { [uint16]0x8664 }
    $pe = New-Object byte[] 0x48
    [Array]::Copy([System.BitConverter]::GetBytes(0x40), 0, $pe, 0x3C, 4)   # e_lfanew = 0x40
    $pe[0x40] = 0x50; $pe[0x41] = 0x45                                       # 'PE' signature
    [Array]::Copy([System.BitConverter]::GetBytes($wrongMachine), 0, $pe, 0x44, 2)
    [System.IO.File]::WriteAllBytes((Join-Path $vendor2 'SQLite.Interop.dll'), $pe)
    $threw = $false
    try { Set-SqliteNuGetDir -Path $vendor2 } catch { $threw = $true }
    if (!$threw) { throw 'wrong-bitness flat Interop was not rejected' }

    # --- 6. Set-SqliteNuGetDir: Interop が完全に無い場合も明示的に拒否(黙って続行しない) ---
    $vendor3 = Join-Path $tmp 'vendor3'
    New-Item -ItemType Directory -Path $vendor3 -Force | Out-Null
    Copy-Item -LiteralPath $dll.FullName -Destination (Join-Path $vendor3 'System.Data.SQLite.dll')
    $threw = $false
    try { Set-SqliteNuGetDir -Path $vendor3 } catch { $threw = $true }
    if (!$threw) { throw 'missing Interop was not rejected' }

    # --- 5. add-only 再同期: 列追加 + 既存データ保持(winsqlite3 と同じ検証項目) ---
    $dbR = Join-Path $tmp 'resync.db'
    $f1 = [PSCustomObject]@{ name = 'A'; type = 'text' }
    Initialize-SqliteStore -DbPath $dbR -AppJson ([PSCustomObject]@{ tables = [PSCustomObject]@{ t = [PSCustomObject]@{ fields = @($f1) } } }) -Provider nuget | Out-Null
    $cnR = New-SqliteConnection -DbPath $dbR -Provider nuget
    [void](Invoke-SqliteNonQuery -Connection $cnR -Sql 'INSERT INTO t ("A") VALUES (?)' -Parameters @('keepme'))
    $f2 = [PSCustomObject]@{ name = 'B'; type = 'text' }
    Initialize-SqliteStore -DbPath $dbR -AppJson ([PSCustomObject]@{ tables = [PSCustomObject]@{ t = [PSCustomObject]@{ fields = @($f1, $f2) } } }) -Provider nuget | Out-Null
    $colsR = @(Invoke-SqliteQuery -Connection $cnR -Sql 'PRAGMA table_info(t)').Rows | ForEach-Object { [string]$_['name'] }
    if ($colsR -notcontains 'B') { throw "nuget add-only: B column missing: $($colsR -join ',')" }
    $keptR = Invoke-SqliteQuery -Connection $cnR -Sql 'SELECT "A" FROM t'
    if ([string]$keptR.Rows[0]['A'] -ne 'keepme') { throw "nuget add-only: data lost: $($keptR.Rows[0]['A'])" }
    $cnR.Connection.Close()

    # --- 6. NULL/bool/date 往復(winsqlite3 と同じ検証項目) ---
    $dbT = Join-Path $tmp 'types.db'
    $tf = @(
        [PSCustomObject]@{ name = 'Txt'; type = 'text' }
        [PSCustomObject]@{ name = 'Num'; type = 'number' }
        [PSCustomObject]@{ name = 'Dt';  type = 'date' }
        [PSCustomObject]@{ name = 'Bl';  type = 'bool' }
        [PSCustomObject]@{ name = 'Lk';  type = 'lookup' }
    )
    Initialize-SqliteStore -DbPath $dbT -AppJson ([PSCustomObject]@{ tables = [PSCustomObject]@{ ty = [PSCustomObject]@{ fields = $tf } } }) -Provider nuget | Out-Null
    $cnT = New-SqliteConnection -DbPath $dbT -Provider nuget
    $d = Get-Date '2026-03-04 05:06:07'
    [void](Invoke-SqliteNonQuery -Connection $cnT -Sql 'INSERT INTO ty ("Txt","Num","Dt","Bl","Lk") VALUES (?,?,?,?,?)' -Parameters @('v', 1.5, $d, $true, $null))
    $row = (Invoke-SqliteQuery -Connection $cnT -Sql 'SELECT * FROM ty').Rows[0]
    if ([string]$row['Txt'] -ne 'v') { throw "nuget text roundtrip: $($row['Txt'])" }
    if ([double]$row['Num'] -ne 1.5) { throw "nuget number roundtrip: $($row['Num'])" }
    if ([string]$row['Dt'] -notmatch '^2026-03-04') { throw "nuget date roundtrip: $($row['Dt'])" }
    if ([long]$row['Bl'] -ne 1) { throw "nuget bool roundtrip: $($row['Bl'])" }
    if (-not ($row['Lk'] -is [DBNull])) { throw "nuget null roundtrip: $($row['Lk'])" }
    $cnT.Connection.Close()

    # --- 7. 不正パス拒否 + 失敗時の副作用なし(winsqlite3 と同じ検証項目) ---
    $blockerR = Join-Path $tmp 'blockerr'
    Set-Content -LiteralPath $blockerR -Value 'x'
    $threw = $false
    try { Initialize-SqliteStore -DbPath (Join-Path $blockerR 'app.db') -Provider nuget | Out-Null } catch { $threw = $true }
    if (!$threw) { throw 'nuget: file-as-directory path did not throw' }
    if (Test-Path -LiteralPath (Join-Path $blockerR 'app.db')) { throw 'nuget: partial db created on failure' }

    Write-Host 'SQLITE NUGET CHECK: ALL PASS'
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}