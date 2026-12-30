# Proposal: README エージェント節の縮約(具体値を AGENTS.md へ反映)

> 注: 本提案は PR #64 で実装済みの変更について、AGENTS.md セクション 1.5(スコープ管理・証跡)の要件を満たすための**遡及記録**である。実装は先行し、本提案は承認済み spec の証跡として後追いで作成する。

## Why

README の「Hermes team workflow(AIエージェント用)」節に具体値(ボード/テスト/タスク単位/レビューゲート)が直接埋め込まれており、AI開発方針の単一情報源である AGENTS.md と並走して同一方針の二重管理点になっていた。両者の乖離リスクがあるほか、AGENTS.md 側は `<KANBAN_BOARD>` 等のプレースホルダが未充填で、具体値が README 側にしか存在しない状態だった。

## What Changes

- README 節の具体値4行を AGENTS.md の対応プレースホルダへ反映する:
  - `<KANBAN_BOARD>` → ボード `ps-compose-toolkit`
  - `<TEST_COMMAND>` → `tests/run-headless.ps1`(CLI 一括)+ CI `.github/workflows/tests.yml`
  - `<TASK_UNIT_POLICY>`(§1 および §2 の2箇所)→ 1課題=1ブランチ=1PR(ブランチ `task/<ID>-<short-name>`)
  - `<REVIEW_GATE_POLICY>` → CodeRabbit レビュー+オーナー最終ゲート(**最終 head のレビュー本文確認後にマージ**)
- README 節を縮約する: 具体値4行を削除し「具体方針は AGENTS.md 側に記載」へ置換。テンプレート3行(`results/_template.json` / ISSUE_TEMPLATE / PR template)は compact 1行として維持(情報を落とさず)。
- コード・テスト・配布物・既存 spec は変更しない(docs-only)。

## Capabilities

### New Capabilities

(なし — 仕様レベルの動作変更は発生しないため、本変更は `skip_specs: true` を宣言する)

### Modified Capabilities

(なし)

## Impact

- `AGENTS.md`(プレースホルダ反映、5箇所)
- `README.md`(エージェント節の縮約)
- 配布物・API・依存関係への影響はゼロ。プロセスとドキュメントのみ。
- 残置(意図的): `<DELEGATOR_EDIT_POLICY>` / `<REVIEW_POLICY>` / `<INTEGRATION_POLICY>` / `<POST_MERGE_POLICY>` / `<EVALUATION_SCHEMA>` / `<DOD>` / `<PROJECT_QUALITY_BAR>` 等は「プロジェクトごとに決める」スロットとして未充填のまま(本次の具体値4つとは別軸)。
