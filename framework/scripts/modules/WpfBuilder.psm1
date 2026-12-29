# WpfBuilder.psm1 - JSON駆動 WPF オブジェクトツリービルダー

function ConvertTo-GridLength {
    param([string]$Spec)
    if ([string]::IsNullOrWhiteSpace($Spec)) { return [System.Windows.GridLength]::Auto }
    if ($Spec -eq 'Auto') { return [System.Windows.GridLength]::Auto }
    if ($Spec -eq '*')    { return New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star) }
    if ($Spec -match '^(\d+(\.\d+)?)\*$') {
        return New-Object System.Windows.GridLength([double]$Matches[1], [System.Windows.GridUnitType]::Star)
    }
    return New-Object System.Windows.GridLength([double]$Spec)
}

function ConvertTo-Thickness {
    param($Spec)
    if ($null -eq $Spec) { return New-Object System.Windows.Thickness(0) }
    if ($Spec -is [double] -or $Spec -is [int]) {
        return New-Object System.Windows.Thickness([double]$Spec)
    }
    $s = [string]$Spec
    $parts = $s -split ',' | ForEach-Object { [double]$_.Trim() }
    switch ($parts.Count) {
        1 { return New-Object System.Windows.Thickness($parts[0]) }
        2 { return New-Object System.Windows.Thickness($parts[0], $parts[1], $parts[0], $parts[1]) }
        4 { return New-Object System.Windows.Thickness($parts[0], $parts[1], $parts[2], $parts[3]) }
        default { return New-Object System.Windows.Thickness(0) }
    }
}

function ConvertTo-Brush {
    param([string]$Spec)
    if ([string]::IsNullOrWhiteSpace($Spec)) { return $null }
    $bc = New-Object System.Windows.Media.BrushConverter
    return $bc.ConvertFromString($Spec)
}

function New-FormFromObject {
    <#
    .SYNOPSIS
        オブジェクト(hashtable/PSCustomObject)から画面を構築する。JSONファイル不要の動的画面用。
    .EXAMPLE
        New-FormFromObject -Def $spec -HandlersDir $global:FormsDir
    #>
    param($Def, [string]$HandlersDir)
    if ($Def.form.handlersScript) {
        $hPath = Join-Path $HandlersDir $Def.form.handlersScript
        if (Test-Path -LiteralPath $hPath) { . $hPath }
    }
    $window = New-BaseWindow -Def $Def.form
    switch ([string]$Def.form.layout) {
        'wpf:grid'          { Build-WpfGridLayout     -Window $window -Spec $Def }
        'wpf:stack'         { Build-WpfStackLayout    -Window $window -Spec $Def }
        'wpf:settings'      { Build-WpfSettingsLayout -Window $window -Spec $Def }
        'wpf:template:log'  { Build-WpfLogTemplate    -Window $window -Spec $Def }
        'wpf:template:data' { Build-WpfDataTemplate   -Window $window -Spec $Def }
        default { throw "Unknown layout: $($Def.form.layout)" }
    }
    return $window
}

function New-FormFromJson {
    param([string]$JsonPath, [string]$HandlersDir)
    $def = Get-Content -LiteralPath $JsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
    return (New-FormFromObject -Def $def -HandlersDir $HandlersDir)
}

function New-BaseWindow {
    param($Def)
    $w = New-Object System.Windows.Window
    $w.Title = [string]$Def.title
    if ($Def.width)  { $w.Width  = [double]$Def.width }
    if ($Def.height) { $w.Height = [double]$Def.height }
    $w.WindowStartupLocation = 'CenterScreen'
    $w.FontFamily = New-Object System.Windows.Media.FontFamily('Yu Gothic UI')
    if ($Def.background) { $w.Background = ConvertTo-Brush $Def.background }
    $w.Tag = @{ Controls = @{} ; Definition = $Def }
    return $w
}

