-- select_active_steps.sql
--
-- 引数: ? = WorkflowId
-- 戻り値: 今日有効なステップを StepOrder 順で返す
--
-- 想定テーブル: M_WorkflowStep
--   WorkflowId TEXT, StepOrder INTEGER, ActionName TEXT, Parameters MEMO,
--   ValidFrom DATETIME, ValidTo DATETIME, IsActive YESNO, Note MEMO
--
-- Access SQL 版。SQLite に移行する際は Date() を date('now') に置換すること。
--
-- 推奨: Access に論理クエリ Q_ActiveSteps を作っておくと、
-- WHERE 条件をクエリ側で持てる。

SELECT
    [WorkflowId],
    [StepOrder],
    [ActionName],
    [Parameters],
    [Note]
FROM [M_WorkflowStep]
WHERE [WorkflowId] = ?
  AND [IsActive] = True
  AND ([ValidFrom] IS NULL OR [ValidFrom] <= Date())
  AND ([ValidTo]   IS NULL OR [ValidTo]   >= Date())
ORDER BY [StepOrder];
