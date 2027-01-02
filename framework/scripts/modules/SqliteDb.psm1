# SqliteDb.psm1 - SQLite データバックエンド(winsqlite3 / NuGet の 2 パターン)
# AccessDb.psm1 と同じ契約(add-only)。既定プロバイダは winsqlite3(System32 同梱・ゼロ依存)。
# 制約: winsqlite3.dll は Windows 内部用途の非公開 API。Win10 1803 未満では使用不可。

$script:SqliteProviders = @('winsqlite3', 'nuget')

# --- winsqlite3 P/Invoke ラッパー(C#: PS 5.1 = .NET Framework のため UTF-8 復号は自前) ---
$script:WinSqliteSrc = @'
using System;
using System.Data;
using System.Runtime.InteropServices;
using System.Text;

public static class WinSqlite
{
    const string DLL = "winsqlite3.dll";
    const int SQLITE_ROW = 100;
    const int SQLITE_DONE = 101;
    const int SQLITE_OPEN_READWRITE = 0x00000002;
    const int SQLITE_OPEN_CREATE = 0x00000004;
    const int SQLITE_TEXT = 5;

    [DllImport(DLL, CharSet = CharSet.Unicode, EntryPoint = "sqlite3_open16")]
    public static extern int open16(string filename, out IntPtr db);
    [DllImport(DLL, EntryPoint = "sqlite3_close_v2")] public static extern int close_v2(IntPtr db);
    // SQL は UTF-8 バイト列で渡す(ANSI マーシャルは CP932 環境で非 ASCII を壊すため)
    [DllImport(DLL, EntryPoint = "sqlite3_prepare_v2")]
    static extern int prepare_v2(IntPtr db, byte[] sql, int n, out IntPtr stmt, out IntPtr tail);
    [DllImport(DLL, EntryPoint = "sqlite3_changes")]
    public static extern int changes(IntPtr db);
    [DllImport(DLL, EntryPoint = "sqlite3_bind_parameter_count")]
    static extern int bind_parameter_count(IntPtr stmt);
    [DllImport(DLL, EntryPoint = "sqlite3_bind_parameter_index")]
    static extern int bind_parameter_index(IntPtr stmt, byte[] name);   // UTF-8 でマーシャリング(CP932 環境の ANSI 変換による名前不一致を防ぐ)

    // プレースホルダ数とバインド値数の不一致を拒否(不足時は未束縛 ? が NULL 化して黙るため)
    public static void CheckParamCount(IntPtr stmt, int supplied)
    {
        int needed = bind_parameter_count(stmt);
        if (supplied != needed)
            throw new Exception("parameter count mismatch: SQL has " + needed + " placeholder(s), got " + supplied + " value(s)");
    }

    // C API は NUL 終端を期待するため末尾に 0 を足す(GetBytes だけでは終端しない)
    static byte[] Utf8Bytes(string s)
    {
        byte[] raw = Encoding.UTF8.GetBytes(s ?? string.Empty);
        byte[] nul = new byte[raw.Length + 1];
        Array.Copy(raw, nul, raw.Length);
        return nul;   // 末尾は 0 のまま
    }
    [DllImport(DLL, EntryPoint = "sqlite3_step")] public static extern int step(IntPtr stmt);
    [DllImport(DLL, EntryPoint = "sqlite3_finalize")] public static extern int finalize(IntPtr stmt);
    [DllImport(DLL, EntryPoint = "sqlite3_bind_null")] public static extern int bind_null(IntPtr stmt, int i);
    [DllImport(DLL, EntryPoint = "sqlite3_bind_int64")] public static extern int bind_int64(IntPtr stmt, int i, long v);
    [DllImport(DLL, EntryPoint = "sqlite3_bind_double")] public static extern int bind_double(IntPtr stmt, int i, double v);
    [DllImport(DLL, EntryPoint = "sqlite3_bind_blob")] static extern int bind_blob(IntPtr stmt, int i, byte[] v, int n, IntPtr destructor);
    [DllImport(DLL, CharSet = CharSet.Unicode, EntryPoint = "sqlite3_bind_text16")]
    public static extern int bind_text16(IntPtr stmt, int i, string v, int n, IntPtr destructor);
    [DllImport(DLL, EntryPoint = "sqlite3_column_count")] public static extern int column_count(IntPtr stmt);
    [DllImport(DLL, EntryPoint = "sqlite3_column_name")] public static extern IntPtr column_name(IntPtr stmt, int i);
    [DllImport(DLL, EntryPoint = "sqlite3_column_type")] public static extern int column_type(IntPtr stmt, int i);
    [DllImport(DLL, EntryPoint = "sqlite3_column_int64")] public static extern long column_int64(IntPtr stmt, int i);
    [DllImport(DLL, EntryPoint = "sqlite3_column_double")] public static extern double column_double(IntPtr stmt, int i);
    [DllImport(DLL, EntryPoint = "sqlite3_column_text")] public static extern IntPtr column_text(IntPtr stmt, int i);
    [DllImport(DLL, EntryPoint = "sqlite3_column_blob")] static extern IntPtr column_blob(IntPtr stmt, int i);
    [DllImport(DLL, EntryPoint = "sqlite3_column_bytes")] public static extern int column_bytes(IntPtr stmt, int i);
    [DllImport(DLL, EntryPoint = "sqlite3_errmsg")] public static extern IntPtr errmsg(IntPtr db);
    [DllImport(DLL, EntryPoint = "sqlite3_last_insert_rowid")] public static extern long last_insert_rowid(IntPtr db);

    // winsqlite3 のテキストは UTF-8。PtrToStringUTF8 は .NET Framework に無いため自前復号。
    // 長さ 0 の TEXT は空文字として返す(null は NULL 値のみ)
    static string Utf8(IntPtr p, int len)
    {
        if (p == IntPtr.Zero) return null;
        if (len <= 0) return string.Empty;
        byte[] buf = new byte[len];
        Marshal.Copy(p, buf, 0, len);
        return Encoding.UTF8.GetString(buf);
    }

    public static string ErrText(IntPtr db)
    {
        IntPtr p = errmsg(db);
        if (p == IntPtr.Zero) return "(unknown)";
        int len = 0;
        while (Marshal.ReadByte(p, len) != 0 && len < 4096) len++;   // エラー表示の制限は 4096 のまま
        return Utf8(p, len);
    }

    static string ColName(IntPtr stmt, int i)
    {
        IntPtr p = column_name(stmt, i);
        return Utf8(p, Utf8Len(p, 1 << 20));   // 列名は 1MB まで完整に(4096 切り詰め禁止)
    }
    // column_name は NUL 終端のみ保証のため、走査で長さを求める。
    // max は安全上限(列名は NUL まで完整に返し、4096 切り詰めで別名を壊さない)
    static int Utf8Len(IntPtr p, int max)
    {
        if (p == IntPtr.Zero) return 0;
        int len = 0;
        while (Marshal.ReadByte(p, len) != 0 && len < max) len++;
        return len;
    }

