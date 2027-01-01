# Proposal: 7c Application の詳細なテスト設計指針

`docs/tool-construction-guide.md` に「5b. テスト設計指針」を追加:
- テストの単位(部品 1 個 = 1 check-*.ps1、Application 固有は Action ごと)
- ヘッドレス(UI なし)と UI 必要(check-gui* 系)の分離と CI 配置
- 契約の束縛(check-contracts)と境界/異常系の観点
- 安全設計(一時ファイル・マーカー・強制終了しない)の原則

コード変更なし。ドキュメントのみ。
