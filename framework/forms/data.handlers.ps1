# data.handlers.ps1 - 汎用テーブル閲覧/編集 (wpf:template:data)
# $Window.Tag.Data = @{ Table; Fields } を WpfBuilder が設定する。CRUDはこのファイルで完結。

function global:Get-DataTableFields([string]$TableName) {
    # $global:Apps からテーブル定義(fields配列)を探す
    foreach ($appName in $global:Apps.Keys) {
        $app = $global:Apps[$appName]
        if ($app.PSObject.Properties['tables'] -and $app.tables) {
            foreach ($prop in $app.tables.PSObject.Properties) {
                if ($prop.Name -eq $TableName) { return @($prop.Value.fields) }
            }
        }
    }
    return @()
}

function global:Get-DataRefresh {
    param($Form, $Controls)
    $table = $Form.Tag.Data.Table
    Write-PsLog "Get-DataRefresh: start table=$table"
    $cn = New-AccessConnection -DbPath $global:DbPath
    try {
        $sql = 'SELECT * FROM {0} ORDER BY Id' -f ('[' + $table + ']')
        $dt = Invoke-AccessQuery -Connection $cn -Sql $sql
    } finally { $cn.Close() }
    $Controls['grdData'].ItemsSource = $dt.DefaultView
    Write-PsLog "Get-DataRefresh: done rows=$($dt.Rows.Count)"
}

function global:OnDataRefresh {
    param($Form, $Controls, $Sender, $EventArgs)
    try { Get-DataRefresh -Form $Form -Controls $Controls }
    catch { [System.Windows.MessageBox]::Show("データ取得エラー:`n$_", "Error") }
}

function global:Get-SelectedDataId {
    param($Controls)
    $sel = $Controls['grdData'].SelectedItem
    if (-not $sel) { return $null }
    return [int]$sel.Row['Id']
}

function global:OnDataClose {
    param($Form, $Controls, $Sender, $EventArgs)
    $Form.Close()
}