    public static void Bind(IntPtr stmt, int i, object v)
    {
        // Get-Date 値が PSObject のまま届くと型分岐を通過するため、まず base object を取り出す
        if (v is System.Management.Automation.PSObject) v = ((System.Management.Automation.PSObject)v).BaseObject;
        int rc;
        if (v == null || v == DBNull.Value) { rc = bind_null(stmt, i); if (rc != 0) throw new Exception("sqlite3_bind_null failed (" + rc + ") at index " + i); return; }
        if (v is bool) { rc = bind_int64(stmt, i, ((bool)v) ? 1 : 0); if (rc != 0) throw new Exception("sqlite3_bind_int64 failed (" + rc + ") at index " + i); return; }
        if (v is DateTime) { string ds = ((DateTime)v).ToString("yyyy-MM-dd HH:mm:ss", System.Globalization.CultureInfo.InvariantCulture); rc = bind_text16(stmt, i, ds, ds.Length * 2, new IntPtr(-1)); if (rc != 0) throw new Exception("sqlite3_bind_text16 failed (" + rc + ") at index " + i); return; }
        // 符号付き/符号なしの整数型はすべて INTEGER としてバインド(nuget 経路と同じ保存型)
        if (v is long || v is int || v is short || v is sbyte || v is byte || v is ushort || v is uint || v is ulong) { rc = bind_int64(stmt, i, Convert.ToInt64(v)); if (rc != 0) throw new Exception("sqlite3_bind_int64 failed (" + rc + ") at index " + i); return; }
        // decimal は REAL(double)として保存。桁落ちのある近似保存であることは既知の制限(精度が必要な列は TEXT/整数を使う)
        if (v is double || v is float || v is decimal) { rc = bind_double(stmt, i, Convert.ToDouble(v)); if (rc != 0) throw new Exception("sqlite3_bind_double failed (" + rc + ") at index " + i); return; }
        if (v is byte[]) { byte[] bb = (byte[])v; rc = bind_blob(stmt, i, bb, bb.Length, new IntPtr(-1)); if (rc != 0) throw new Exception("sqlite3_bind_blob failed (" + rc + ") at index " + i); return; }
        string ts = v.ToString();
        // 長さを明示(UTF-16 バイト長)して、文字列内 NUL でも切れないようにする
        rc = bind_text16(stmt, i, ts, ts.Length * 2, new IntPtr(-1));
        if (rc != 0) throw new Exception("sqlite3_bind_text16 failed (" + rc + ") at index " + i);
    }

    // tail 以降の残 SQL が空白のみか否か(複数文は実行せず拒否する)。
    // マネージド配列を確保しない(Marshal.Copy の確保が GC を起こし sqlBytes の移動->tail 陳化を招くため)。
    // 検査上限(4096)に達した場合も「残 SQL あり」として拒否する(空白で覆い隠されて見落とすため)
    static bool HasTrailingSql(IntPtr tail)
    {
        if (tail == IntPtr.Zero) return false;
        int i = 0;
        while (i < 4096)
        {
            byte b = Marshal.ReadByte(tail, i);
            if (b == 0) return false;                                   // NUL: 後続なし
            if (b == 32 || b == 9 || b == 10 || b == 13) { i++; continue; }
            byte next = (i + 1 < 4096) ? Marshal.ReadByte(tail, i + 1) : (byte)0;
            if (b == 45 && next == 45)                                  // "--" 行コメント: 行末までskip
            {
                i += 2;
                while (i < 4096) { byte c = Marshal.ReadByte(tail, i); if (c == 0) return false; if (c == 10) { i++; break; } i++; }
                continue;
            }
            if (b == 47 && next == 42)                                  // "/*" ブロックコメント: "*/" までskip
            {
                i += 2;
                bool closed = false;
                while (i < 4096)
                {
                    byte c = Marshal.ReadByte(tail, i);
                    if (c == 0) return false;
                    if (c == 42 && i + 1 < 4096 && Marshal.ReadByte(tail, i + 1) == 47) { i += 2; closed = true; break; }
                    i++;
                }
                if (!closed) return true;                               // 閉じないブロックコメントは後続とみなす
                continue;
            }
            return true;                                                // その他の非空白内容: 後続 SQL あり
        }
        return true;                                                    // 検査上限到達: 見落とし防止で拒否
    }

    public static int NonQuery(IntPtr db, string sql, object[] parameters)
    {
        IntPtr stmt;
        byte[] sqlBytes = Utf8Bytes(sql);
        IntPtr tail;
        int rc = prepare_v2(db, sqlBytes, -1, out stmt, out tail);
        if (rc != 0) throw new Exception("SQLite prepare failed (" + rc + "): " + ErrText(db) + " SQL: " + sql);
        // 後続文が未実行のまま成功扱いになるのを防ぐ( sqlBytes は here で root され tail が有効)
        if (HasTrailingSql(tail)) { finalize(stmt); throw new Exception("multiple statements in one SQL are not supported; trailing SQL would be skipped (inspect the full SQL string)"); }
        try
        {
            CheckParamCount(stmt, parameters != null ? parameters.Length : 0);
            if (parameters != null)
                for (int i = 0; i < parameters.Length; i++) Bind(stmt, i + 1, parameters[i]);
            rc = step(stmt);
            // RETURNING 付きの書き込みは SQLITE_ROW を返すため、行を消費して DONE まで確認する
            // (ROW を失敗と扱わない: 行は保存済みで、再試行による重複追加を防ぐ)
            while (rc == SQLITE_ROW) { rc = step(stmt); }
            if (rc != SQLITE_DONE) throw new Exception("SQLite step failed (" + rc + "): " + ErrText(db));
            return changes(db);   // 実際の影響行数
        }
        finally { finalize(stmt); }
    }

    // 名前付きバインド: 辞書キーを :key/@key/$key のいずれかとして SQL 内を探索し該当位置にバインドする
    // (winsqlite3 の位置バインドは辞書キーを捨てるため、nuget の名前バインドと保存値が食い違う)
    static int LocateNamedParam(IntPtr stmt, string name)
    {
        foreach (char prefix in new char[] { ':', '@', '$' })
        {
            int idx = bind_parameter_index(stmt, Utf8Bytes(prefix + name));
            if (idx != 0) return idx;
        }
        return 0;
    }

    public static int NonQueryNamed(IntPtr db, string sql, string[] names, object[] values)
    {
        IntPtr stmt;
        byte[] sqlBytes = Utf8Bytes(sql);
        IntPtr tail;
        int rc = prepare_v2(db, sqlBytes, -1, out stmt, out tail);
        if (rc != 0) throw new Exception("SQLite prepare failed (" + rc + "): " + ErrText(db) + " SQL: " + sql);
        if (HasTrailingSql(tail)) { finalize(stmt); throw new Exception("multiple statements in one SQL are not supported; trailing SQL would be skipped (inspect the full SQL string)"); }
        try
        {
            CheckParamCount(stmt, names.Length);
            for (int i = 0; i < names.Length; i++)
            {
                int idx = LocateNamedParam(stmt, names[i]);
                if (idx == 0) throw new Exception("named parameter not found in SQL: " + names[i]);
                Bind(stmt, idx, values[i]);
            }
            rc = step(stmt);
            while (rc == SQLITE_ROW) { rc = step(stmt); }
            if (rc != SQLITE_DONE) throw new Exception("SQLite step failed (" + rc + "): " + ErrText(db));
            return changes(db);
        }
        finally { finalize(stmt); }
    }

