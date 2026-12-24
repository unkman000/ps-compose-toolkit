# TASK-<ID> Acceptance

- Given/When/Then または測定可能な条件:
  1. <条件>
  2. <条件>
- Required tests/commands:
  - `<TEST_COMMAND>`
  - 追加: <...>
- Edge cases/failure modes:
  - <...>
- Docs/README/CI:
  - <更新するファイル/件数/CI>
- Security/data loss/rollback:
  - <...>
- Performance (if in scope):
  - <測定条件/目標/未計測なら明記>
- Review gate (project policy): `<REVIEW_GATE_POLICY>` / `<REVIEW_POLICY>`。例: 独立レビュー/監査は現在のPR headで。blocking/non-blockingを明示。head変更時は再レビュー/waiver。
- Cleanup/merge (project policy): `<POST_MERGE_POLICY>` / `<NEXT_TASK_POLICY>`。例: main同期、PR/ブランチ/worktree/tempのcleanup、ROADMAP/boardのdone、結果記録。
- Out of scope:
  - <...>