# --- 編集ダイアログ (fields から動的生成) ---
function global:New-DataRowDialog {
    param($Owner, [string]$Title, $Fields, $Values, $Connection)
    # $Values: hashtable(既存行) or $null(新規)。戻り値: OKで hashtable、Cancelで $null
    $w = New-Object System.Windows.Window
    $w.Title = $Title
    $w.Width = 420
    $w.SizeToContent = 'Height'
    $w.WindowStartupLocation = 'CenterOwner'
    $w.ResizeMode = 'NoResize'
    $w.FontFamily = New-Object System.Windows.Media.FontFamily('Yu Gothic UI')
    $w.Owner = $Owner

    $outer = New-Object System.Windows.Controls.Grid
    $outer.Margin = New-Object System.Windows.Thickness(16)
    $rd = New-Object System.Windows.Controls.RowDefinition
    $rd.Height = [System.Windows.GridLength]::Auto
    [void]$outer.RowDefinitions.Add($rd)
    $rd2 = New-Object System.Windows.Controls.RowDefinition
    $rd2.Height = [System.Windows.GridLength]::Auto
    [void]$outer.RowDefinitions.Add($rd2)
    $sp = New-Object System.Windows.Controls.StackPanel
    [System.Windows.Controls.Grid]::SetRow($sp, 0)
    [void]$outer.Children.Add($sp)
    $w.Content = $outer

    $ctrlMap = @{}
    foreach ($f in $Fields) {
        $lbl = New-Object System.Windows.Controls.TextBlock
        $lbl.Text = [string]$f.label + $(if ($f.required) { ' *' } else { '' })
        $lbl.Margin = New-Object System.Windows.Thickness(0, 8, 0, 2)
        [void]$sp.Children.Add($lbl)

        $val = $null
        if ($Values -and $Values.PSObject.Properties[$f.name]) { $val = $Values.($f.name) }

        $ctrl = $null
        switch ([string]$f.type) {
            'bool' {
                $ctrl = New-Object System.Windows.Controls.CheckBox
                $ctrl.IsChecked = ($null -ne $val -and $val -ne $false)
            }
            'date' {
                $ctrl = New-Object System.Windows.Controls.DatePicker
                if ($val -is [datetime]) { $ctrl.SelectedDate = $val }
            }
            'lookup' {
                $ctrl = New-Object System.Windows.Controls.ComboBox
                $idMap = [ordered]@{}
                [void]$ctrl.Items.Add('(なし)'); $idMap['(なし)'] = $null
                if ($f.table) {
                    $targetFields = Get-DataTableFields ([string]$f.table)
                    $display = 'Id'
                    foreach ($tf in $targetFields) { if ([string]$tf.type -eq 'text') { $display = [string]$tf.name; break } }
                    try {
                        $items = Get-LookupRows -Connection $Connection -Table ([string]$f.table) -DisplayColumn $display
                        foreach ($it in $items.Rows) {
                            $key = [string]$it[$display]
                            [void]$ctrl.Items.Add($key)
                            $idMap[$key] = [int]$it['Id']
                        }
                    } catch { Write-AppLog -Source 'data-handlers' -Level 'WARN' -Message "lookup load failed ($($f.table)): $_" }
                }
                $ctrl.Tag = $idMap
                if ($null -ne $val) {
                    foreach ($k in $idMap.Keys) { if ($idMap[$k] -eq $val) { $ctrl.SelectedItem = $k; break } }
                } else { $ctrl.SelectedIndex = 0 }
            }
            default {
                $ctrl = New-Object System.Windows.Controls.TextBox
                $ctrl.Text = if ($null -ne $val) { [string]$val } else { '' }
                $ctrl.VerticalContentAlignment = 'Center'
            }
        }
        $ctrl.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
        $ctrlMap[[string]$f.name] = $ctrl
        [void]$sp.Children.Add($ctrl)
    }

    $btnPanel = New-Object System.Windows.Controls.StackPanel
    $btnPanel.Orientation = 'Horizontal'
    $btnPanel.HorizontalAlignment = 'Right'
    $btnPanel.Margin = New-Object System.Windows.Thickness(0, 12, 0, 0)
    [System.Windows.Controls.Grid]::SetRow($btnPanel, 1)
    [void]$outer.Children.Add($btnPanel)

    $btnOk = New-Object System.Windows.Controls.Button
    $btnOk.Content = 'OK'; $btnOk.Width = 90; $btnOk.IsDefault = $true
    $btnCancel = New-Object System.Windows.Controls.Button
    $btnCancel.Content = 'キャンセル'; $btnCancel.Width = 90; $btnCancel.Margin = '8,0,0,0'
    [void]$btnPanel.Children.Add($btnOk); [void]$btnPanel.Children.Add($btnCancel)

    $btnOk.Add_Click({
        $result = [ordered]@{}
        $missing = @()
        foreach ($f in $Fields) {
            $ctrl = $ctrlMap[[string]$f.name]
            $v = $null
            switch ([string]$f.type) {
                'bool'   { $v = [bool]$ctrl.IsChecked }
                'date'   { $v = $ctrl.SelectedDate }
                'lookup' {
                    $sel = [string]$ctrl.SelectedItem
                    $v = if ($ctrl.Tag -is [System.Collections.IDictionary] -and $ctrl.Tag.Contains($sel)) { $ctrl.Tag[$sel] } else { $null }
                }
                default  { $v = $ctrl.Text }
            }
            if ($f.required) {
                $empty = ($null -eq $v) -or ($v -is [string] -and $v.Trim() -eq '')
                if ($empty -and [string]$f.type -ne 'bool') { $missing += [string]$f.label }
            }
            $result[[string]$f.name] = $v
        }
        if ($missing.Count -gt 0) {
            [System.Windows.MessageBox]::Show(("必須: " + ($missing -join ', ')), '入力エラー')
            return
        }
        foreach ($f in $Fields) {
            if ([string]$f.type -eq 'number') {
                $raw = $result[[string]$f.name]
                $num = 0.0
                if ($null -ne $raw -and [string]$raw -ne '') {
                    if (-not [double]::TryParse([string]$raw, [System.Globalization.NumberStyles]::Any, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$num)) {
                        [System.Windows.MessageBox]::Show("$($f.label) は数値で入力してください", '入力エラー')
                        return
                    }
                    $result[[string]$f.name] = $num
                } else { $result[[string]$f.name] = $null }
            }
        }
        $w.Tag = @{ Result = $result }
        $w.DialogResult = $true
        $w.Close()
    })
    $btnCancel.Add_Click({ $w.DialogResult = $false; $w.Close() })

    $w.ShowDialog() | Out-Null
    if ($w.DialogResult -eq $true) { return $w.Tag.Result } else { return $null }
}