    public static DataTable QueryNamed(IntPtr db, string sql, string[] names, object[] values)
    {
        IntPtr stmt;
        byte[] sqlBytes = Utf8Bytes(sql);
        IntPtr tail;
        int rc = prepare_v2(db, sqlBytes, -1, out stmt, out tail);
        if (rc != 0) throw new Exception("SQLite prepare failed (" + rc + "): " + ErrText(db) + " SQL: " + sql);
        if (HasTrailingSql(tail)) { finalize(stmt); throw new Exception("multiple statements in one SQL are not supported; trailing SQL would be skipped (inspect the full SQL string)"); }
        var dt = new DataTable();
        try
        {
            int n = column_count(stmt);
            for (int i = 0; i < n; i++)
            {
                string baseName = ColName(stmt, i);
                string nm = baseName;
                int k = 0;
                while (dt.Columns.Contains(nm)) { k++; nm = baseName + "_" + k; }
                dt.Columns.Add(nm, typeof(object));
            }
            CheckParamCount(stmt, names.Length);
            for (int i = 0; i < names.Length; i++)
            {
                int idx = LocateNamedParam(stmt, names[i]);
                if (idx == 0) throw new Exception("named parameter not found in SQL: " + names[i]);
                Bind(stmt, idx, values[i]);
            }
            while ((rc = step(stmt)) == SQLITE_ROW)
            {
                var row = dt.NewRow();
                for (int i = 0; i < n; i++)
                {
                    switch (column_type(stmt, i))
                    {
                        case 1: row[i] = column_int64(stmt, i); break;                                    // INTEGER
                        case 2: row[i] = column_double(stmt, i); break;                                   // FLOAT
                        case 3: row[i] = Utf8(column_text(stmt, i), column_bytes(stmt, i)); break;        // TEXT
                        case 4: { int blen = column_bytes(stmt, i); byte[] bb = new byte[blen]; if (blen > 0) Marshal.Copy(column_blob(stmt, i), bb, 0, blen); row[i] = bb; break; }        // BLOB はバイト列のまま返す(column_text 変換は元列を壊す)
                        case 5: row[i] = DBNull.Value; break;                                             // NULL
                        default: row[i] = DBNull.Value; break;
                    }
                }
                dt.Rows.Add(row);
            }
            if (rc != SQLITE_DONE) throw new Exception("SQLite step failed (" + rc + "): " + ErrText(db));
        }
        finally { finalize(stmt); }
        return dt;
    }

    public static DataTable Query(IntPtr db, string sql, object[] parameters)
    {
        IntPtr stmt;
        byte[] sqlBytes = Utf8Bytes(sql);
        IntPtr tail;
        int rc = prepare_v2(db, sqlBytes, -1, out stmt, out tail);
        if (rc != 0) throw new Exception("SQLite prepare failed (" + rc + "): " + ErrText(db) + " SQL: " + sql);
        if (HasTrailingSql(tail)) { finalize(stmt); throw new Exception("multiple statements in one SQL are not supported; trailing SQL would be skipped (inspect the full SQL string)"); }
        var dt = new DataTable();
        try
        {
            int n = column_count(stmt);
            for (int i = 0; i < n; i++)
            {
                string baseName = ColName(stmt, i);
                string nm = baseName;
                int k = 0;
                while (dt.Columns.Contains(nm)) { k++; nm = baseName + "_" + k; }
                dt.Columns.Add(nm, typeof(object));
            }
            CheckParamCount(stmt, parameters != null ? parameters.Length : 0);
            if (parameters != null)
                for (int i = 0; i < parameters.Length; i++) Bind(stmt, i + 1, parameters[i]);
            while ((rc = step(stmt)) == SQLITE_ROW)
            {
                var row = dt.NewRow();
                for (int i = 0; i < n; i++)
                {
                    switch (column_type(stmt, i))
                    {
                        case 1: row[i] = column_int64(stmt, i); break;                                    // INTEGER
                        case 2: row[i] = column_double(stmt, i); break;                                   // FLOAT
                        case 3: row[i] = Utf8(column_text(stmt, i), column_bytes(stmt, i)); break;        // TEXT
                        case 4: { int blen = column_bytes(stmt, i); byte[] bb = new byte[blen]; if (blen > 0) Marshal.Copy(column_blob(stmt, i), bb, 0, blen); row[i] = bb; break; }        // BLOB はバイト列のまま返す(column_text 変換は元列を壊す)
                        case 5: row[i] = DBNull.Value; break;                                             // NULL
                        default: row[i] = DBNull.Value; break;
                    }
                }
                dt.Rows.Add(row);
            }
            if (rc != SQLITE_DONE) throw new Exception("SQLite step failed (" + rc + "): " + ErrText(db));
        }
        finally { finalize(stmt); }
        return dt;
    }
}
'@

function New-SqliteConnection {
    <#
    .SYNOPSIS
        SQLite 接続を生成する(プロバイダ: winsqlite3=既定 / nuget=System.Data.SQLite)
    .EXAMPLE
        $cn = New-SqliteConnection -DbPath 'C:\app\data\app.db'
    #>
    param(
        [Parameter(Mandatory=$true)][string]$DbPath,
        [ValidateSet('winsqlite3','nuget')][string]$Provider = 'winsqlite3'
    )
    # 相対パスは PowerShell の現在位置(Get-Location)基準で絶対化する。
    # GetFullPath だけでは .NET プロセス CWD を使うため Set-Location 後に別の場所に作られる
    # (:memory: は正規化しない。既に絶対のパスはそのまま)
    if ($DbPath -notmatch '^:memory:' -and -not [System.IO.Path]::IsPathRooted($DbPath)) {
        $DbPath = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).ProviderPath $DbPath))
    }
    $dir = Split-Path $DbPath -Parent
    if ($dir -and !(Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    # 既存ファイルが SQLite 形式かを確認してから開く(accdb 等の誤指定の防止。
    # プロバイダ分岐より前に置き、winsqlite3/nuget の両方同じメッセージで拒否する)
    if ((Test-Path -LiteralPath $DbPath) -and ((Get-Item -LiteralPath $DbPath).Length -gt 0)) {
        $fs = [System.IO.File]::Open($DbPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $head = New-Object byte[] 16
            [void]$fs.Read($head, 0, 16)
        } finally { $fs.Close() }
        # マジックは "SQLite format 3"(15 バイト)+ NUL。末尾 NUL まで一致で比較する
        $magic = [System.Text.Encoding]::ASCII.GetString($head, 0, 15)
        if ($magic -ne 'SQLite format 3' -or $head[15] -ne 0) {
            throw "not a SQLite database (existing file is not 'SQLite format 3'): $DbPath"
        }
    }

    if ($Provider -eq 'nuget') {
        $dll = Get-SqliteNuGetAssembly
        if (-not ('System.Data.SQLite.SQLiteConnection' -as [type])) { Add-Type -Path $dll }
        $cs = New-Object System.Data.SQLite.SQLiteConnectionStringBuilder
        $cs.DataSource = $DbPath
        # プーリング無効: Close() 後もファイルハンドルを保持すると DB ファイルがロックされるため
        $cs.Pooling = $false
        $cn = New-Object System.Data.SQLite.SQLiteConnection $cs.ConnectionString
        try {
            $cn.Open()
        } catch {
            $cn.Dispose()
            throw
        }
        return [PSCustomObject]@{ Provider = 'nuget'; Connection = $cn }
    }

    # winsqlite3 経路でのみ C# をコンパイル(Import 時コストを呼出側へ持たせない)
    if (-not ('WinSqlite' -as [type])) {
        Add-Type -TypeDefinition $script:WinSqliteSrc -Language CSharp -ReferencedAssemblies 'System.Data','System.Xml'
    }
    $db = [IntPtr]::Zero
    $rc = [WinSqlite]::open16($DbPath, [ref]$db)
    if ($rc -ne 0) {
        # 失敗時も非 NULL ハードルが返り得るため解放してから投げる
        if ($db -ne [IntPtr]::Zero) { [void][WinSqlite]::close_v2($db) }
        throw "SQLite open failed ($rc) for: $DbPath"
    }
    return [PSCustomObject]@{ Provider = 'winsqlite3'; Db = $db }
}

# DLL の PE ヘッダ Machine 型からビット数を検証する(flat 配置の Interop はパスからビット数不明。
# 誤ビット数をコピーして System.Data.SQLite のネイティブ読み込み失敗/予期せぬ動作になるのを防ぐ)
function Test-SqliteInteropBitness([string]$File, [string]$Arch) {
    $bytes = [System.IO.File]::ReadAllBytes($File)
    if ($bytes.Length -lt 0x42) { return $false }
    $peOffset = [System.BitConverter]::ToInt32($bytes, 0x3C)
    if ($peOffset -le 0 -or $peOffset + 6 -gt $bytes.Length) { return $false }
    if ($bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset+1] -ne 0x45) { return $false }   # 'PE' signature
    $machine = [System.BitConverter]::ToUInt16($bytes, $peOffset + 4)
    if ($Arch -eq 'x64') { return $machine -eq 0x8664 }
    if ($Arch -eq 'x86') { return $machine -eq 0x014C }
    return $false
}

