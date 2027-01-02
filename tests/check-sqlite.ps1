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
    # N1(GLM レビュー): 冪等(同値)マージは同じ Id を返し throw しない(影響行数チェックが誤検出しないこと)
    $idSame = Merge-SqliteRow -Connection $cn -Table 'customers' -KeyField 'Name' -Row @{ Name = '山田'; Amount = 200; Since = (Get-Date '2026-01-02'); Active = $false; PrefId = $null }
    if ($idSame -ne $id2) { throw "idempotent merge id differs: $idSame / $id2" }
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

    # --- 5. failure: 正常ヘッダ(100 バイト)を保持したままスキーマページを破損し、実読取エラーを検証 ---
    # (8 バイトのゴミではヘッダ検査で拒否されクエリに到達しないため、破損読取の検証にならない)
    $bad = Join-Path $tmp 'bad.db'
    Initialize-SqliteStore -DbPath $bad | Out-Null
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
        $cnBad = New-SqliteConnection -DbPath $bad
        [void](Invoke-SqliteQuery -Connection $cnBad -Sql 'SELECT name FROM sqlite_master')
    } catch { $threw = $true }
    finally { if ($cnBad) { [void][WinSqlite]::close_v2($cnBad.Db) } }   # 成否に関わらず接続を解放(一時ファイル残存防止)
    if (!$threw) { throw 'corrupt db did not throw' }

    # --- 6. failure: ファイルをディレクトリ代わりにしたパスは throw ---
    $blocker = Join-Path $tmp 'blocker'
    Set-Content -LiteralPath $blocker -Value 'x'
    $threw = $false
    try { Initialize-SqliteStore -DbPath (Join-Path $blocker 'app.db') | Out-Null } catch { $threw = $true }
    if (!$threw) { throw 'file-as-directory path did not throw' }

    # --- 7. Hashtable 形式の tables(Get-MergedTables 実形式)+ 引用付き列名(スペース入り) ---
    $db2 = Join-Path $tmp 'app2.db'
    $htTables = @{}
    $htTables['items'] = [PSCustomObject]@{ fields = @(
        [PSCustomObject]@{ name = 'Display Name'; type = 'text' }
        [PSCustomObject]@{ name = 'Qty'; type = 'number' }
        [PSCustomObject]@{ name = 'A"B'; type = 'text' }
    ) }
    Initialize-SqliteStore -DbPath $db2 -AppJson ([PSCustomObject]@{ tables = $htTables }) | Out-Null
    $cn2 = New-SqliteConnection -DbPath $db2
    $cols2 = @(Invoke-SqliteQuery -Connection $cn2 -Sql 'PRAGMA table_info(items)').Rows | ForEach-Object { [string]$_['name'] }
    if ($cols2 -notcontains 'Display Name') { throw "quoted column missing: $($cols2 -join ',')" }
    # 再同期(2回目)で引用付き列名が壊れないこと(add-only 列照合の回帰)
    Initialize-SqliteStore -DbPath $db2 -AppJson ([PSCustomObject]@{ tables = $htTables }) | Out-Null
    $cols3 = @(Invoke-SqliteQuery -Connection $cn2 -Sql 'PRAGMA table_info(items)').Rows | ForEach-Object { [string]$_['name'] }
    if ($cols3 -notcontains 'Display Name') { throw "quoted column broken on resync: $($cols3 -join ',')" }
    if ($cols3 -notcontains 'A"B') { throw "escaped-quote column missing: $($cols3 -join ',')" }
    if (@($cols3 | Where-Object { $_ -eq 'A"B' }).Count -ne 1) { throw "escaped-quote column duplicated: $($cols3 -join ',')" }
    # 複数文 SQL は拒否(最初の文だけ実行して成功扱いになるのを防ぐ)
    $threw = $false
    try { [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO items ("Display Name","Qty") VALUES (?,?); INSERT INTO items ("Display Name","Qty") VALUES (?,?)' -Parameters @('x',1)) } catch { $threw = $true }
    if (!$threw) { throw 'multiple statements were not rejected' }
    # プレースホルダより多いバインドは拒否(bind 戻り値検査。Param 不足のまま黙って成功扱いになるのを防ぐ)
    $threw = $false
    try { [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO items ("Display Name","Qty") VALUES (?,?)' -Parameters @('x',1,'extra')) } catch { $threw = $true }
    if (!$threw) { throw 'over-bound parameters were not rejected' }
    # パラメータ数不足は拒否(未束縛 ? が NULL 化して黙って成功扱いになるのを防ぐ)
    $threw = $false
    try { [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO items ("Display Name","Qty") VALUES (?,?)' -Parameters @('x')) } catch { $threw = $true }
    if (!$threw) { throw 'missing parameters were not rejected' }
    # 末尾コメント付きの有効な単一文は拒否しない(複数文と誤判定しない)
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO items ("Display Name","Qty") VALUES (?,?); -- memo' -Parameters @('c1',1))
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO items ("Display Name","Qty") VALUES (?,?); /* c */' -Parameters @('c2',2))
    $cntC = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT COUNT(*) AS c FROM items WHERE "Display Name" IN (?,?)' -Parameters @('c1','c2')
    if ([long]$cntC.Rows[0]['c'] -ne 2) { throw "trailing-comment inserts failed: $($cntC.Rows[0]['c'])" }
    $byteType = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT typeof(?) AS storage' -Parameters @([byte]255)
    if ($byteType.Rows[0]['storage'] -ne 'integer') { throw 'byte parameter was not bound as INTEGER' }
    # BLOB は byte[] のまま返る(column_text 経由の文字列変換をしない)
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql "INSERT INTO items (""Display Name"",""Qty"") VALUES (X'41424343', 8)")
    $blob = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT "Display Name" AS v FROM items WHERE "Qty" = 8'
    $bv = $blob.Rows[0]['v']
    if (-not ($bv -is [byte[]])) { throw "BLOB not byte[]: $($bv.GetType().FullName)" }
    if ($bv.Length -ne 4 -or $bv[0] -ne 0x41 -or $bv[1] -ne 0x42 -or $bv[2] -ne 0x43 -or $bv[3] -ne 0x43) { throw "BLOB content wrong: $($bv -join ',')" }
    # byte[] パラメータは bind_blob でバインドされる("System.Byte[]" 文字列にならない)
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO items ("Display Name","Qty") VALUES (?,?)' -Parameters @([byte[]](0,255,65), 3))
    $blobP = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT "Display Name" AS v FROM items WHERE "Qty" = 3'
    $bp = $blobP.Rows[0]['v']
    if (-not ($bp -is [byte[]]) -or $bp.Length -ne 3 -or $bp[0] -ne 0 -or $bp[1] -ne 255 -or $bp[2] -ne 65) { throw "byte[] param roundtrip failed: $($bp -join ',')" }
    # BLOB キーの Merge-SqliteRow(INSERT+UPDATE 同一キー。@($key) の展開で壊れないこと)
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'CREATE TABLE kt (Id INTEGER PRIMARY KEY AUTOINCREMENT, K BLOB, V TEXT)')
    $idBk = Merge-SqliteRow -Connection $cn2 -Table 'kt' -KeyField 'K' -Row @{ K = [byte[]](0,255,65); V = 'x' }
    $idBk2 = Merge-SqliteRow -Connection $cn2 -Table 'kt' -KeyField 'K' -Row @{ K = [byte[]](0,255,65); V = 'y' }
    if ($idBk -ne $idBk2) { throw "BLOB key upsert ids differ: $idBk / $idBk2" }
    $kb = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT "V" FROM kt WHERE "K" = ?' -Parameters ([byte[]](0,255,65))
    if ([string]$kb.Rows[0]['V'] -ne 'y') { throw "BLOB key update failed: $($kb.Rows[0]['V'])" }
    # 名前付きプレースホルダー :v(winsqlite3 はネイティブに受理する)
    $named = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT :v AS x' -Parameters @(42)
    if ([long]$named.Rows[0]['x'] -ne 42) { throw "named param failed: $($named.Rows[0]['x'])" }
    # :v と :V は別パラメータとして数えられる(大小区別。位置引数 2 個で a=7/b=8)
    $caseW = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT :v AS a, :V AS b' -Parameters @(7, 8)
    if ([long]$caseW.Rows[0]['a'] -ne 7 -or [long]$caseW.Rows[0]['b'] -ne 8) { throw "case-distinct named params wrong: a=$($caseW.Rows[0]['a']) b=$($caseW.Rows[0]['b'])" }
    # 非 ASCII 名前付きプレースホルダー(winsqlite3 経路の UTF-8 bind_parameter_index 探索)
    $jpNamed = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT :名前 AS v' -Parameters @{ '名前' = 42 }
    if ([long]$jpNamed.Rows[0]['v'] -ne 42) { throw "non-ASCII named param failed (winsqlite3): $($jpNamed.Rows[0]['v'])" }
    # 辞書形式の名前付きはキー-値対応を保持(順序に依らず :a/:b が正しい値で保存される)
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'CREATE TABLE np (a TEXT, b TEXT)')
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO np (a,b) VALUES (:a,:b)' -Parameters ([ordered]@{ b = 'B'; a = 'A' }))
    $np = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT "a","b" FROM np'
    if ([string]$np.Rows[0]['a'] -ne 'A' -or [string]$np.Rows[0]['b'] -ne 'B') { throw "named dict binding wrong: a=$($np.Rows[0]['a']) b=$($np.Rows[0]['b'])" }
    # 明示的 NULL パラメータ @($null) は 1 パラメータとして NULL バインドされる(単一 $null に潰れない)
    $nullP = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT ? AS v' -Parameters @($null)
    if (-not ($nullP.Rows[0]['v'] -is [DBNull])) { throw "null param failed: $($nullP.Rows[0]['v'])" }
    # own-PK テーブル(Id 列なし)は Merge-SqliteRow/Get-SqliteLookupRows が明示的に拒否する
    # (Id 欠落時 "Id" は DQS で文字列リテラルになり UPDATE が 0 行更新で黙るため)
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'CREATE TABLE opk (K TEXT PRIMARY KEY, V TEXT)')
    $threw = $false
    try { Merge-SqliteRow -Connection $cn2 -Table 'opk' -KeyField 'K' -Row @{ K = 'x'; V = 'y' } } catch { $threw = $true }
    if (!$threw) { throw 'own-PK table merge was not rejected' }
    $threw = $false
    try { Get-SqliteLookupRows -Connection $cn2 -Table 'opk' -DisplayColumn 'V' } catch { $threw = $true }
    if (!$threw) { throw 'own-PK table lookup was not rejected' }
    # Merge-SqliteRow の byte[] 列値は 1 パラメータとして保持される(個々のバイトに展開されない)
    $idBlob = Merge-SqliteRow -Connection $cn2 -Table 'items' -KeyField 'Display Name' -Row @{ 'Display Name' = 'blobrow'; 'Qty' = 5; 'A"B' = [byte[]](255,0,65) }
    $blobRow = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT "A""B" AS v FROM items WHERE "Display Name" = ?' -Parameters @('blobrow')
    $brv = $blobRow.Rows[0]['v']
    if (-not ($brv -is [byte[]]) -or $brv.Length -ne 3 -or $brv[0] -ne 255 -or $brv[1] -ne 0 -or $brv[2] -ne 65) { throw "Merge-SqliteRow byte[] failed: $($brv -join ',')" }
    # 長い列名(4096 文字超)は切り詰められない
    $longAlias = 'a' * 4097
    $longQ = Invoke-SqliteQuery -Connection $cn2 -Sql ("SELECT 1 AS " + $longAlias)
    if ($longQ.Columns[0].ColumnName.Length -ne 4097) { throw "long column name truncated: $($longQ.Columns[0].ColumnName.Length)" }
    # Unicode テーブル名は区別される(Å と å は別テーブル。$defs が上書きしないこと)
    $ordDict = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
    $ordDict['Å'] = [PSCustomObject]@{ fields = @([PSCustomObject]@{ name = 'X'; type = 'text' }) }
    $ordDict['å'] = [PSCustomObject]@{ fields = @([PSCustomObject]@{ name = 'X'; type = 'text' }) }
    $dbO = Join-Path $tmp 'uni-tables.db'
    Initialize-SqliteStore -DbPath $dbO -AppJson ([PSCustomObject]@{ tables = $ordDict }) | Out-Null
    $cnO = New-SqliteConnection -DbPath $dbO
    $tabsO = @(Invoke-SqliteQuery -Connection $cnO -Sql "SELECT name FROM sqlite_master WHERE type='table'").Rows | ForEach-Object { [string]$_['name'] }
    if ($tabsO -cnotcontains 'Å' -or $tabsO -cnotcontains 'å') { throw "unicode-case tables missing: $($tabsO -join ',')" }
    [void][WinSqlite]::close_v2($cnO.Db)
    # 相対パスは PowerShell の現在位置(Get-Location)基準で絶対化される(プロセス CWD ではない)
    Push-Location $tmp
    try {
        $resolved = Initialize-SqliteStore -DbPath 'rel-check.db'
        if (![System.IO.Path]::IsPathRooted($resolved)) { throw "relative path not resolved: $resolved" }
        $expected = [System.IO.Path]::GetFullPath((Join-Path $tmp 'rel-check.db'))
        if ($resolved -ne $expected) { throw "relative path resolved to wrong base: $resolved (expected $expected)" }
    } finally { Pop-Location }
    # SQLite は ASCII の大文字小文字を同一視する(Name/name は同一列。再同期で列が増えないこと)
    $colsBefore = @(Invoke-SqliteQuery -Connection $cn2 -Sql 'PRAGMA table_info(items)').Rows.Count
    Initialize-SqliteStore -DbPath $db2 -AppJson ([PSCustomObject]@{ tables = [PSCustomObject]@{ items = [PSCustomObject]@{ fields = @(
        [PSCustomObject]@{ name = 'display name'; type = 'text' }
        [PSCustomObject]@{ name = 'QTY'; type = 'number' }
        [PSCustomObject]@{ name = 'a"b'; type = 'text' }
    ) } } }) | Out-Null
    $colsAfter = @(Invoke-SqliteQuery -Connection $cn2 -Sql 'PRAGMA table_info(items)').Rows.Count
    if ($colsAfter -ne $colsBefore) { throw "ASCII-case resync changed column count: $colsBefore -> $colsAfter" }
    # Initialize-SqliteStore は :memory: を拒否(関数終了でインメモリ DB が破棄され返り値パスが無意味になるため)
    $threw = $false
    try { Initialize-SqliteStore -DbPath ':memory:' | Out-Null } catch { $threw = $true }
    if (!$threw) { throw ':memory: was not rejected by Initialize-SqliteStore' }
    # SQLite は Unicode の大文字小文字を区別する(Å と å は別列。キャッシュが同一視しないこと)
    $dbU = Join-Path $tmp 'uni.db'
    Initialize-SqliteStore -DbPath $dbU -AppJson ([PSCustomObject]@{ tables = [PSCustomObject]@{ t1 = [PSCustomObject]@{ fields = @([PSCustomObject]@{ name = 'Å'; type = 'text' }) } } }) | Out-Null
    Initialize-SqliteStore -DbPath $dbU -AppJson ([PSCustomObject]@{ tables = [PSCustomObject]@{ t1 = [PSCustomObject]@{ fields = @(
        [PSCustomObject]@{ name = 'Å'; type = 'text' }
        [PSCustomObject]@{ name = 'å'; type = 'text' }
    ) } } }) | Out-Null
    $cnU = New-SqliteConnection -DbPath $dbU
    $colsU = @(Invoke-SqliteQuery -Connection $cnU -Sql 'PRAGMA table_info(t1)').Rows | ForEach-Object { [string]$_['name'] }
    if ($colsU -cnotcontains 'å') { throw "unicode-case column missing: $($colsU -join ',')" }
    [void][WinSqlite]::close_v2($cnU.Db)
    # 番号付きパラメータ ?1 の再利用(1 個として数え、値 1 個で成功する)
    $numP = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT ?1 AS x, ?1 AS y' -Parameters @(42)
    if ([long]$numP.Rows[0]['x'] -ne 42 -or [long]$numP.Rows[0]['y'] -ne 42) { throw "numbered parameter failed: $($numP.Rows[0]['x'])/$($numP.Rows[0]['y'])" }
    # RETURNING 付きの書き込みは成功として扱い、行を重複させない
    $versionRow = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT sqlite_version() AS version'
    $sqliteVersion = [version]($versionRow.Rows[0]['version'])
    if ($sqliteVersion -ge [version]'3.35.0') {
        [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO items (''Display Name'',''Qty'') VALUES (''ret-test'', 9) RETURNING ''Id''')
        $retCount = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT COUNT(*) AS c FROM items WHERE "Display Name" = ?' -Parameters @('ret-test')
        if ([long]$retCount.Rows[0]['c'] -ne 1) { throw "RETURNING insert duplicated or failed: $($retCount.Rows[0]['c'])" }
    } else {
        Write-Host "RETURNING check skipped: winsqlite3 is SQLite $sqliteVersion (requires 3.35.0+)"
    }
    # 空文字 TEXT は null ではなく空文字として返る(一意マーカー Qty=999 で対象行を特定)
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO items ("Display Name","Qty") VALUES (?,?)' -Parameters @('', 999))
    $empty = Invoke-SqliteQuery -Connection $cn2 -Sql 'SELECT "Display Name" AS v FROM items WHERE "Qty" = 999'
    if ($empty.Rows[0]['v'] -is [DBNull] -or $null -eq $empty.Rows[0]['v']) { throw 'empty text returned null' }
    if ([string]$empty.Rows[0]['v'] -ne '') { throw "empty text mangled: '$($empty.Rows[0]['v'])'" }
    # 影響行数: 0 行更新は 0 を返す
    $affected = Invoke-SqliteNonQuery -Connection $cn2 -Sql 'UPDATE items SET "Qty" = ? WHERE "Display Name" = ?' -Parameters @(99, 'nonexistent')
    if ([int]$affected -ne 0) { throw "affected rows for 0-match update: $affected" }
    # upsert 影響行数チェック: トリガーが書き込みをスキップした場合(RAISE(IGNORE))は成功として Id を返さない
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'CREATE TABLE guarded (Id INTEGER PRIMARY KEY AUTOINCREMENT, Name TEXT, Note TEXT)')
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'CREATE TRIGGER trg_block_ins BEFORE INSERT ON guarded BEGIN SELECT RAISE(IGNORE); END')
    $threw = $false
    try { Merge-SqliteRow -Connection $cn2 -Table 'guarded' -KeyField 'Name' -Row @{ Name = 'x'; Note = 'y' } } catch { $threw = $true }
    if (!$threw) { throw 'INSERT affected 0 rows (trigger RAISE(IGNORE)) was not rejected (winsqlite3)' }
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'CREATE TABLE guarded2 (Id INTEGER PRIMARY KEY AUTOINCREMENT, Name TEXT, Note TEXT)')
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'CREATE TRIGGER trg_block_upd BEFORE UPDATE ON guarded2 BEGIN SELECT RAISE(IGNORE); END')
    [void](Invoke-SqliteNonQuery -Connection $cn2 -Sql 'INSERT INTO guarded2 (Name, Note) VALUES (?, ?)' -Parameters @('z', 'v1'))
    $threw = $false
    try { Merge-SqliteRow -Connection $cn2 -Table 'guarded2' -KeyField 'Name' -Row @{ Name = 'z'; Note = 'v2' } } catch { $threw = $true }
    if (!$threw) { throw 'UPDATE affected 0 rows (trigger RAISE(IGNORE)) was not rejected (winsqlite3)' }
    [void][WinSqlite]::close_v2($cn2.Db)

    # --- 8. failure: SQLite 以外のファイル(accdb 等)は明確に拒否 ---
    $fake = Join-Path $tmp 'fake.accdb'
    [System.IO.File]::WriteAllBytes($fake, [System.Text.Encoding]::ASCII.GetBytes('Standard ACE DB    '))
    $threw = $false
    try { $cnBad2 = New-SqliteConnection -DbPath $fake } catch { $threw = $true }
    if (!$threw) { throw 'non-SQLite file was accepted' }

    Write-Host 'SQLITE CHECK: ALL PASS'
} finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}