function Build-WpfGridLayout {
    param($Window, $Spec)
    $grid = New-Object System.Windows.Controls.Grid
    if ($Spec.grid.margin) { $grid.Margin = ConvertTo-Thickness $Spec.grid.margin }
    if ($Spec.grid.rows) {
        foreach ($r in $Spec.grid.rows) {
            $rd = New-Object System.Windows.Controls.RowDefinition
            $rd.Height = ConvertTo-GridLength $r
            [void]$grid.RowDefinitions.Add($rd)
        }
    }
    if ($Spec.grid.columns) {
        foreach ($c in $Spec.grid.columns) {
            $cd = New-Object System.Windows.Controls.ColumnDefinition
            $cd.Width = ConvertTo-GridLength $c
            [void]$grid.ColumnDefinitions.Add($cd)
        }
    }
    foreach ($c in $Spec.controls) {
        $ctrl = New-WpfControl -Spec $c
        if ($null -ne $c.row)        { [System.Windows.Controls.Grid]::SetRow($ctrl, [int]$c.row) }
        if ($null -ne $c.column)     { [System.Windows.Controls.Grid]::SetColumn($ctrl, [int]$c.column) }
        if ($null -ne $c.rowSpan)    { [System.Windows.Controls.Grid]::SetRowSpan($ctrl, [int]$c.rowSpan) }
        if ($null -ne $c.columnSpan) { [System.Windows.Controls.Grid]::SetColumnSpan($ctrl, [int]$c.columnSpan) }
        if ($c.margin) { $ctrl.Margin = ConvertTo-Thickness $c.margin }
        if ($c.horizontalAlignment) { $ctrl.HorizontalAlignment = $c.horizontalAlignment }
        if ($c.verticalAlignment)   { $ctrl.VerticalAlignment   = $c.verticalAlignment }
        if ($c.width)  { $ctrl.Width  = [double]$c.width }
        if ($c.height) { $ctrl.Height = [double]$c.height }
        if ($c.minWidth)  { $ctrl.MinWidth  = [double]$c.minWidth }
        if ($c.minHeight) { $ctrl.MinHeight = [double]$c.minHeight }
        if ($c.fontSize)   { $ctrl.FontSize   = [double]$c.fontSize }
        if ($c.fontWeight) { $ctrl.FontWeight = $c.fontWeight }
        if ($c.foreground) { $ctrl.Foreground = ConvertTo-Brush $c.foreground }
        if ($c.background) { $ctrl.Background = ConvertTo-Brush $c.background }
        Set-DisplayText -Control $ctrl -Spec $c
        Register-ControlEvents -Control $ctrl -Spec $c -Window $Window
        [void]$grid.Children.Add($ctrl)
        if ($c.name) { $Window.Tag.Controls[$c.name] = $ctrl }
    }
    $Window.Content = $grid

    # grid layout でも起動時フックを使えるように (settings/log レイアウトと同じパターン)
    $Window.Add_Loaded({
        if (Get-Command -Name 'OnFormLoaded' -ErrorAction SilentlyContinue) {
            try { OnFormLoaded -Form $Window -Controls $Window.Tag.Controls -Sender $null -EventArgs $null }
            catch { [System.Windows.MessageBox]::Show("起動処理エラー:`n$_", "Error") }
        }
    }.GetNewClosure())
}

function Build-WpfStackLayout {
    param($Window, $Spec)
    $cfg = $Spec.stack
    $labelWidth = if ($cfg.labelWidth) { [double]$cfg.labelWidth } else { 140 }
    $rowHeight  = if ($cfg.rowHeight)  { [double]$cfg.rowHeight }  else { 32 }
    $spacing    = if ($cfg.spacing)    { [double]$cfg.spacing }    else { 4 }
    $margin     = if ($cfg.margin)     { ConvertTo-Thickness $cfg.margin } else { ConvertTo-Thickness 20 }

    $outer = New-Object System.Windows.Controls.Grid
    $outer.Margin = $margin
    $rd1 = New-Object System.Windows.Controls.RowDefinition
    $rd1.Height = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    [void]$outer.RowDefinitions.Add($rd1)
    $rd2 = New-Object System.Windows.Controls.RowDefinition
    $rd2.Height = [System.Windows.GridLength]::Auto
    [void]$outer.RowDefinitions.Add($rd2)

    $sp = New-Object System.Windows.Controls.StackPanel
    [System.Windows.Controls.Grid]::SetRow($sp, 0)
    [void]$outer.Children.Add($sp)

    $btnPanel = New-Object System.Windows.Controls.StackPanel
    $btnPanel.Orientation = 'Horizontal'
    $btnPanel.HorizontalAlignment = 'Right'
    $btnPanel.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
    [System.Windows.Controls.Grid]::SetRow($btnPanel, 1)
    [void]$outer.Children.Add($btnPanel)

    foreach ($row in $Spec.controls) {
        switch ($row.kind) {
            'field' {
                $g = New-Object System.Windows.Controls.Grid
                $g.Margin = New-Object System.Windows.Thickness(0, 0, 0, $spacing)
                $g.Height = $rowHeight
                $cd1 = New-Object System.Windows.Controls.ColumnDefinition
                $cd1.Width = New-Object System.Windows.GridLength($labelWidth)
                [void]$g.ColumnDefinitions.Add($cd1)
                $cd2 = New-Object System.Windows.Controls.ColumnDefinition
                $cd2.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
                [void]$g.ColumnDefinitions.Add($cd2)
                $lbl = New-Object System.Windows.Controls.TextBlock
                $lbl.Text = [string]$row.label
                $lbl.VerticalAlignment = 'Center'
                [System.Windows.Controls.Grid]::SetColumn($lbl, 0)
                [void]$g.Children.Add($lbl)
                $inp = New-WpfControl -Spec $row.input -OwnerWindow $Window
                $inp.VerticalAlignment = 'Center'
                [System.Windows.Controls.Grid]::SetColumn($inp, 1)
                [void]$g.Children.Add($inp)
                if ($row.name) { $Window.Tag.Controls[$row.name] = $inp }
                [void]$sp.Children.Add($g)
            }
            'separator' {
                $sep = New-Object System.Windows.Controls.Separator
                $sep.Margin = New-Object System.Windows.Thickness(0, 4, 0, 4)
                [void]$sp.Children.Add($sep)
            }
            'buttons' {
                foreach ($b in $row.items) {
                    $btn = New-Object System.Windows.Controls.Button
                    $btn.Content = [string]$b.text
                    $btn.Width = 100
                    $btn.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
                    if ($b.onClick) {
                        $handler = [string]$b.onClick
                        $btn.Add_Click({
                            param($s, $e)
                            & $handler -Form $Window -Controls $Window.Tag.Controls -Sender $s -EventArgs $e
                        }.GetNewClosure())
                    }
                    [void]$btnPanel.Children.Add($btn)
                    if ($b.name) { $Window.Tag.Controls[$b.name] = $btn }
                }
            }
        }
    }
    $Window.Content = $outer
    $Window.Add_Loaded({
        if (Get-Command -Name 'Load-SettingsToForm' -ErrorAction SilentlyContinue) {
            try { Load-SettingsToForm -Form $Window -Controls $Window.Tag.Controls } catch { Write-Verbose ("settings load skipped: " + $_.Exception.Message) }
        }
    }.GetNewClosure())
}