function Set-SqliteNuGetDir {
    <#
    .SYNOPSIS
        NuGet DLL 格納ディレクトリをモジュールスコープで設定する(呼び出し側からの $script: 代入では効かないため公開)
    .EXAMPLE
        Set-SqliteNuGetDir -Path 'C:\app\vendor\sqlite'
    #>
    param([Parameter(Mandatory=$true)][string]$Path)
    if (!(Test-Path -LiteralPath (Join-Path $Path 'System.Data.SQLite.dll'))) {
        throw "System.Data.SQLite.dll not found in: $Path"
    }
    # 設定時の PowerShell の現在位置基準で絶対化する(作業場所変更後の解釈ズレを防ぐ)
    if (-not [System.IO.Path]::IsPathRooted($Path)) {
        $Path = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).ProviderPath $Path))
    }
    # System.Data.SQLite は <dir>\<arch>\SQLite.Interop.dll を事前読み込みする。
    # arch subdir に無い場合、<dir> 内から対応ビット数のものをコピーする
    $arch = if ([Environment]::Is64BitProcess) { 'x64' } else { 'x86' }
    $archDir = Join-Path $Path $arch
    if (!(Test-Path -LiteralPath (Join-Path $archDir 'SQLite.Interop.dll'))) {
        $src = Get-ChildItem -LiteralPath $Path -Recurse -Filter 'SQLite.Interop.dll' -ErrorAction SilentlyContinue |
            Where-Object { $_.Directory.Name -eq $arch } | Select-Object -First 1
        if (!$src) {
            # flat 配置のフォールバック: PE ヘッダでビット数を検証してからコピー(誤ビット数コピー防止)
            $flat = Get-ChildItem -LiteralPath $Path -Filter 'SQLite.Interop.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($flat) {
                if (!(Test-SqliteInteropBitness $flat.FullName $arch)) {
                    throw "SQLite.Interop.dll found in '$Path' but its bitness does not match the process ($arch). Place the correct-bitness DLL in '$archDir' or restore the NuGet layout."
                }
                $src = $flat
            }
        }
        if ($src) {
            if (!(Test-Path -LiteralPath $archDir)) { New-Item -ItemType Directory -Path $archDir -Force | Out-Null }
            Copy-Item -LiteralPath $src.FullName -Destination (Join-Path $archDir 'SQLite.Interop.dll') -Force
        } else {
            # 匹配する Interop が無い場合は黙って続行せず明示的に失敗(後段のネイティブ読み込み失敗より原因が明確)
            throw "SQLite.Interop.dll for $arch not found under '$Path'. Place it in '$archDir' or restore the NuGet layout (System.Data.SQLite.Core + Stub)."
        }
    }
    $script:SqliteNuGetDir = $Path
}

function Get-SqliteNuGetAssembly {
    # System.Data.SQLite.dll の探索順: $script:SqliteNuGetDir → リポジトリ packages/ → PATH 経由の登録先
    if ($script:SqliteNuGetDir -and (Test-Path -LiteralPath (Join-Path $script:SqliteNuGetDir 'System.Data.SQLite.dll'))) {
        return (Join-Path $script:SqliteNuGetDir 'System.Data.SQLite.dll')
    }
    # modules → scripts → framework → リポジトリルート(3 段)
    $root = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
    $candidate = Join-Path $root 'packages'
    if (Test-Path -LiteralPath $candidate) {
        $found = Get-ChildItem -LiteralPath $candidate -Recurse -Filter 'System.Data.SQLite.dll' -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match 'net4' } | Select-Object -First 1
        if ($found) {
            # Interop は build/<tfm>/<arch>/ にあり lib/ 配下には無い。packages 全体を探索し、
            # 管理 DLL ディレクトリのアーキ subdir へコピーする(System.Data.SQLite のネイティブ事前読み込み経路)。
            # 型ロード済み(=Interop もロード済み)なら上書きすると書き込み拒否になるため、初回のみコピーする
            if (-not ('System.Data.SQLite.SQLiteConnection' -as [type])) {
                $arch = if ([Environment]::Is64BitProcess) { 'x64' } else { 'x86' }
                $interop = Get-ChildItem -LiteralPath $candidate -Recurse -Filter 'SQLite.Interop.dll' -ErrorAction SilentlyContinue |
                    Where-Object { $_.Directory.Name -eq $arch } | Select-Object -First 1
                if ($interop) {
                    $targetDir = Join-Path $found.Directory.FullName $arch
                    if (!(Test-Path -LiteralPath $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }
                    Copy-Item -LiteralPath $interop.FullName -Destination (Join-Path $targetDir 'SQLite.Interop.dll') -Force
                }
            }
            return $found.FullName
        }
    }
    throw "System.Data.SQLite.dll が見つかりません。nuget install System.Data.SQLite.Core -OutputDirectory packages を実行するか、`$script:SqliteNuGetDir を設定してください。"
}

