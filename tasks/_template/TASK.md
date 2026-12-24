# TASK-<ID>: <title>

- Status: planned
- Assignee/owner: <name>
- Hermes kanban project/board: `<KANBAN_PROJECT>` / `<KANBAN_BOARD>`
- Goal: <何を達成するか>
- Scope: <含めるもの>
- Non-goals: <含めないもの/別課題>
- Acceptance: `ACCEPTANCE.md` を参照
- Design decisions: <設計判断と理由>
- Tests/commands: `<TEST_COMMAND>` / 追加テスト
- Security/data/perf/rollback: <影響と対策>
- Independent review/audit: <別タスク/モデル>
- Model/role: <IMPLEMENTER_MODEL> / fallback <FALLBACK_MODEL>
- Completion (project policy): `<DOD>` / `<REVIEW_POLICY>` / `<POST_MERGE_POLICY>` に合わせる。例: 独立レビュー（現在のhead）+ マージ + cleanup + 結果記録

## 完了条件

- [ ] ACCEPTANCE.md の条件を満たす
- [ ] 既存テスト/追加テストが通る
- [ ] レビュー/監査が現在のheadで完了し、blocking解消
- [ ] docs/READMEの件数/記述が実際と一致
- [ ] PRマージ/main更新/cleanup/結果記録