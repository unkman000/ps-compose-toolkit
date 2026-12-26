# 例/ナンパパターン（ルールではない）

このファイルは、プロジェクトごとに変わる開発手法の「例」です。AGENTS.md の固定部分（Hermes kanban、役割、安全原則）とは別に、`<...>` のプロジェクトポリシーに合わせて選ぶためのパターン集です。ここに書かれたものがそのまま必須ではありません。

## 1. タスク単位/ブランチ/PR

- 例: 1課題 = 1ブランチ = 1PR。ブランチ `task/<ID>-<short-name>`。PRは1課題の差分に絞る。
- 変わる例: 複数タスクを1ブランチにまとめる、stacked PR、1PRで複数関連課題を扱う。
- 使う場合: `<TASK_UNIT_POLICY>`。既存の無関係な変更を消さない/範囲外は別課題は共通。

## 2. レビュー/マージのゲート

- 例: PR作成 → 独立レビュー/監査 → 指摘修正 → テスト再実行 → 新しいheadで再レビュー → マージ。
- 例: レビューは現在のheadに紐づける。headが変わったら再レビューか明示的な waiver。blocking/non-blockingをPRに残す。
- 変わる例: 人間レビューのみ、CIゲートのみ、別タスクの監査、承認方式（APPROVED/コメント）。
- 使う場合: `<REVIEW_GATE_POLICY>` / `<REVIEW_POLICY>` / `<NEXT_TASK_POLICY>`。

## 3. 部品PRと統合PR

- 例: 部品PRをレビュー/マージ/クローズ/supersedeで明示し、統合PRに「部品PR/状態/レビューhead/テスト/docs」の対応表を置く。統合PRは最終ゲートで、未レビューのコードを混ぜない。
- 変わる例: 単一PRで全部、release train、複数PRをまとめてレビュー。
- 使う場合: `<INTEGRATION_POLICY>`。

## 4. テスト/CI/品質基準

- 例: 既存/追加テストを全部実行。テスト削除/弱体化なし。lint/format/docs consistency。未実行なら理由/未検証範囲を明記。
- 例: 境界値/異常系/失敗時の副作用、security/data loss/rollback、必要なら性能測定。
- 変わる例: プラットフォーム、ベンチ、mutation/coverage、セキュリティスキャン。
- 使う場合: `<PROJECT_QUALITY_BAR>` / `<TEST_COMMAND>` / CI。

## 5. 評価記録

- 例: 課題ID、ブランチ、PR、レビューhead、参加モデル/役割、開始/終了、待ち時間と推論時間、試行/再試行、エラー、フォールバック、テスト結果、レビュー指摘/重要度/修正、最終判定。
- 例: 待ち時間と推論時間を区別。単発時間/1回の実行でモデルの優劣を断定しない。モデル/プロバイダー/無料枠は last verified。
- 変わる例: 記録ツール/JSON/Markdown、コスト/トークン、ベンチ条件。
- 使う場合: `<EVALUATION_SCHEMA>` / `results/_template.json`。

## 6. マージ後/次の課題

- 例: main同期、PR/ブランチ/worktree/tempのcleanup、ROADMAP/boardのdone、結果記録、最終テスト/CI。次の課題はマージ後（プロジェクトポリシー次第）。
- 変わる例: マージ方式（merge/squash/rebase）、後始末の範囲、次に進む条件。
- 使う場合: `<POST_MERGE_POLICY>` / `<NEXT_TASK_POLICY>`。

## 7. モデル/プロバイダーの選び方

- 例: 役割（デリゲーター/実装/独立レビュー/監査）ごとにモデル/プロバイダー/fallbackを決める。実装とレビューは可能な限り別モデル。同じモデルなら理由と追加の独立確認。
- 例: モデル/プロバイダー/無料枠は変わるので last verified。単発で優劣を断定しない。
- 変わる例: プロバイダー/API/ローカル/外部、fallback、並列/1ワーカー。
- 使う場合: `<TEAM_COMPOSITION>` / `<FALLBACK_MODEL>`。役割は固定、モデルは可変。