# プレースホルダ(?)の数を数える(文字列リテラル・行コメント・ブロックコメント・[] 引用を除く)。
# nuget 経路のパラメータ数一致検査に使う(winsqlite3 経路は sqlite3_bind_parameter_count で正確に検査)
function Count-SqlitePlaceholders([string]$Sql) {
    $count = 0
    $quote = [char]0
    $numbered = @()   # ?NNN は重複して数えない(?1 + ?1 は 1 個)
    $chars = $Sql.ToCharArray()
    for ($i = 0; $i -lt $chars.Length; $i++) {
        $c = $chars[$i]
        if ($quote -ne [char]0) {
            if ($c -eq $quote) {
                if ($quote -eq [char]"'" -and $i + 1 -lt $chars.Length -and $chars[$i+1] -eq [char]"'") { $i++; continue }  # '' エスケープ
                $quote = [char]0
            }
            continue
        }
        if ($c -eq "'" -or $c -eq '"' -or $c -eq '`') { $quote = $c; continue }
        if ($c -eq '[') { $quote = [char]']'; continue }
        if ($c -eq '-' -and $i + 1 -lt $chars.Length -and $chars[$i+1] -eq '-') {
            while ($i + 1 -lt $chars.Length -and $chars[$i+1] -ne "`n") { $i++ }
            continue
        }
        if ($c -eq '/') {
            if ($i + 1 -lt $chars.Length -and $chars[$i+1] -eq '*') {
                $i += 2
                while ($i + 1 -lt $chars.Length -and -not ($chars[$i] -eq '*' -and $chars[$i+1] -eq '/')) { $i++ }
                $i++   # '/' を指す(ループの i++ で closing の次に進む)
                continue
            }
        }
        if ($c -eq '?') {
            $j = $i + 1
            $num = ''
            while ($j -lt $chars.Length -and $chars[$j] -match '[0-9]') { $num += $chars[$j]; $j++ }
            if ($num -ne '') {
                if ($numbered -cnotcontains $num) { $numbered += $num; $count++ }
                $i = $j - 1
            } else {
                $count++
            }
            continue
        }
        if ($c -eq ':' -or $c -eq '@' -or $c -eq '$') {
            # 名前付きプレースホルダー :name / @name / $name(異なる名前を各 1 個として数える)
            $j = $i + 1
            $nm = ''
            while ($j -lt $chars.Length -and ($chars[$j] -cmatch '[A-Za-z0-9_\x80-\uFFFF]')) { $nm += $chars[$j]; $j++ }
            if ($nm -ne '') {
                $tag = "$($c)$nm"
                if ($numbered -cnotcontains $tag) { $numbered += $tag; $count++ }
                $i = $j - 1
            }
            continue
        }
    }
    return $count
}

# 複数文 SQL を拒否する(nuget 経路用: System.Data.SQLite は後続文を黙って実行する(2027-01-02 実測確認)。
# winsqlite3 経路は C# 側の HasTrailingSql で同等の拒否を行う)。引用符/コメント内の ; は対象外。
# CREATE TRIGGER 内の BEGIN...END / CASE...END はトリガー本体の一部として扱う(内の ; は文区切りでない)。
# winsqlite3 は prepare ベースの検査が本質的に処理する。System.Data.SQLite も CREATE TRIGGER は
# ネイティブに受理する(実測 2027-01-02)ため、このスキャナだけの認識不足だった
function Assert-SqliteSingleStatement([string]$Sql) {
    $chars = $Sql.ToCharArray()
    $quote = [char]0
    $inCreateTrigger = $false
    $blockDepth = 0   # トリガー内で未閉の BEGIN/CASE 数(END が内側から閉じる)
    $i = 0
    while ($i -lt $chars.Length) {
        $c = $chars[$i]
        if ($quote -ne [char]0) {
            if ($c -eq $quote) {
                if ($quote -eq [char]"'" -and $i + 1 -lt $chars.Length -and $chars[$i+1] -eq [char]"'") { $i += 2; continue }
                $quote = [char]0
            }
            $i++
            continue
        }
        if ($c -eq "'" -or $c -eq '"' -or $c -eq '`') { $quote = $c; $i++; continue }
        if ($c -eq '[') { $quote = [char]']'; $i++; continue }
        if ($c -eq '-' -and $i + 1 -lt $chars.Length -and $chars[$i+1] -eq '-') {
            while ($i -lt $chars.Length -and $chars[$i] -ne "`n") { $i++ }
            continue
        }
        if ($c -eq '/' -and $i + 1 -lt $chars.Length -and $chars[$i+1] -eq '*') {
            $i += 2
            while ($i + 1 -lt $chars.Length -and -not ($chars[$i] -eq '*' -and $chars[$i+1] -eq '/')) { $i++ }
            $i += 2
            continue
        }
        if ($c -match '[A-Za-z]') {
            # 引用符/コメント外の単語スキャン(キーワード認識)。丸ごと一致なので部分文字列(REPLACE 等)は誤検出しない
            $word = ''
            $j = $i
            while ($j -lt $chars.Length -and ($chars[$j] -match '[A-Za-z0-9_]')) { $word += $chars[$j]; $j++ }
            $uw = $word.ToUpperInvariant()
            if ($uw -eq 'CREATE') {
                # CREATE [TEMP|TEMPORARY] [IF NOT EXISTS] TRIGGER の TRIGGER を先読みして本体モードに入る
                $k = $j
                while ($k -lt $chars.Length) {
                    while ($k -lt $chars.Length -and $chars[$k] -match '\s') { $k++ }
                    if ($k -ge $chars.Length -or $chars[$k] -notmatch '[A-Za-z]') { break }
                    $w2 = ''
                    while ($k -lt $chars.Length -and ($chars[$k] -match '[A-Za-z0-9_]')) { $w2 += $chars[$k]; $k++ }
                    $u2 = $w2.ToUpperInvariant()
                    if ($u2 -eq 'TRIGGER') { $inCreateTrigger = $true; break }
                    if ($u2 -eq 'TEMP' -or $u2 -eq 'TEMPORARY' -or $u2 -eq 'IF' -or $u2 -eq 'NOT' -or $u2 -eq 'EXISTS') { continue }
                    break
                }
            } elseif ($inCreateTrigger) {
                # トリガー本体: BEGIN/CASE で深度+1、END で-1(CASE...END も END で閉じるため同一カウンター)
                if ($uw -eq 'BEGIN' -or $uw -eq 'CASE') { $blockDepth++ }
                elseif ($uw -eq 'END' -and $blockDepth -gt 0) { $blockDepth-- }
            }
            $i = $j
            continue
        }
        if ($c -eq ';') {
            if ($blockDepth -gt 0) { $i++; continue }   # トリガー本体内の ; は文区切りでない
            # セミコロン後に引用符/コメント外の内容があるか(あれば後続文として拒否)
            $j = $i + 1
            while ($j -lt $chars.Length) {
                $t = $chars[$j]
                if ($t -eq '-' -and $j + 1 -lt $chars.Length -and $chars[$j+1] -eq '-') { while ($j -lt $chars.Length -and $chars[$j] -ne "`n") { $j++ }; continue }
                if ($t -eq '/' -and $j + 1 -lt $chars.Length -and $chars[$j+1] -eq '*') { $j += 2; while ($j + 1 -lt $chars.Length -and -not ($chars[$j] -eq '*' -and $chars[$j+1] -eq '/')) { $j++ }; $j += 2; continue }
                if ($t -notmatch '\s') { throw "multiple statements in one SQL are not supported; trailing SQL would be executed (inspect the full SQL string)" }
                $j++
            }
            return
        }
        $i++
    }
}