# ============================================================
# wpf:settings レイアウト (VSCode風カード型設定画面)
# ============================================================
function Build-WpfSettingsLayout {
    param($Window, $Spec)

    $cfg = $Spec.settings
    $margin      = if ($cfg.margin)      { ConvertTo-Thickness $cfg.margin }      else { ConvertTo-Thickness 20 }
    $cardSpacing = if ($cfg.cardSpacing) { [double]$cfg.cardSpacing }              else { 12 }
    $cardPadding = if ($cfg.cardPadding) { ConvertTo-Thickness $cfg.cardPadding }  else { ConvertTo-Thickness '16,12,16,12' }
    $cardBorder  = if ($cfg.cardBorderColor) { [string]$cfg.cardBorderColor }      else { '#E0E0E0' }
    $cardBack    = if ($cfg.cardBackColor)   { [string]$cfg.cardBackColor }        else { 'White' }
    $bgColor     = if ($cfg.background) { ConvertTo-Brush $cfg.background } else { ConvertTo-Brush '#FAFAFA' }
    $Window.Background = $bgColor

    $outer = New-Object System.Windows.Controls.Grid
    $outer.Margin = $margin
    $rd1 = New-Object System.Windows.Controls.RowDefinition
    $rd1.Height = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    [void]$outer.RowDefinitions.Add($rd1)
    $rd2 = New-Object System.Windows.Controls.RowDefinition
    $rd2.Height = [System.Windows.GridLength]::Auto
    [void]$outer.RowDefinitions.Add($rd2)

    $scroll = New-Object System.Windows.Controls.ScrollViewer
    $scroll.VerticalScrollBarVisibility   = 'Auto'
    $scroll.HorizontalScrollBarVisibility = 'Disabled'
    $scroll.Padding = New-Object System.Windows.Thickness(0, 0, 8, 0)
    [System.Windows.Controls.Grid]::SetRow($scroll, 0)
    [void]$outer.Children.Add($scroll)

    $sp = New-Object System.Windows.Controls.StackPanel
    $scroll.Content = $sp

    $btnPanel = New-Object System.Windows.Controls.StackPanel
    $btnPanel.Orientation = 'Horizontal'
    $btnPanel.HorizontalAlignment = 'Right'
    $btnPanel.Margin = New-Object System.Windows.Thickness(0, 12, 0, 0)
    [System.Windows.Controls.Grid]::SetRow($btnPanel, 1)
    [void]$outer.Children.Add($btnPanel)

    foreach ($row in $Spec.controls) {
        switch ($row.kind) {
            'setting' {
                $card = New-SettingCard -Spec $row -Window $Window `
                    -Padding $cardPadding -BorderColor $cardBorder -BackColor $cardBack
                $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, $cardSpacing)
                [void]$sp.Children.Add($card)
            }
            'sectionHeader' {
                $hdr = New-Object System.Windows.Controls.TextBlock
                $hdr.Text = [string]$row.text
                $hdr.FontWeight = 'Bold'
                $hdr.FontSize = 16
                $hdr.Margin = New-Object System.Windows.Thickness(0, 16, 0, 8)
                [void]$sp.Children.Add($hdr)
            }
            'separator' {
                $sep = New-Object System.Windows.Controls.Separator
                $sep.Margin = New-Object System.Windows.Thickness(0, 8, 0, 8)
                [void]$sp.Children.Add($sep)
            }
            'buttons' {
                foreach ($b in $row.items) {
                    $btn = New-Object System.Windows.Controls.Button
                    $btn.Content = [string]$b.text
                    $btn.Width = 100
                    $btn.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
                    if ($b.onClick) {
                        $handler = [string]$b.onClick
                        $btn.Add_Click({
                            param($s, $e)
                            & $handler -Form $Window -Controls $Window.Tag.Controls -Sender $s -EventArgs $e
                        }.GetNewClosure())
                    }
                    [void]$btnPanel.Children.Add($btn)
                    if ($b.name) { $Window.Tag.Controls[$b.name] = $btn }
                }
            }
        }
    }

    $Window.Content = $outer

    $Window.Add_Loaded({
        if (Get-Command -Name 'Load-SettingsToForm' -ErrorAction SilentlyContinue) {
            try { Load-SettingsToForm -Form $Window -Controls $Window.Tag.Controls } catch { Write-Verbose ("settings load skipped: " + $_.Exception.Message) }
        }
    }.GetNewClosure())
}

function New-SettingCard {
    param(
        $Spec, $Window,
        [System.Windows.Thickness]$Padding,
        [string]$BorderColor,
        [string]$BackColor
    )

    $border = New-Object System.Windows.Controls.Border
    $border.BorderBrush     = ConvertTo-Brush $BorderColor
    $border.BorderThickness = New-Object System.Windows.Thickness(1)
    $border.Background      = ConvertTo-Brush $BackColor
    $border.Padding         = $Padding
    $border.CornerRadius    = New-Object System.Windows.CornerRadius(4)

    $stack = New-Object System.Windows.Controls.StackPanel

    $title = New-Object System.Windows.Controls.TextBlock
    $title.Text       = [string]$Spec.title
    $title.FontWeight = 'SemiBold'
    $title.FontSize   = 13
    [void]$stack.Children.Add($title)

    if ($Spec.description) {
        $desc = New-Object System.Windows.Controls.TextBlock
        $desc.Text         = [string]$Spec.description
        $desc.Foreground   = ConvertTo-Brush '#666666'
        $desc.FontSize     = 11
        $desc.Margin       = New-Object System.Windows.Thickness(0, 2, 0, 8)
        $desc.TextWrapping = 'Wrap'
        [void]$stack.Children.Add($desc)
    } else {
        $title.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    }

    $inpCtrl = New-WpfControl -Spec $Spec.input -OwnerWindow $Window
    if ($inpCtrl -is [System.Windows.FrameworkElement]) {
        $inpCtrl.HorizontalAlignment = 'Stretch'
    }
    if ($Spec.name) { $Window.Tag.Controls[$Spec.name] = $inpCtrl }
    [void]$stack.Children.Add($inpCtrl)

    $border.Child = $stack
    return $border
}

function Build-WpfLogTemplate {
    param($Window, $Spec)
    $log = $Spec.log
    $outer = New-Object System.Windows.Controls.Grid
    $outer.Margin = New-Object System.Windows.Thickness(8)
    $rd1 = New-Object System.Windows.Controls.RowDefinition
    $rd1.Height = [System.Windows.GridLength]::Auto
    [void]$outer.RowDefinitions.Add($rd1)
    $rd2 = New-Object System.Windows.Controls.RowDefinition
    $rd2.Height = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    [void]$outer.RowDefinitions.Add($rd2)

    $tb = New-Object System.Windows.Controls.StackPanel
    $tb.Orientation = 'Horizontal'
    $tb.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    [System.Windows.Controls.Grid]::SetRow($tb, 0)

    if ($log.toolbar.filterTextBox) {
        $txt = New-Object System.Windows.Controls.TextBox
        $txt.Width = 200; $txt.Margin = '0,0,8,0'; $txt.VerticalContentAlignment = 'Center'
        [void]$tb.Children.Add($txt); $Window.Tag.Controls['txtFilter'] = $txt
    }
    if ($log.toolbar.levelCombo) {
        $cmb = New-Object System.Windows.Controls.ComboBox
        $cmb.Width = 100; $cmb.Margin = '0,0,8,0'
        foreach ($item in $log.toolbar.levelCombo) { [void]$cmb.Items.Add([string]$item) }
        if ($cmb.Items.Count -gt 0) { $cmb.SelectedIndex = 0 }
        [void]$tb.Children.Add($cmb); $Window.Tag.Controls['cmbLevel'] = $cmb
    }
    if ($log.toolbar.refreshButton) {
        $btn = New-Object System.Windows.Controls.Button
        $btn.Content = '更新'; $btn.Width = 90; $btn.Margin = '0,0,8,0'
        $btn.Add_Click({ param($s, $e) OnLogRefresh -Form $Window -Controls $Window.Tag.Controls -Sender $s -EventArgs $e }.GetNewClosure())
        [void]$tb.Children.Add($btn); $Window.Tag.Controls['btnRefresh'] = $btn
    }
    if ($log.toolbar.exportButton) {
        $btn = New-Object System.Windows.Controls.Button
        $btn.Content = 'エクスポート'; $btn.Width = 120
        $btn.Add_Click({ param($s, $e) OnLogExport -Form $Window -Controls $Window.Tag.Controls -Sender $s -EventArgs $e }.GetNewClosure())
        [void]$tb.Children.Add($btn); $Window.Tag.Controls['btnExport'] = $btn
    }
    [void]$outer.Children.Add($tb)

    $grid = New-Object System.Windows.Controls.DataGrid
    $grid.AutoGenerateColumns = $false
    $grid.IsReadOnly = [bool]$log.grid.readOnly
    $grid.CanUserAddRows = $false; $grid.CanUserDeleteRows = $false
    $grid.HeadersVisibility = 'Column'; $grid.GridLinesVisibility = 'Horizontal'
    $grid.SelectionMode = 'Extended'; $grid.SelectionUnit = 'FullRow'
    if ($log.grid.alternatingRowColor) { $grid.AlternatingRowBackground = ConvertTo-Brush $log.grid.alternatingRowColor }
    else { $grid.AlternatingRowBackground = ConvertTo-Brush '#F5F9FF' }
    [System.Windows.Controls.Grid]::SetRow($grid, 1)

    foreach ($col in $log.grid.columns) {
        $c = New-Object System.Windows.Controls.DataGridTextColumn
        $c.Header = [string]$col.header
        $bind = New-Object System.Windows.Data.Binding ([string]$col.name)
        if ($col.format) { $bind.StringFormat = [string]$col.format }
        $c.Binding = $bind
        if ($col.width) {
            if ($col.width -eq '*') {
                $c.Width = New-Object System.Windows.Controls.DataGridLength(1, [System.Windows.Controls.DataGridLengthUnitType]::Star)
            } else {
                $c.Width = New-Object System.Windows.Controls.DataGridLength([double]$col.width)
            }
        }
        [void]$grid.Columns.Add($c)
    }
    [void]$outer.Children.Add($grid)
    $Window.Tag.Controls['grdLog'] = $grid
    $Window.Content = $outer
    $Window.Add_Loaded({
        try { OnLogRefresh -Form $Window -Controls $Window.Tag.Controls -Sender $null -EventArgs $null }
        catch { [System.Windows.MessageBox]::Show("ログ取得エラー:`n$_", "Error") }
    }.GetNewClosure())
}

# ============================================================
# wpf:template:data レイアウト (テーブル閲覧: DataGrid + CRUDツールバー)
# ============================================================
function Build-WpfDataTemplate {
    param($Window, $Spec)
    $data = $Spec.data
    $Window.Tag.Data = @{ Table = [string]$data.table; Fields = @($data.fields) }

    $outer = New-Object System.Windows.Controls.Grid
    $outer.Margin = New-Object System.Windows.Thickness(8)
    $rd1 = New-Object System.Windows.Controls.RowDefinition
    $rd1.Height = [System.Windows.GridLength]::Auto
    [void]$outer.RowDefinitions.Add($rd1)
    $rd2 = New-Object System.Windows.Controls.RowDefinition
    $rd2.Height = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    [void]$outer.RowDefinitions.Add($rd2)

    $tb = New-Object System.Windows.Controls.StackPanel
    $tb.Orientation = 'Horizontal'
    $tb.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    [System.Windows.Controls.Grid]::SetRow($tb, 0)

    $buttons = @(
        @{ name = 'btnRefresh'; text = '更新';     onClick = 'OnDataRefresh' }
        @{ name = 'btnAdd';     text = '追加';     onClick = 'OnDataAdd' }
        @{ name = 'btnEdit';    text = '編集';     onClick = 'OnDataEdit' }
        @{ name = 'btnDelete';  text = '削除';     onClick = 'OnDataDelete' }
        @{ name = 'btnClose';   text = '閉じる';   onClick = 'OnDataClose' }
    )
    foreach ($b in $buttons) {
        if ($data.toolbar -and ($data.toolbar.PSObject.Properties[$b.name]) -and (-not $data.toolbar.$($b.name))) { continue }
        $btn = New-Object System.Windows.Controls.Button
        $btn.Content = $b.text; $btn.Width = 90; $btn.Margin = '0,0,8,0'
        $btn.Add_Click({ param($s, $e) & $b.onClick -Form $Window -Controls $Window.Tag.Controls -Sender $s -EventArgs $e }.GetNewClosure())
        [void]$tb.Children.Add($btn); $Window.Tag.Controls[$b.name] = $btn
    }
    [void]$outer.Children.Add($tb)

    $grid = New-Object System.Windows.Controls.DataGrid
    $grid.AutoGenerateColumns = $false
    $grid.IsReadOnly = $true
    $grid.CanUserAddRows = $false; $grid.CanUserDeleteRows = $false
    $grid.HeadersVisibility = 'Column'; $grid.GridLinesVisibility = 'Horizontal'
    $grid.SelectionMode = 'Single'; $grid.SelectionUnit = 'FullRow'
    $grid.AlternatingRowBackground = ConvertTo-Brush '#F5F9FF'
    [System.Windows.Controls.Grid]::SetRow($grid, 1)

    $idCol = New-Object System.Windows.Controls.DataGridTextColumn
    $idCol.Header = 'Id'
    $idCol.Binding = New-Object System.Windows.Data.Binding ('Id')
    $idCol.Width = New-Object System.Windows.Controls.DataGridLength(50)
    [void]$grid.Columns.Add($idCol)
    foreach ($f in $data.fields) {
        $c = New-Object System.Windows.Controls.DataGridTextColumn
        $c.Header = [string]$f.label
        $c.Binding = New-Object System.Windows.Data.Binding ([string]$f.name)
        $c.Width = New-Object System.Windows.Controls.DataGridLength(1, [System.Windows.Controls.DataGridLengthUnitType]::Star)
        [void]$grid.Columns.Add($c)
    }
    [void]$outer.Children.Add($grid)
    $Window.Tag.Controls['grdData'] = $grid
    $Window.Content = $outer
    if (Get-Command -Name 'Write-PsLog' -ErrorAction SilentlyContinue) { Write-PsLog "data template built: $Spec.data.table" }
    $Window.Add_Loaded({
        try { OnDataRefresh -Form $Window -Controls $Window.Tag.Controls -Sender $null -EventArgs $null }
        catch { [System.Windows.MessageBox]::Show("データ取得エラー:`n$_", "Error") }
    }.GetNewClosure())
}

function New-WpfControl {
    param($Spec, $OwnerWindow = $null)
    $ctrl = $null
    switch ([string]$Spec.type) {
        'Label'           { $ctrl = New-Object System.Windows.Controls.Label }
        'TextBlock'       { $ctrl = New-Object System.Windows.Controls.TextBlock }
        'TextBox'         { $ctrl = New-WpfTextBoxControl -Spec $Spec }
        'Password'        { $ctrl = New-Object System.Windows.Controls.PasswordBox }
        'NumericUpDown'   { $ctrl = New-WpfNumericControl -Spec $Spec }
        'CheckBox'        { $ctrl = New-WpfCheckBoxControl -Spec $Spec }
        'ComboBox'        { $ctrl = New-WpfComboBoxControl -Spec $Spec -Editable:$false }
        'ComboBoxEditable'{ $ctrl = New-WpfComboBoxControl -Spec $Spec -Editable:$true }
        'ListBox'         { $ctrl = New-WpfListBoxControl -Spec $Spec }
        'RadioGroup'      { $ctrl = New-WpfRadioGroupControl -Spec $Spec }
        'DateTimePicker'  { $ctrl = New-WpfDatePickerControl -Spec $Spec }
        'FilePicker'      { $ctrl = New-WpfFilePickerControl -Spec $Spec }
        'FolderPicker'    { $ctrl = New-WpfFolderPickerControl -Spec $Spec -OwnerWindow $OwnerWindow }
        'Button'          { $ctrl = New-Object System.Windows.Controls.Button }
        default { throw "Unknown control type: $($Spec.type)" }
    }
    if ($Spec.name) { $ctrl.Name = [string]$Spec.name }
    $tag = @{ Bind = $Spec.bind; Type = [string]$Spec.type; Required = [bool]$Spec.required }
    if ($ctrl.Tag -is [hashtable]) { foreach ($k in $tag.Keys) { $ctrl.Tag[$k] = $tag[$k] } }
    else { $ctrl.Tag = $tag }
    return $ctrl
}

function Set-DisplayText {
    param($Control, $Spec)
    if ($null -eq $Spec.text) { return }
    $t = [string]$Spec.text
    if ($Control -is [System.Windows.Controls.TextBlock]) { $Control.Text = $t }
    elseif ($Control -is [System.Windows.Controls.TextBox]) { $Control.Text = $t }
    elseif ($Control -is [System.Windows.Controls.ContentControl]) { $Control.Content = $t }
}

function New-WpfTextBoxControl { param($Spec)
    $c = New-Object System.Windows.Controls.TextBox
    if ($Spec.maxLength) { $c.MaxLength = [int]$Spec.maxLength }
    if ($Spec.readOnly)  { $c.IsReadOnly = [bool]$Spec.readOnly }
    if ($null -ne $Spec.default) { $c.Text = [string]$Spec.default }
    $c.VerticalContentAlignment = 'Center'
    return $c
}

function New-WpfNumericControl { param($Spec)
    $c = New-Object System.Windows.Controls.TextBox
    $c.HorizontalContentAlignment = 'Right'; $c.VerticalContentAlignment = 'Center'
    if ($null -ne $Spec.default) { $c.Text = [string]$Spec.default }
    $c.Add_PreviewTextInput({ param($s, $e) if ($e.Text -notmatch '^\d+$') { $e.Handled = $true } })
    return $c
}

function New-WpfCheckBoxControl { param($Spec)
    $c = New-Object System.Windows.Controls.CheckBox
    if ($null -ne $Spec.default) { $c.IsChecked = [bool]$Spec.default }
    $c.VerticalAlignment = 'Center'
    if ($Spec.label) { $c.Content = [string]$Spec.label }
    return $c
}

function New-WpfComboBoxControl { param($Spec, [switch]$Editable)
    $c = New-Object System.Windows.Controls.ComboBox
    if ($Editable) { $c.IsEditable = $true }
    if ($Spec.items) { foreach ($item in $Spec.items) { [void]$c.Items.Add([string]$item) } }
    if ($null -ne $Spec.default) { $c.SelectedItem = [string]$Spec.default }
    return $c
}

function New-WpfListBoxControl { param($Spec)
    $c = New-Object System.Windows.Controls.ListBox
    if ($Spec.items) { foreach ($item in $Spec.items) { [void]$c.Items.Add([string]$item) } }
    return $c
}

function New-WpfRadioGroupControl { param($Spec)
    $sp = New-Object System.Windows.Controls.StackPanel
    if ($Spec.orientation -eq 'horizontal') { $sp.Orientation = 'Horizontal' } else { $sp.Orientation = 'Vertical' }
    $groupName = "rg_" + ([guid]::NewGuid().ToString('N'))
    foreach ($item in $Spec.items) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Content = [string]$item; $rb.GroupName = $groupName
        $rb.Margin = '0,0,12,0'
        if ($item -eq $Spec.default) { $rb.IsChecked = $true }
        [void]$sp.Children.Add($rb)
    }
    return $sp
}

