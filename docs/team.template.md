# チーム編成テンプレート

このファイルは**配布用のテンプレート**です。実際のチーム編成は環境・メンバー固有のためリポジトリには含めません。

- `team.template.md` を `team.md` としてリポジトリルートにコピーして、自分の環境に合わせて記入してください
- `team.md` は `.gitignore` 済みのため、**push されません**(AGENTS.md はこのファイルを参照します)
- モデル/無料枠は変わるため、`last verified` を更新して運用してください

---

## チーム編成(コピー後に記入)

last verified: YYYY-MM-DD

| 役割 | モデル | フォールバック | 備考 |
|---|---|---|---|
| デリゲーター/オーケストレーター | (例: 人間 + Hermes Agent) | - | 割当/確認/マージ。ソース/テストの直接編集はしない |
| 実装 | `<model>` | `<fallback>` | 1課題。コード/テスト/AC |
| 独立レビュー | `<model>`(実装と別モデルを優先) | `<fallback>` | テスト再実行・diff scope・docs・security・edge cases を確認。blocking/non-blocking を明示 |
| 監査 | `<model>`(必要時) | `<fallback>` | security/data/rollback |

## 運用メモ(任意)

- kanban ボード/プロジェクトの設定(環境固有ならここに書く)
- トークンやエンドポイントなど秘密情報は**書かない**(このファイルは共有画面に出る前提)
