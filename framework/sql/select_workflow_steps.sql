-- select_workflow_steps.sql
-- WorkflowRunner が使用。マスタ駆動: 今日有効なステップを StepOrder 順に返す
SELECT [StepOrder], [ActionName], [Parameters], [Note]
FROM   [M_WorkflowStep]
WHERE  [WorkflowId] = ?
  AND  [IsActive] = True
  AND  ([ValidFrom] IS NULL OR [ValidFrom] <= Date())
  AND  ([ValidTo]   IS NULL OR [ValidTo]   >= Date())
ORDER  BY [StepOrder];
