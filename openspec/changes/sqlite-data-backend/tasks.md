# Tasks

- [ ] 1.1 `framework/scripts/modules/SqliteDb.psm1` を実装(winsqlite3 P/Invoke ラッパー + New-SqliteConnection/Invoke-SqliteQuery/Invoke-SqliteNonQuery/Initialize-SqliteStore/Merge-SqliteRow/Get-SqliteLookupRows)
- [ ] 1.2 NuGet パターン(System.Data.SQLite.Core)の Provider 分岐と DLL 配置手順
- [ ] 1.3 `tests/check-sqlite.ps1`(winsqlite3: 生成/add-only 同期/upsert/クエリ/境界/失敗時)を実装し run-headless.ps1 と tests.yml の headless 一覧に登録
- [ ] 1.4 NuGet パターンのチェック(check-sqlite-nuget.ps1)を CI に追加(ネイティブ DLL 不在時はスキップ)
- [ ] 1.5 app.json `store.backend` 設定と main.ps1 の接続ファクトリ切替(既定 access 維持)
- [ ] 1.6 docs(tool-construction-guide 節・roadmap 更新・CHANGELOG)
- [ ] 1.7 全ヘッドレスチェック + check-sqlite 実走行で PASS 確認