# パラメータを object[] に正規化する。byte[]/string は 1 要素として保持する
# (PS の += や ForEach-Object は配列値を展開し、byte[] が個々のバイトに壊れるため)
function ConvertTo-SqliteParamArray($Parameters) {
    if ($null -eq $Parameters) { return $null }
    $list = New-Object 'System.Collections.Generic.List[object]'
    if ($Parameters -is [byte[]] -or $Parameters -is [string]) {
        $list.Add($Parameters)
    } elseif ($Parameters -is [System.Collections.IDictionary]) {
        foreach ($k in $Parameters.Keys) { $list.Add($Parameters[$k]) }
    } elseif ($Parameters -is [System.Collections.IEnumerable]) {
        foreach ($v in $Parameters) { $list.Add($v) }
    } else {
        $list.Add($Parameters)
    }
    # , で包んで PS の戻り値展開を防ぐ(@($null) の 1 要素配列が単一 $null に潰れるため)
    return ,$list.ToArray()
}

function Invoke-SqliteQuery {
    param(
        [Parameter(Mandatory=$true)]$Connection,
        [Parameter(Mandatory=$true)][string]$Sql,
        $Parameters = $null
    )
    $params = ConvertTo-SqliteParamArray $Parameters
    if ($Connection.Provider -eq 'nuget') {
        Assert-SqliteSingleStatement $Sql
        # byte[] 等を展開せず 1 要素として数える(正規化ヘルパと同一基準。@() はネストするため直接 .Count)
        $supplied = 0
        if ($null -ne $Parameters) { $supplied = (ConvertTo-SqliteParamArray $Parameters).Count }
        $needed = Count-SqlitePlaceholders $Sql
        if ($supplied -ne $needed) { throw "parameter count mismatch: SQL has $needed placeholder(s), got $supplied value(s)" }
        $cmd = $Connection.Connection.CreateCommand()
        try {
            $cmd.CommandText = $Sql
            Add-SqliteParameters -Command $cmd -Parameters $Parameters
            $da = New-Object System.Data.SQLite.SQLiteDataAdapter $cmd
            try {
                $dt = New-Object System.Data.DataTable
                [void]$da.Fill($dt)
                return ,$dt
            } finally { $da.Dispose() }
        } finally { $cmd.Dispose() }
    }
    # , で包んで PS パイプラインの DataTable 展開(行の列挙)を防ぐ
    if ($Parameters -is [System.Collections.IDictionary]) {
        # 辞書形式は名前付きバインド(キーを :key/@key/$key として探索)。nuget 経路と同じキー-値対応を維持する
        $names = New-Object 'System.Collections.Generic.List[string]'
        $vals = New-Object 'System.Collections.Generic.List[object]'
        foreach ($k in $Parameters.Keys) { $names.Add([string]$k); $vals.Add($Parameters[$k]) }
        return ,([WinSqlite]::QueryNamed($Connection.Db, $Sql, $names.ToArray(), $vals.ToArray()))
    }
    return ,([WinSqlite]::Query($Connection.Db, $Sql, $params))
}

function Invoke-SqliteNonQuery {
    param(
        [Parameter(Mandatory=$true)]$Connection,
        [Parameter(Mandatory=$true)][string]$Sql,
        $Parameters = $null
    )
    if ($Connection.Provider -eq 'nuget') {
        Assert-SqliteSingleStatement $Sql
        # byte[] 等を展開せず 1 要素として数える(正規化ヘルパと同一基準。@() はネストするため直接 .Count)
        $supplied = 0
        if ($null -ne $Parameters) { $supplied = (ConvertTo-SqliteParamArray $Parameters).Count }
        $needed = Count-SqlitePlaceholders $Sql
        if ($supplied -ne $needed) { throw "parameter count mismatch: SQL has $needed placeholder(s), got $supplied value(s)" }
        $cmd = $Connection.Connection.CreateCommand()
        try {
            $cmd.CommandText = $Sql
            Add-SqliteParameters -Command $cmd -Parameters $Parameters
            return $cmd.ExecuteNonQuery()
        } finally { $cmd.Dispose() }
    }
    $params = ConvertTo-SqliteParamArray $Parameters
    if ($Parameters -is [System.Collections.IDictionary]) {
        # 辞書形式は名前付きバインド(キーを :key/@key/$key として探索)。nuget 経路と同じキー-値対応を維持する
        $names = New-Object 'System.Collections.Generic.List[string]'
        $vals = New-Object 'System.Collections.Generic.List[object]'
        foreach ($k in $Parameters.Keys) { $names.Add([string]$k); $vals.Add($Parameters[$k]) }
        return [WinSqlite]::NonQueryNamed($Connection.Db, $Sql, $names.ToArray(), $vals.ToArray())
    }
    return [WinSqlite]::NonQuery($Connection.Db, $Sql, $params)
}

function Add-SqliteParameters {
    param($Command, $Parameters)
    if ($null -eq $Parameters) { return }
    # byte[] 等を展開しないよう正規化ヘルパ経由(object[] を 1 要素として保持)。
    # @() で包まない: ヘルパは comma ラップで配列を返すため @() だとネストする
    $values = ConvertTo-SqliteParamArray $Parameters
    # SQLiteParameterCollection に AddWithValue が無いため明示的 SQLiteParameter で追加。
    # 辞書形式(IDictionary)のときはキーを参数名としてバインドする(:v/@v/$v 名前付き対応。
    # System.Data.SQLite は名前付きプレースホルダーに名前付き参数を要求するため)
    $isDict = $Parameters -is [System.Collections.IDictionary]
    $dictKeys = @()
    if ($isDict) { foreach ($k in $Parameters.Keys) { $dictKeys += [string]$k } }
    $idx = 0
    foreach ($v in $values) {
        $p = New-Object System.Data.SQLite.SQLiteParameter
        if ($isDict -and $idx -lt $dictKeys.Count) { $p.ParameterName = $dictKeys[$idx] }
        if ($null -eq $v) { $p.Value = [DBNull]::Value }
        elseif ($v -is [bool]) { $p.Value = $(if ($v) { 1 } else { 0 }) }
        elseif ($v -is [DateTime]) { $p.Value = $v.ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture) }
        elseif ($v -is [decimal]) { $p.Value = [double]$v }   # winsqlite3 経路と同じ REAL 保存に統一(桁落ちは既知の制限)
        else { $p.Value = $v }
        [void]$Command.Parameters.Add($p)
        $idx++
    }
}

# app.json field type -> SQLite DDL 型
function Get-SqliteDDLType([string]$Type) {
    switch ($Type) {
        'number' { 'REAL' }
        'date'   { 'TEXT' }
        'bool'   { 'INTEGER' }
        'lookup' { 'INTEGER' }
        default  { 'TEXT' }
    }
}

