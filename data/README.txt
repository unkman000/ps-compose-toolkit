ここに data.accdb を配置してください(手動配置は不要。起動時に Initialize-Store が data/data.accdb を自動生成し、app.json のテーブル定義と同期します)。

T_Log の基本DDL(framework/scripts/modules/AccessDb.psm1 の基本定義と一致):
    [Timestamp] DATETIME
    [Level]     VARCHAR(20)
    [Source]    VARCHAR(100)
    [Message]   LONGTEXT
(以前の記載にあった LogId AUTOINCREMENT 列は実装に存在しません。R1 検証 2026-12-25 で確認)

T_Log が無い、または接続失敗時はダミーデータで動作します。
data/in/customers.csv はサンプルなので公開版には含めていない。自分で用意して配置して使う(内容は docs/tool-construction-guide.md の「4. ジョブの実行」を参照)。
