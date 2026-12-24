# dump latest T_Log rows
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$c = New-Object System.Data.OleDb.OleDbConnection 'Provider=Microsoft.ACE.OLEDB.16.0;Data Source=W:\study\sandbox\powershell\ite\data\data.accdb'
$c.Open()
$cmd = $c.CreateCommand()
$cmd.CommandText = 'SELECT [Timestamp], [Level], [Source], [Message] FROM [T_Log] ORDER BY [Timestamp] DESC'
$da = New-Object System.Data.OleDb.OleDbDataAdapter $cmd
$dt = New-Object System.Data.DataTable
[void]$da.Fill($dt)
$n = 0
foreach ($r in $dt.Rows) {
    "{0} [{1}] {2}: {3}" -f $r['Timestamp'], $r['Level'], $r['Source'], $r['Message']
    $n++
    if ($n -ge 8) { break }
}
if ($n -eq 0) { '(no rows)' }
$c.Close()
