<!-- ps-compose-toolkit の既存PR（#6/#13/#14 など）の形に合わせています。該当しない節は削除し、チェックは外してください。 -->

## 概要

- 目的:
- 関連: Issue # / PR #（`.github/ISSUE_TEMPLATE/change.yml` で作成した場合はそのIssue）
- 変更の種類: 機能 / バグ / テスト / 配布・版数 / 設計・順序 / 手順 / ドキュメント

## 変更内容と理由

| ファイル/範囲 | 変更と理由 |
|---|---|
|  |  |

（文書のみの変更なら「文書のみ（コード変更なし）」と明記）

## テスト内容と結果

| テスト | 結果 | 検証内容 |
|---|---|---|
| `tests/check-*.ps1` | ALL OK / ALL PASS / ALL CLEAN |  |

実行: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\check-<name>.ps1`

GUI や実 DB を使った場合はその旨と環境を書く。未実行なら理由を書く。

## ユーザー指定の確認項目（あれば）

- [ ]

## ドキュメント更新（AGENTS.md の表に沿って）

- [ ] README（使い方・構成・バージョン）
- [ ] CHANGELOG.md の `[Unreleased]` に Added / Changed / Fixed
- [ ] VISION / docs/development-roadmap.md（設計・開発順序の変更時）
- [ ] docs/tool-construction-guide.md（構築手順の変更時）
- [ ] 更新なし（理由: ）

## レビュー/監査

- Reviewed head: `<sha>`
- Independent review/audit: <task/link>; verdict/blocking: <...>
- headが変わった場合: 再レビュー/waiver の説明: <...>

## 部品PR/統合（該当する場合）

- 部品PR/状態/レビューhead/テスト/docs:
- 統合チェック: 未レビューコードなし、docs counts、cleanup

## 未解決事項・既知の制約

## 新たに必要と判明した設計判断（次の論点候補）

## レビュー指摘への対応（該当する場合）

- 指摘:
- 対応:
- 検証:
- 関連: #
- 最終判断: @owner

## 参加者情報（エージェント/外部が書く PR の場合のみ）

- 参加者名／エージェント名:
- 区分:
- 使用モデル:
- 実行環境／ツール:
- 立場・役割:

## チェックリスト

- [ ] 既存/追加テストが通る。テスト削除/弱体化なし。
- [ ] docs/README/CHANGELOGの記述が実際と一致。
- [ ] 現在のheadで独立レビュー/監査済み。blocking解消。
- [ ] 部品PRの状態（merge/close/supersede）を明示。
- [ ] main同期、worktree/PR/ブランチ/tempのcleanup、ROADMAP/boardのdone、結果記録。
- [ ] 秘密情報/実データ/不要な実データなし。