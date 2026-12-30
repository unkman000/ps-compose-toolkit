# Tasks

> 注: 実装は PR #64 で先行完了済み。本 tasks.md は遡及記録(全項目チェック済み)。

## 1. AGENTS.md へ具体値を反映

- [x] 1.1 `<KANBAN_BOARD>` → ボード `ps-compose-toolkit`(§2)
- [x] 1.2 `<TEST_COMMAND>` → `tests/run-headless.ps1`(CLI 一括)+ CI `.github/workflows/tests.yml`(§0)
- [x] 1.3 `<TASK_UNIT_POLICY>` → 1課題=1ブランチ=1PR(§1 および §2 の2箇所)
- [x] 1.4 `<REVIEW_GATE_POLICY>` → CodeRabbit レビュー+オーナー最終ゲート(§2)

## 2. README エージェント節の縮約

- [x] 2.1 具体値4行(ボード/テスト/タスク単位/レビュー)を削除
- [x] 2.2 「具体方針は AGENTS.md 側に記載」へ置換 + テンプレート3行を compact 1行に維持

## 3. 検証

- [x] 3.1 埋めた4プレースホルダの残存ゼロを確認
- [x] 3.2 README の具体値行削除 + テンプレート3行維持を確認
- [x] 3.3 docs-only・コード影響なしを確認