function New-WpfDatePickerControl { param($Spec)
    $c = New-Object System.Windows.Controls.DatePicker
    if ($Spec.default) { $c.SelectedDate = [datetime]$Spec.default }
    return $c
}

function New-WpfFilePickerControl { param($Spec)
    $g = New-Object System.Windows.Controls.Grid
    $cd1 = New-Object System.Windows.Controls.ColumnDefinition
    $cd1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    [void]$g.ColumnDefinitions.Add($cd1)
    $cd2 = New-Object System.Windows.Controls.ColumnDefinition
    $cd2.Width = [System.Windows.GridLength]::Auto
    [void]$g.ColumnDefinitions.Add($cd2)
    $txt = New-Object System.Windows.Controls.TextBox
    $txt.VerticalContentAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($txt, 0)
    [void]$g.Children.Add($txt)
    $btn = New-Object System.Windows.Controls.Button
    $btn.Content = '...'; $btn.Width = 36; $btn.Margin = '4,0,0,0'
    [System.Windows.Controls.Grid]::SetColumn($btn, 1)
    $filter = if ($Spec.filter) { [string]$Spec.filter } else { 'All|*.*' }
    $btn.Add_Click({
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = $filter
        if ($dlg.ShowDialog() -eq $true) { $txt.Text = $dlg.FileName }
    }.GetNewClosure())
    [void]$g.Children.Add($btn)
    $g.Tag = @{ Composite = 'FilePicker'; InnerTextBox = $txt }
    return $g
}

