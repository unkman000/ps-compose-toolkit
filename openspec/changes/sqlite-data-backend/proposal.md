# Proposal: SQLite データバックエンド(winsqlite3 / NuGet の 2 パターン)

ロードマップ候補「SQLite データバックエンド(owner 指定 2026-12-30)」の実装。ACE OLEDB(.accdb)以外のデータ層選択肢として SQLite を追加する。本変更が提供するのは SQLite 用モジュール(SqliteDb.psm1)とテスト/CI/ドキュメントまでであり、AccessDb との実行時切り替え(store.backend)は対象外(後続の「エンジンディスパッチ」変更で扱う)。

## Why

- ACE OLEDB は Office/M365 依存(16.0/12.0 プロバイダ)で、クリーン環境での導入コストが高い(ロードマップに記録済み)
- SQLite は単一ファイル DB で外部依存が軽く、winsqlite3.dll(Win10 1803+ / Win11 標準同梱)を使えば **ゼロ依存** で PS 5.1 から P/Invoke できる(このマシンの System32 に実在確認済み 2027-01-01)
- 依存同梱が許される環境向けに NuGet パターン(ADO.NET)も用意し、配布形態ごとに選べるようにする

## What Changes

### 1. 新モジュール `framework/scripts/modules/SqliteDb.psm1`

AccessDb.psm1 と同じ契約(add-only)で以下を提供する:

- `New-SqliteConnection -DbPath <path> [-Provider winsqlite3|nuget]` — 接続ファクトリ。Provider 省略時は `winsqlite3`。設定ファイルによる選択(`store.backend`)は後続変更(エンジンディスパッチ)で扱う
- `Invoke-SqliteQuery` / `Invoke-SqliteNonQuery` — DataTable / 影響行数を返す(AccessDb の Invoke-AccessQuery/NonQuery 相当)
- `Initialize-SqliteStore -DbPath <path> -AppJson <merged>` — DB を新規生成 + 基本 DDL(T_Log/M_Workflow/M_WorkflowStep)+ app.json テーブルの add-only 同期(AccessDb の Initialize-Store 相当。drop/rename しない)
- `Merge-SqliteRow` — キー引き当ての upsert。方式は **SELECT+UPDATE/INSERT に確定**(AccessDb の Merge-Row と同方式。一意制約への依存なく、キー列に制約が無くても動作する)
- `Get-SqliteLookupRows` — lookup 選択肢(AccessDb の Get-LookupRows 相当)

### 2. プロバイダ 2 パターン