function Get-SqliteIdent([string]$Name) { '"' + ($Name -replace '"', '""') + '"' }

# SQLite の識別子照合キー: ASCII の大文字小文字は同一視(SQLite の仕様)し、
# Unicode(Å/å 等)は区別する。Ordinal HashSet に this キーを入れることで両立させる
function Get-SqliteIdentKey([string]$Name) {
    $chars = $Name.ToCharArray()
    for ($i = 0; $i -lt $chars.Length; $i++) {
        if ($chars[$i] -lt 128) { $chars[$i] = [char]::ToUpperInvariant($chars[$i]) }
    }
    return -join $chars
}

# Hashtable と PSCustomObject の両方を列挙する(Get-MergedTables の tables は Hashtable のため
# PSObject.Properties だけだと空になる。AccessDb の Get-Entries と同方式)
function Get-SqliteEntries($Obj) {
    if ($Obj -is [System.Collections.IDictionary]) {
        foreach ($e in $Obj.GetEnumerator()) {
            [PSCustomObject]@{ Name = [string]$e.Key; Value = $e.Value }
        }
    } else {
        $Obj.PSObject.Properties
    }
}

function Initialize-SqliteStore {
    <#
    .SYNOPSIS
        SQLite DB が無ければ生成し、基本DDL(T_Log等)と app.json のテーブル/列を同期する(追加のみ)
    .EXAMPLE
        Initialize-SqliteStore -DbPath 'C:\app\data\app.db' -AppJson $merged
    #>
    param(
        [Parameter(Mandatory=$true)][string]$DbPath,
        $AppJson = $null,
        [ValidateSet('winsqlite3','nuget')][string]$Provider = 'winsqlite3'
    )
    # :memory: は関数終了で接続を閉じるためインメモリ DB が破棄され、返り値のパスが無意味になる。明示的に拒否
    if ($DbPath -match '^:memory:') {
        throw "Initialize-SqliteStore does not support :memory: (the in-memory DB is discarded when the function ends). Use a file path."
    }
    # 相対パスは PowerShell の現在位置基準で絶対化して返り値/接続先を一致させる
    if (-not [System.IO.Path]::IsPathRooted($DbPath)) {
        $DbPath = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).ProviderPath $DbPath))
    }
    $conn = New-SqliteConnection -DbPath $DbPath -Provider $Provider
    try {
        $baseTables = [ordered]@{
            'T_Log'          = @('"Timestamp" TEXT', '"Level" TEXT', '"Source" TEXT', '"Message" TEXT')
            'M_Workflow'     = @('"WorkflowId" TEXT PRIMARY KEY', '"Name" TEXT', '"IsActive" INTEGER')
            'M_WorkflowStep' = @('"StepId" INTEGER PRIMARY KEY AUTOINCREMENT', '"WorkflowId" TEXT', '"StepOrder" INTEGER', '"ActionName" TEXT', '"Parameters" TEXT', '"Note" TEXT', '"IsActive" INTEGER', '"ValidFrom" TEXT', '"ValidTo" TEXT')
        }
        # $defs: List(挿入順)+ Ordinal Dictionary(キー=Get-SqliteIdentKey)。
        # PS の @{} / [ordered]@{} はキーの Unicode 大文字小文字を同一視するため Å/å が打ち消し合う。
        # 同一キー(ASCII 大小区別なし)は後勝ち(ベース定義を AppJson が上書きする意味を維持)
        $defsList = New-Object 'System.Collections.Generic.List[object]'
        $defsIndex = New-Object 'System.Collections.Generic.Dictionary[string,int]' ([System.StringComparer]::Ordinal)
        foreach ($k in $baseTables.Keys) {
            $key = Get-SqliteIdentKey $k
            $entry = @{ Key = $key; Name = $k; Cols = $baseTables[$k] }
            if ($defsIndex.ContainsKey($key)) { $defsList[$defsIndex[$key]] = $entry }
            else { $defsIndex[$key] = $defsList.Count; $defsList.Add($entry) }
        }
        if ($AppJson -and $AppJson.tables) {
            foreach ($prop in (Get-SqliteEntries $AppJson.tables)) {
                $key = Get-SqliteIdentKey $prop.Name
                $entry = @{
                    Key  = $key
                    Name = $prop.Name
                    Cols = @($prop.Value.fields | ForEach-Object { '{0} {1}' -f (Get-SqliteIdent $_.name), (Get-SqliteDDLType $_.type) })
                }
                if ($defsIndex.ContainsKey($key)) { $defsList[$defsIndex[$key]] = $entry }
                else { $defsIndex[$key] = $defsList.Count; $defsList.Add($entry) }
            }
        }

        # 既存テーブル/列のキャッシュ。SQLite は ASCII の大文字小文字を同一視するが
        # Unicode(Å/å 等)は区別する → ASCII 正規化キー + Ordinal HashSet で両立する
        # (PS の @{} は Unicode まで同一視するため使えない)
        $existing = New-Object 'System.Collections.Generic.HashSet[string]'
        $tblDt = Invoke-SqliteQuery -Connection $conn -Sql "SELECT name FROM sqlite_master WHERE type='table'"
        foreach ($r in $tblDt.Rows) { [void]$existing.Add((Get-SqliteIdentKey ([string]$r['name']))) }
        $colCache = New-Object 'System.Collections.Generic.Dictionary[string,System.Collections.Generic.HashSet[string]]' ([System.StringComparer]::Ordinal)
        foreach ($def in $defsList) {
            if ($existing.Contains($def.Key)) {
                $have = New-Object 'System.Collections.Generic.HashSet[string]'
                $infoDt = Invoke-SqliteQuery -Connection $conn -Sql ('PRAGMA table_info(' + (Get-SqliteIdent $def.Name) + ')')
                foreach ($r in $infoDt.Rows) { [void]$have.Add((Get-SqliteIdentKey ([string]$r['name']))) }
                $colCache[$def.Key] = $have
            }
        }

        foreach ($def in $defsList) {
            if (!$existing.Contains($def.Key)) {
                $hasOwnPk = ($def.Cols | Where-Object { $_ -cmatch '\bAUTOINCREMENT\b|PRIMARY\s+KEY\b' })   # 大小区別+単語境界: 'AUTOINCREMENTValue' 等の列名を PK と誤認しない
                $cols = @()
                if (!$hasOwnPk) { $cols += '"Id" INTEGER PRIMARY KEY AUTOINCREMENT' }
                $cols += $def.Cols
                [void](Invoke-SqliteNonQuery -Connection $conn -Sql ('CREATE TABLE ' + (Get-SqliteIdent $def.Name) + ' (' + ($cols -join ', ') + ')'))
            } else {
                foreach ($col in $def.Cols) {
                    # 引用付き列名("Display Name" 等)はスペースを含めて名前として扱う。
                    # "" エスケープ(A"B -> "A""B")は復号してから照合する
                    $colName = $null
                    if ($col -match '^\s*"((?:[^"]|"")*)"') { $colName = $Matches[1] -replace '""', '"' }
                    elseif ($col -match '^\s*([^\s\[]+)') { $colName = $Matches[1] }
                    if ($colName -and !$colCache[$def.Key].Contains((Get-SqliteIdentKey $colName))) {
                        [void](Invoke-SqliteNonQuery -Connection $conn -Sql ('ALTER TABLE ' + (Get-SqliteIdent $def.Name) + ' ADD COLUMN ' + $col))
                    }
                }
            }
        }
    } finally {
        if ($conn.Provider -eq 'nuget') { $conn.Connection.Dispose() } else { [void][WinSqlite]::close_v2($conn.Db) }
    }
    $DbPath
}

