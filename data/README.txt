ここに data.accdb を配置してください。

CREATE TABLE T_Log (
    LogId      AUTOINCREMENT PRIMARY KEY,
    Timestamp  DATETIME,
    Level      TEXT(10),
    Source     TEXT(50),
    Message    MEMO
);

T_Log が無い、または接続失敗時はダミーデータで動作します。
data/in/customers.csv はサンプルなので公開版には含めていない。自分で用意して配置して使う。