# ============================================================
# New-WpfFolderPickerControl: 新式 IFileDialog を使用
# 旧 System.Windows.Forms.FolderBrowserDialog から置き換え
# ============================================================
function New-WpfFolderPickerControl {
    param($Spec, $OwnerWindow = $null)
    $g = New-Object System.Windows.Controls.Grid
    $cd1 = New-Object System.Windows.Controls.ColumnDefinition
    $cd1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    [void]$g.ColumnDefinitions.Add($cd1)
    $cd2 = New-Object System.Windows.Controls.ColumnDefinition
    $cd2.Width = [System.Windows.GridLength]::Auto
    [void]$g.ColumnDefinitions.Add($cd2)
    $txt = New-Object System.Windows.Controls.TextBox
    $txt.VerticalContentAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($txt, 0)
    [void]$g.Children.Add($txt)
    $btn = New-Object System.Windows.Controls.Button
    $btn.Content = '...'; $btn.Width = 36; $btn.Margin = '4,0,0,0'
    [System.Windows.Controls.Grid]::SetColumn($btn, 1)

    $title = if ($Spec.title) { [string]$Spec.title } else { 'フォルダを選択' }

    $btn.Add_Click({
        # 現在のテキスト欄の値を初期ディレクトリに
        $initDir = $txt.Text
        # FolderPicker.psm1 の Show-FolderPickerDialog を呼ぶ
        $selected = Show-FolderPickerDialog -Title $title -InitialDirectory $initDir -OwnerWindow $OwnerWindow
        if ($selected) { $txt.Text = $selected }
    }.GetNewClosure())

    [void]$g.Children.Add($btn)
    $g.Tag = @{ Composite = 'FolderPicker'; InnerTextBox = $txt }
    return $g
}