# テーブルに Id 列が存在するかを検査する。Id 欠落時に SELECT "Id" は SQLite の DQS
# (ダブルクォート文字列フォールバック)で文字列リテラルになり、UPDATE が 0 行更新で
# 黙って成功する(サイレント無更新)。own-PK テーブルは明示的に拒否する
function Test-SqliteTableHasId {
    param($Connection, [Parameter(Mandatory=$true)][string]$Table)
    $tiDt = Invoke-SqliteQuery -Connection $Connection -Sql ('PRAGMA table_info(' + (Get-SqliteIdent $Table) + ')')
    foreach ($r in $tiDt.Rows) { if ((Get-SqliteIdentKey ([string]$r['name'])) -eq 'ID') { return $true } }
    return $false
}

function Merge-SqliteRow {
    <#
    .SYNOPSIS
        キーで引き当てて UPDATE / 無ければ INSERT(AccessDb の Merge-Row 相当)
    .EXAMPLE
        Merge-SqliteRow -Table 'customers' -KeyField 'Name' -Row @{ Name='山田'; Amount=1 }
    #>
    param(
        $Connection = $null,
        [Parameter(Mandatory=$true)][string]$Table,
        [Parameter(Mandatory=$true)][string]$KeyField,
        [Parameter(Mandatory=$true)]$Row
    )
    if ($null -eq $Connection) {
        if ($null -eq $global:Cn) { throw "No DB connection. Provide -Connection or set `$global:Cn" }
        $Connection = $global:Cn
    }
    if (!(Test-SqliteTableHasId -Connection $Connection -Table $Table)) {
        throw "Merge-SqliteRow requires an 'Id' column: table '$Table' has none (own-PK tables are not supported; add an Id column or use a different merge strategy)"
    }
    $names = @($Row.Keys)
    $key = $Row[$KeyField]
    # (,$key) で包む: @($key) は byte[] キーを個々のバイトに展開するため(BLOB キー対応)
    $found = Invoke-SqliteQuery -Connection $Connection -Sql ('SELECT "Id" FROM ' + (Get-SqliteIdent $Table) + ' WHERE ' + (Get-SqliteIdent $KeyField) + ' = ?') -Parameters (,$key)
    if ($found.Rows.Count -gt 0) {
        $id = [long]$found.Rows[0]['Id']
        # 既存行の更新対象から Id(自動採番 PK)を除外する。Row に Id が含まれても SET しない
        $updNames = @($names | Where-Object { $_ -ne 'Id' })
        if ($updNames.Count -eq 0) { return $id }   # 更新列がなければ既存 Id をそのまま返す
        $set = ($updNames | ForEach-Object { '{0} = ?' -f (Get-SqliteIdent $_) }) -join ', '
        # byte[] 列値が展開されないよう List[object] で組み立てる
        $valsList = New-Object 'System.Collections.Generic.List[object]'
        foreach ($n in $updNames) { $valsList.Add($Row[$n]) }
        $valsList.Add($id)
        $vals = $valsList.ToArray()
        $updAffected = Invoke-SqliteNonQuery -Connection $Connection -Sql ('UPDATE ' + (Get-SqliteIdent $Table) + ' SET ' + $set + ' WHERE "Id" = ?') -Parameters $vals
        # 影響行数 0 = 書き込みがスキップされた(BEFORE UPDATE トリガーの RAISE(IGNORE) 等)。
        # 成功として Id を返さない(CodeRabbit review 2027-01-02 指摘)
        if ($updAffected -eq 0) {
            throw "Merge-SqliteRow: UPDATE affected 0 rows for '$Table' Id=$id (write skipped, e.g. trigger RAISE(IGNORE)); not returning Id as success"
        }
        return $id
    }
    $colList = ($names | ForEach-Object { Get-SqliteIdent $_ }) -join ', '
    $ph = (@($names) | ForEach-Object { '?' }) -join ', '
    # byte[] 列値が展開されないよう List[object] で組み立てる
    $insList = New-Object 'System.Collections.Generic.List[object]'
    foreach ($n in $names) { $insList.Add($Row[$n]) }
    $insAffected = Invoke-SqliteNonQuery -Connection $Connection -Sql ('INSERT INTO ' + (Get-SqliteIdent $Table) + ' (' + $colList + ') VALUES (' + $ph + ')') -Parameters $insList.ToArray()
    # 影響行数 0 = 行が作成されていない(BEFORE INSERT トリガーの RAISE(IGNORE) 等)。
    # この場合 last_insert_rowid() は別の INSERT の残値を返すため成功として返さない(CodeRabbit review 2027-01-02 指摘)
    if ($insAffected -eq 0) {
        throw "Merge-SqliteRow: INSERT affected 0 rows for '$Table' (row not created, e.g. trigger RAISE(IGNORE)); last_insert_rowid() would be stale"
    }
    if ($Connection.Provider -eq 'nuget') {
        # SQLiteConnection 自体に ExecuteScalar は無いためコマンド経由
        $cmd = $Connection.Connection.CreateCommand()
        try {
            $cmd.CommandText = 'SELECT last_insert_rowid()'
            return [long]$cmd.ExecuteScalar()
        } finally { $cmd.Dispose() }
    }
    return [long][WinSqlite]::last_insert_rowid($Connection.Db)
}

function Get-SqliteLookupRows {
    <#
    .SYNOPSIS
        lookup 用の選択肢 (Id + 表示列) を返す
    .EXAMPLE
        Get-SqliteLookupRows -Table 'prefs' -DisplayColumn 'Name'
    #>
    param(
        $Connection = $null,
        [Parameter(Mandatory=$true)][string]$Table,
        [Parameter(Mandatory=$true)][string]$DisplayColumn
    )
    if ($null -eq $Connection) {
        if ($null -eq $global:Cn) { throw "No DB connection. Provide -Connection or set `$global:Cn" }
        $Connection = $global:Cn
    }
    if (!(Test-SqliteTableHasId -Connection $Connection -Table $Table)) {
        throw "Get-SqliteLookupRows requires an 'Id' column: table '$Table' has none (own-PK tables are not supported)"
    }
    $sql = 'SELECT "Id", {1} FROM {0} ORDER BY {1}' -f (Get-SqliteIdent $Table), (Get-SqliteIdent $DisplayColumn)
    # , で包み DataTable の二重展開(行の列挙)を防ぐ
    return ,(Invoke-SqliteQuery -Connection $Connection -Sql $sql)
}

Export-ModuleMember -Function New-SqliteConnection, Invoke-SqliteQuery, Invoke-SqliteNonQuery, Initialize-SqliteStore, Merge-SqliteRow, Get-SqliteLookupRows, Set-SqliteNuGetDir