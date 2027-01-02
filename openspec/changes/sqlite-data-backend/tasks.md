# Tasks

- [x] 1.1 `framework/scripts/modules/SqliteDb.psm1` を実装(winsqlite3 P/Invoke ラッパー + New-SqliteConnection/Invoke-SqliteQuery/Invoke-SqliteNonQuery/Initialize-SqliteStore/Merge-SqliteRow/Get-SqliteLookupRows)
- [x] 1.2 NuGet パターン(System.Data.SQLite.Core)の Provider 分岐と DLL 配置手順(packages/ 探索 + Interop 自動配置)
- [x] 1.3 `tests/check-sqlite.ps1`(winsqlite3: 生成/add-only 同期/upsert/クエリ/境界/失敗時)を実装し run-headless.ps1 と tests.yml の headless 一覧に登録
- [x] 1.4 NuGet パターンのチェック(check-sqlite-nuget.ps1)を CI に追加(ローカルは管理 DLL 不在時のみスキップ、CI はリストア失敗/DLL 不在/ALL PASS 不在を失敗扱い)
- [ ] 1.5 app.json `store.backend` 設定と main.ps1 の接続ファクトリ切替 — **後続変更へ分割(2027-01-01)**: エンジン層(Sync-Workflows/WorkflowRunner/handlers)が `Invoke-Access*`(OleDb 型付き)と `BeginTransaction`/`True` リテラル(OleDb 固有)に結合しており、実切替にはディスパッチ層の抽象化が必要。本変更ではモジュール/テスト/CI/ドキュメントまでを提供し、切替は「エンジンディスパッチ」の別 OpenSpec 変更で扱う
- [x] 1.6 docs(tool-construction-guide 節・roadmap 更新・CHANGELOG)
- [x] 1.7 全ヘッドレスチェック + check-sqlite 実走行で PASS 確認