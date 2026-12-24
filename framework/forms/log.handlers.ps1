function global:OnLogRefresh {
    param($Form, $Controls, $Sender, $EventArgs)
    try {
        $filter = ''
        if ($Controls.ContainsKey('txtFilter')) { $filter = [string]$Controls['txtFilter'].Text }
        $level = 'ALL'
        if ($Controls.ContainsKey('cmbLevel') -and $Controls['cmbLevel'].SelectedItem) { $level = [string]$Controls['cmbLevel'].SelectedItem }

        $dt = $null
        try {
            $cn = New-AccessConnection -DbPath $global:DbPath
            try {
                $sql = Get-SqlText -SqlDir $global:SqlDir -Name 'select_log'
                $params = @("%$filter%", $level, $level)
                $dt = Invoke-AccessQuery -Connection $cn -Sql $sql -Parameters $params
            } finally { $cn.Close() }
        } catch {
            $dt = New-DummyLogTable -Filter $filter -Level $level
        }
        $Controls['grdLog'].ItemsSource = $dt.DefaultView
    } catch {
        [System.Windows.MessageBox]::Show("ログ取得エラー:`n$_", "Error")
    }
}

function global:OnLogExport {
    param($Form, $Controls, $Sender, $EventArgs)
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Filter = "CSV|*.csv"
    $dlg.FileName = "log_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    if ($dlg.ShowDialog() -ne $true) { return }
    $view = $Controls['grdLog'].ItemsSource
    if (-not $view) { return }
    $dt = $view.Table
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine(($dt.Columns | ForEach-Object { $_.ColumnName }) -join ',')
    foreach ($row in $dt.Rows) {
        $line = @()
        foreach ($col in $dt.Columns) {
            $v = [string]$row[$col.ColumnName]
            if ($v.Contains(',') -or $v.Contains('"')) { $v = '"' + $v.Replace('"','""') + '"' }
            $line += $v
        }
        [void]$sb.AppendLine($line -join ',')
    }
    [System.IO.File]::WriteAllText($dlg.FileName, $sb.ToString(), [System.Text.Encoding]::UTF8)
    [System.Windows.MessageBox]::Show("エクスポート完了:`n$($dlg.FileName)", "Export")
}

function global:New-DummyLogTable {
    param([string]$Filter, [string]$Level)
    $dt = New-Object System.Data.DataTable
    [void]$dt.Columns.Add('Timestamp', [datetime])
    [void]$dt.Columns.Add('Level',     [string])
    [void]$dt.Columns.Add('Source',    [string])
    [void]$dt.Columns.Add('Message',   [string])
    $levels = @('DEBUG','INFO','WARN','ERROR'); $sources = @('Main','DB','UI','Net')
    for ($i = 0; $i -lt 30; $i++) {
        $lv = $levels[$i % 4]
        if ($Level -ne 'ALL' -and $Level -ne $lv) { continue }
        $msg = "Sample message #$i (filter='$Filter')"
        if ($Filter -and -not $msg.Contains($Filter)) { continue }
        $row = $dt.NewRow()
        $row['Timestamp'] = (Get-Date).AddMinutes(-$i)
        $row['Level']     = $lv
        $row['Source']    = $sources[$i % 4]
        $row['Message']   = $msg
        $dt.Rows.Add($row)
    }
    return ,$dt
}
