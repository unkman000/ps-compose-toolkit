# ps-compose-toolkit

PowerShell + WPF + JSON + Access(accdb) を基盤に、Windows 業務ツールを構築するための **Platform 共通部品群**。
位置づけは **ローカル稼働のローコード RAD(社内業務ツール基盤)**。
業務の流れは **取込(Import)→ 加工(Transfer) → 出力(Export)**。
Access/VBA 等の既存資産は参照元の一つであり、置き換え・移行そのものが目的ではない(現行方針は [docs/development-roadmap.md](./docs/development-roadmap.md) を参照)。

設計思想・アーキテクチャ判断の詳細は [VISION.md](./VISION.md) を参照。
変更履歴は [CHANGELOG.md](./CHANGELOG.md) を参照。
当面の開発順序は [docs/development-roadmap.md](./docs/development-roadmap.md) を参照。
sample App の構築・実行手順は [docs/tool-construction-guide.md](./docs/tool-construction-guide.md) を参照。

## v0.0.8 で入ったもの

- **ETL基盤**: `FileIo.psm1`(`Get-FileRows`/`Save-FileRows` — CSV[UTF-8/Shift_JIS]とExcel xlsx の取込・出力)
- **`AccessDb.psm1` 拡張**: `Initialize-Store`(accdb自動生成+スキーマ同期[追加のみ])/ `Merge-Row`(upsert)/ プロバイダフォールバック(16.0→12.0)
- **`Logger.psm1`**: `Write-AppLog`(T_Log へ記録、ログ画面で閲覧可。DB無効時は logs/ へ)
- **`AppLoader.psm1`**: `apps/<名前>/` を置くだけでメニューに載る(動的読込)
- **データ閲覧/編集画面**: テーブル選択→[開く]→一覧(DataGrid)+追加/編集/削除(必須・数値検証・lookup対応)
- メイン画面: ジョブ選択+実行ボタン
- `tests/`: セルフチェック集(check-access / check-fileio / check-logger / check-apps / check-gui / check-parse / check-workflow)

### ジョブ実行の経路 (v0.0.9)

`app.json` の `jobs[]` は 2 つの実行手段を持ち、優先順位は次のとおり:

1. `workflowId` がある → `M_Workflow` / `M_WorkflowStep` マスタ経由で `Invoke-Workflow` (Action を順次実行)
2. なければ `script` を直接実行 (単独実行用スクリプト)
3. どちらもなければ、ジョブ一覧に載せず警告

Workflow 定義は `app.json` の `workflows` セクションが唯一の正で、起動時に `M_Workflow` / `M_WorkflowStep` へ同期される (Phase 1 は差分保護なし。DB の手動編集は次回起動時に上書きされる)。

## ジョブの書き方 (Import → Transfer → Export)

```powershell
# apps/<名前>/scripts/<ジョブ名>.ps1
$rows = Get-FileRows "data\in\input.csv"     # Import (CSV/Excel)
#   ... Transfer: 加工・検証(エラー行は Write-AppLog して skip) ...
Merge-Row -Table '<table>' -KeyField '<key>' -Row $row   # DB格納(upsert)
Save-FileRows "data\out\result.csv" $out     # Export
```

`app.json` の `jobs` に登録するとメイン画面の実行ボタンから呼べます。

## ワークスペース運用

新しい zip を上書き展開したあと:

```cmd
powershell -ExecutionPolicy Bypass -File apply.ps1
```