**(a) winsqlite3 パターン(ゼロ依存・既定)**
- `C:\Windows\System32\winsqlite3.dll` への P/Invoke(Add-Type C# ラッパー): `sqlite3_open16` / `sqlite3_prepare_v2` / `sqlite3_step` / `sqlite3_bind_*`(戻り値検査・`bind_blob`/`bind_text16` 含む) / `sqlite3_column_*` / `sqlite3_close_v2`(`sqlite3_exec` は不使用: 複数文拒否を prepare/step 経路で実装)
- 型バインド: TEXT/REAL/INTEGER/NULL(64bit)。DateTime は ISO8601 TEXT、Bool は INTEGER 0/1
- 制約: Win10 1803 未満では使えない(その場合は NuGet パターンへ)。winsqlite3.dll は Windows 内部用途での非公開 API であるため、OS アップデートでの変更リスクは既知の制約として明記

**(b) NuGet パターン(ADO.NET)**
- `System.Data.SQLite.Core`(PS 5.1 / .NET Framework で動作する ADO.NET プロバイダ)を PackageReference または nuget.exe install で取得し、`System.Data.SQLite.dll` + `SQLite.Interop.dll`(x64/x86)を配布物に同梱
- `System.Data.SQLite.SQLiteConnection` 経由で AccessDb と同じ ADO.NET 使い回し(DataAdapter/DataTable)が可能
- 制約: ネイティブ DLL のビット数一致が必要(x64 ランナーには x64 Interop)。配布 ZIP に同梱するため pack 手順の更新が必要

### 3. DDL 型マッピング(app.json field type → SQLite)

| app.json | Access 現行 | SQLite |
|---|---|---|
| text | VARCHAR(255) | TEXT |
| number | DOUBLE | REAL |
| date | DATETIME | TEXT(ISO8601) |
| bool | YESNO | INTEGER(0/1) |
| lookup | LONG | INTEGER |
| 自動ID | AUTOINCREMENT | INTEGER PRIMARY KEY AUTOINCREMENT |

### 4. 切り替え方式

- app.json に `store: { "backend": "access" | "sqlite" }`(既定 `access`)を想定する。**読み取り元の確定**: 各 App の `apps/<name>/app.json` のトップレベル `store.backend` を読み、複数 App で値が食い違う場合は起動時にエラー(片方を黙って採用することはない)
- **DB パスの分離(確定)**: SQLite バックエンドは accdb とは別のパス(`data\data.db`)を使う。既存の `dev.cmd`/Launcher.cs が渡す `data\data.accdb` を SQLite 接続へそのまま使えないため(accdb は SQLite 形式ではない)。切り替え実装時は DbPath を backend 別に解決する。本変更では `New-SqliteConnection` が非空の既存ファイルに対してマジックヘッダ(`SQLite format 3`)を検査し、SQLite 以外のファイルを渡された場合に明確なエラーで拒否する(誤指定の即時検出。winsqlite3/nuget の両プロバイダ共通・同一メッセージ)。空(0 バイト)の既存ファイルは検査対象外で、新規 DB として受理する(実装に合わせる)
- **日付値の正規化(後続必須要件)**: SQLite の日付は ISO8601 TEXT 保存のため、クエリ結果は文字列で返る。現行 `data.handlers.ps1` の DatePicker は `[datetime]` の場合のみ値を設定するため、エンジンディスパッチ変更ではクエリ結果の日付列を DateTime へ正規化する(でないと編集画面で空表示になり、保存時に null で上書きされ得る)
- **実装の分割(2027-01-01 判明)**: エンジン層(Sync-Workflows/WorkflowRunner/handlers)が `Invoke-Access*`(OleDb 型付きパラメータ)と `BeginTransaction`/`True` リテラル(OleDb 固有)に結合しているため、`store.backend=sqlite` の実切替にはディスパッチ層の抽象化が必要。本変更ではモジュール/テスト/CI/ドキュメントまでを提供し、main.ps1 の接続ファクトリ切替は「エンジンディスパッチ」の別 OpenSpec 変更(後続)で扱う
- 移行方法(accdb → sqlite データ移行)は本変更の範囲外。別課題(データ移行ツール)として切り出す

### 5. テスト(ガイド 5b 節準拠)

- `tests/check-sqlite.ps1`(ヘッドレス): winsqlite3 パターンで ①DB 生成 ②Initialize-SqliteStore の add-only 同期(2 回目実行で無変化)③Merge-SqliteRow の upsert(新規/更新)④クエリ/非クエリ ⑤境界(不正パス・NULL・bool/date 往復)⑥失敗時(壊れた DB パスで非ゼロ終了・部分生成しない)
- NuGet パターン: CI で nuget 取得→check-sqlite-nuget.ps1(同上・Provider=nuget)。**ローカル実行**では `packages/` に対象の管理 DLL が無い場合のみスキップ(成功扱い)する。**CI** ではリストア失敗・管理 DLL 不在・`ALL PASS` 不在のいずれも失敗扱い(スキップで成功にしない)
- `run-headless.ps1` の `$checks` と tests.yml の headless ジョブ一覧に登録(成功メッセージ「ALL PASS」含む)

### 6. ドキュメント

- `docs/tool-construction-guide.md`: SQLite バックエンド節(2 パターンの選択・制約・DDL マッピング)
- `docs/development-roadmap.md`: SQLite 候補を「実装済み(2 パターン)」に更新
- CHANGELOG [Unreleased] に追加

## Capabilities

(skip_specs: true — Platform 内部のデータ層追加であり、プロダクト capability(業務 App の振る舞い)は変更しない。sample app は AccessDb 既定のまま)

## スコープ外(明示)

- AccessDb の削除/移行(既定は access のまま)
- accdb→sqlite のデータ移行ツール(別課題)
- GUI の DB 設定 UI(設定は app.json 手編集)
- winsqlite3 以外のネイティブ SQLite(WinPE 等)