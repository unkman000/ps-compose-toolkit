-- select_log.sql
SELECT [Timestamp], [Level], [Source], [Message]
FROM   [T_Log]
WHERE  ([Message] LIKE ?) AND (? = 'ALL' OR [Level] = ?)
ORDER BY [Timestamp] DESC;