function global:OnDataAdd {
    param($Form, $Controls, $Sender, $EventArgs)
    $fields = $Form.Tag.Data.Fields
    $values = New-DataRowDialog -Owner $Form -Title "追加 - $($Form.Tag.Data.Table)" -Fields $fields -Values $null -Connection $global:Cn
    if (-not $values) { return }
    try {
        $names = @($values.Keys)
        $sql = 'INSERT INTO {0} ({1}) VALUES ({2})' -f ('[' + $Form.Tag.Data.Table + ']'),
            (($names | ForEach-Object { "[$_]" }) -join ', '),
            (($names | ForEach-Object { '?' }) -join ', ')
        [void](Invoke-AccessNonQuery -Connection $global:Cn -Sql $sql -Parameters $values)
        Get-DataRefresh -Form $Form -Controls $Controls
        Write-AppLog -Source 'data' -Level 'INFO' -Message "insert into $($Form.Tag.Data.Table)"
    } catch {
        [System.Windows.MessageBox]::Show("保存エラー:`n$_", 'Error')
    }
}

function global:OnDataEdit {
    param($Form, $Controls, $Sender, $EventArgs)
    $id = Get-SelectedDataId $Controls
    if ($null -eq $id) { [System.Windows.MessageBox]::Show('編集する行を選択してください', 'Info'); return }
    $table = $Form.Tag.Data.Table
    $fields = $Form.Tag.Data.Fields
    $cn = New-AccessConnection -DbPath $global:DbPath
    try {
        $dt = Invoke-AccessQuery -Connection $cn -Sql "SELECT * FROM [$table] WHERE Id = ?" -Parameters @($id)
    } finally { $cn.Close() }
    if ($dt.Rows.Count -eq 0) { return }
    $row = $dt.Rows[0]
    $values = [ordered]@{}
    foreach ($f in $fields) { $values[[string]$f.name] = if ($row[$f.name] -is [DBNull]) { $null } else { $row[$f.name] } }
    $updated = New-DataRowDialog -Owner $Form -Title "編集 - $table (Id=$id)" -Fields $fields -Values $values -Connection $global:Cn
    if (-not $updated) { return }
    try {
        $names = @($updated.Keys)
        $sql = 'UPDATE {0} SET {1} WHERE Id = ?' -f ("[$table]"),
            (($names | ForEach-Object { "[$_] = ?" }) -join ', ')
        $plist = @(); foreach ($n in $names) { $plist += $updated[$n] }; $plist += $id
        [void](Invoke-AccessNonQuery -Connection $global:Cn -Sql $sql -Parameters $plist)
        Get-DataRefresh -Form $Form -Controls $Controls
        Write-AppLog -Source 'data' -Level 'INFO' -Message "update $table Id=$id"
    } catch {
        [System.Windows.MessageBox]::Show("保存エラー:`n$_", 'Error')
    }
}

function global:OnDataDelete {
    param($Form, $Controls, $Sender, $EventArgs)
    $id = Get-SelectedDataId $Controls
    if ($null -eq $id) { [System.Windows.MessageBox]::Show('削除する行を選択してください', 'Info'); return }
    $table = $Form.Tag.Data.Table
    if ([System.Windows.MessageBox]::Show("Id=$id の行を削除しますか？", '確認', 'YesNo', 'Warning') -ne 'Yes') { return }
    try {
        [void](Invoke-AccessNonQuery -Connection $global:Cn -Sql "DELETE FROM [$table] WHERE Id = ?" -Parameters @($id))
        Get-DataRefresh -Form $Form -Controls $Controls
        Write-AppLog -Source 'data' -Level 'INFO' -Message "delete from $table Id=$id"
    } catch {
        [System.Windows.MessageBox]::Show("削除エラー:`n$_", 'Error')
    }
}