function Get-ControlValue {
    param($Control)
    $type = if ($Control.Tag -is [hashtable]) { [string]$Control.Tag.Type } else { '' }
    switch ($type) {
        'TextBox'          { return $Control.Text }
        'Password'         { return $Control.Password }
        'NumericUpDown'    { if ([string]::IsNullOrEmpty($Control.Text)) { return 0 } else { return [int]$Control.Text } }
        'CheckBox'         { return [bool]$Control.IsChecked }
        'ComboBox'         { return $Control.SelectedItem }
        'ComboBoxEditable' { return $Control.Text }
        'ListBox'          { return $Control.SelectedItem }
        'RadioGroup' {
            $checked = $Control.Children | Where-Object { $_.IsChecked -eq $true }
            if ($checked) { return [string]$checked.Content } else { return $null }
        }
        'DateTimePicker'   { return $Control.SelectedDate }
        'FilePicker'       { return $Control.Tag.InnerTextBox.Text }
        'FolderPicker'     { return $Control.Tag.InnerTextBox.Text }
        default            { return $Control.Text }
    }
}

function Set-ControlValue {
    param($Control, $Value)
    if ($null -eq $Value) { return }
    $type = if ($Control.Tag -is [hashtable]) { [string]$Control.Tag.Type } else { '' }
    switch ($type) {
        'TextBox'          { $Control.Text = [string]$Value }
        'Password'         { $Control.Password = [string]$Value }
        'NumericUpDown'    { $Control.Text = [string]$Value }
        'CheckBox'         { $Control.IsChecked = [bool]$Value }
        'ComboBox'         { $Control.SelectedItem = [string]$Value }
        'ComboBoxEditable' { $Control.Text = [string]$Value }
        'ListBox'          { $Control.SelectedItem = $Value }
        'RadioGroup'       { foreach ($rb in $Control.Children) { $rb.IsChecked = ([string]$rb.Content -eq [string]$Value) } }
        'DateTimePicker'   { $Control.SelectedDate = [datetime]$Value }
        'FilePicker'       { $Control.Tag.InnerTextBox.Text = [string]$Value }
        'FolderPicker'     { $Control.Tag.InnerTextBox.Text = [string]$Value }
        default            { $Control.Text = [string]$Value }
    }
}

function Register-ControlEvents {
    param($Control, $Spec, $Window)
    if ($Spec.onClick) {
        $handlerName = [string]$Spec.onClick
        $Control.Add_Click({
            param($s, $e)
            & $handlerName -Form $Window -Controls $Window.Tag.Controls -Sender $s -EventArgs $e
        }.GetNewClosure())
    }
}

Export-ModuleMember -Function `
    New-FormFromJson, New-FormFromObject, New-WpfControl, Get-ControlValue, Set-ControlValue, `
    ConvertTo-GridLength, ConvertTo-Thickness, ConvertTo-Brush