孤児ファイルが `.backup\` に隔離されます。
- `apply.ps1 -DryRun` ... 何も変更せず report のみ
- `apply.ps1 -Force`  ... 確認なしで実行

## 開発フロー

| やりたいこと | コマンド |
|---|---|
| 開発 (即起動) | `dev.cmd` |
| 配布物作成 | `pack.cmd` |
| 中間ファイル削除 | `clean.cmd` |
| 孤児ファイル隔離 | `apply.ps1` |

`dev.cmd` は `powershell.exe -STA -File framework\scripts\main.ps1` を直接叩くだけ。
**Launcher.exe ビルド不要、サイクル1秒**。

`pack.cmd` だけが MSBuild を起動して `dist\MyApp_X.Y.Z.zip` を生成します。
（X.Y.Z は `MyApp.csproj` の `<AppVersion>` から自動取得）

## Hermes team workflow（AIエージェント用）

AIエージェントに開発させる場合は `AGENTS.md` と `docs/patterns.md` を参照。固定: Hermes kanban/役割/安全原則。可変: タスク単位/レビュー/マージのゲート/CI/モデル/評価記録/統合cleanup。

- タスク: Hermes kanban `<KANBAN_PROJECT>` / `<KANBAN_BOARD>`（TODO）
- テスト: `<TEST_COMMAND>`（TODO: 既存の `tests/check-*.ps1`/開発フローに合わせる）
- タスク単位: `<TASK_UNIT_POLICY>`（例: 1課題=1ブランチ=1PR）
- レビュー: `<REVIEW_POLICY>`（例: 独立レビュー/現在のhead）
- 記録: `results/_template.json` をコピーして使用
- issue: `.github/ISSUE_TEMPLATE/change.yml`
- PR: `.github/pull_request_template.md`

## フォルダ構成 (v0.0.7 構造)

```
[Git管理 / マニフェスト管理]
ps-compose-toolkit/
├─ framework/                    ← フレームワーク層
│   ├─ launcher/
│   │   ├─ src/Launcher.cs       ← 配布時の実行エントリ ソース
│   │   └─ bin/Launcher.exe      ← ビルド成果物
│   ├─ scripts/
│   │   ├─ main.ps1              ← エントリ
│   │   └─ modules/              ← PowerShell モジュール (.psm1)
│   ├─ forms/                    ← UI 定義 (JSON + ハンドラ)
│   ├─ sql/                      ← SQL
│   └─ config/                   ← 共通設定
│
├─ apps/                         ← 業務アプリ層
│   └─ sample/                   ← サンプル業務 (app.json 定義 + Action スクリプト)
│
├─ data/                         ← ランタイムデータ
│   ├─ data.accdb                ← 実 DB (Git 管理外)
│   └─ README.txt
│
├─ MyApp.csproj
├─ dev.cmd / pack.cmd / clean.cmd
├─ apply.ps1                     ← ワークスペース同期
├─ migrate-to-0.0.7.ps1          ← 一度だけ実行する構造移行スクリプト
├─ MANIFEST.json                 ← 期待ファイル一覧
├─ CHANGELOG.md                  ← 変更履歴
├─ VISION.md                     ← 設計思想・判断ログ
├─ .gitignore .gitattributes
└─ README.md

[管理対象外 (apply.ps1 が触らない)]
├─ data/*.accdb                  ← 実DB
├─ bin/ obj/                     ← MSBuild 中間
├─ dist/                         ← 配布物
├─ .backup/                      ← apply.ps1 の退避先
├─ .git/                         ← Git
└─ *.log                         ← ログ
```

## エンドユーザー向け配布物

1. `MyApp_X.Y.Z.zip` を解凍
2. `data\` に `data.accdb` を配置
3. `Launcher.exe` をダブルクリック

## 新環境（fresh）への導入手順

配布 ZIP を新規環境に展開して使う場合:

1. **解凍**: `MyApp_X.Y.Z.zip` を導入先フォルダに展開
2. **孤児ファイルの確認**: 展開先フォルダで以下を実行し、`[DRY RUN]` / `Orphans: 0` になることを確認する
   ```powershell
   powershell -ExecutionPolicy Bypass -File apply.ps1 -DryRun
   ```
   （Orphan が見つかった場合は確認あり（`apply.ps1`）または `-Force` で `.backup\` に隔離できます。`-DryRun` は変更を行いません）
3. **起動**:
   - **推奨**: `Launcher.exe` をダブルクリック(「main.ps1 not found」エラーが出る場合は古いビルドの ZIP の可能性 → 代替コマンドを使用)
   - **代替**: 展開先フォルダで powershell を直接起動
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -STA -File framework\scripts\main.ps1 -DbPath ".\data\data.accdb" -SqlDir ".\framework\sql" -FormsDir ".\framework\forms" -ConfigPath ".\framework\config\app.config.json" -BaseDir "." -AppsDir ".\apps"
     ```

   ※ `data\data.accdb` は同梱されていないため、必要に応じて手元の実DBを配置してください（新規環境では同梱の `data\README.txt` に従います）。

## バージョン更新

`MyApp.csproj` の `<AppVersion>` を編集 -> 次回 `pack.cmd` で
`dist\MyApp_X.Y.Z.zip` が出力されます。

```xml
<AppVersion>0.0.8</AppVersion>
```

## v0.0.7 への移行手順

旧構造 (v1.0.x) からの初回移行:

```cmd
:: 1. 旧 zip を展開した状態のフォルダで:
powershell -ExecutionPolicy Bypass -File migrate-to-0.0.7.ps1

:: 2. 孤児ファイル隔離:
powershell -ExecutionPolicy Bypass -File apply.ps1

:: 3. Launcher.exe を新構造でビルド:
pack.cmd

:: 4. 動作確認:
dev.cmd
```
