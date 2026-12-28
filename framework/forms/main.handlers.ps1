function global:ConvertTo-SafeLabel {
    # WPF Label は `_` をアクセスキー mnemonic として解釈するため、表示前に `__` へエスケープする (F6)
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return $Text.Replace('_', '__')
}

function global:OnFormLoaded {
    # 起動時: $global:Apps からジョブ一覧をコンボに積む (WpfBuilder の Add_Loaded から呼ばれる)
    param($Form, $Controls)
    if (-not $Controls.ContainsKey('cboJobs')) { return }
    $cmb = $Controls['cboJobs']
    $map = @{}
    foreach ($appName in $global:Apps.Keys) {
        $app = $global:Apps[$appName]
        if (-not $app.PSObject.Properties['jobs']) { continue }
        foreach ($j in @($app.jobs)) {
            $hasWf     = $j.PSObject.Properties['workflowId'] -and $j.workflowId
            $hasScript = $j.PSObject.Properties['script'] -and $j.script
            if (-not $hasWf -and -not $hasScript) {
                # v0.0.9: 実行手段が無いjobは警告してスキップ (クリックして初めて落ちないように)
                Write-AppLog -Source 'OnFormLoaded' -Level 'WARN' -Message "job '$($j.name)' (app '$appName') has neither workflowId nor script - skipped"
                continue
            }
            $title = if ($j.PSObject.Properties['title'] -and $j.title) { [string]$j.title } else { [string]$j.name }
            $j | Add-Member NoteProperty AppDir $app.Dir -Force
            $map[$title] = $j
            [void]$cmb.Items.Add($title)
        }
    }
    $cmb.Tag = $map
    if ($cmb.Items.Count -gt 0) { $cmb.SelectedIndex = 0 }
    else { $Controls['lblStatus'].Content = 'ジョブ未登録 (apps/*/app.json の jobs に定義してください)' }

    # テーブル一覧 (データ閲覧用)
    if ($Controls.ContainsKey('cboTables')) {
        $cmbT = $Controls['cboTables']
        $tmap = [ordered]@{}
        foreach ($appName in $global:Apps.Keys) {
            $app = $global:Apps[$appName]
            if (-not $app.PSObject.Properties['tables'] -or -not $app.tables) { continue }
            foreach ($t in $app.tables.PSObject.Properties) {
                $label = $t.Name
                if ($t.Value.PSObject.Properties['label']) { $label = [string]$t.Value.label }
                $tmap[$label] = $t.Name
                [void]$cmbT.Items.Add($label)
            }
        }
        $cmbT.Tag = $tmap
        if ($cmbT.Items.Count -gt 0) { $cmbT.SelectedIndex = 0 }
    }
}

function global:OnOpenData {
    # 選択テーブルの閲覧/編集ウィンドウを開く (app.json の fields から動的生成)
    param($Form, $Controls, $Sender, $EventArgs)
    $cmbT = $Controls['cboTables']
    $sel = [string]$cmbT.SelectedItem
    Write-AppLog -Source 'OnOpenData' -Level 'DEBUG' -Message "invoked sel='${sel}' items=$($cmbT.Items.Count)"
    if (-not $sel -or -not $cmbT.Tag.Contains($sel)) {
        [System.Windows.MessageBox]::Show('テーブルを選択してください', 'Info')
        return
    }
    $tableName = [string]$cmbT.Tag[$sel]
    foreach ($appName in $global:Apps.Keys) {
        $app = $global:Apps[$appName]
        if (-not $app.PSObject.Properties['tables'] -or -not $app.tables) { continue }
        if (-not $app.tables.PSObject.Properties[$tableName]) { continue }
        $tdef = $app.tables.$tableName
        $spec = @{
            form = @{
                title         = [string]$tdef.label
                width         = 800
                height        = 480
                layout        = 'wpf:template:data'
                handlersScript = 'data.handlers.ps1'
            }
            data = @{
                table   = $tableName
                label   = [string]$tdef.label
                fields  = @($tdef.fields)
            }
        }
        try {
            Write-PsLog "OnOpenData: building data window for $tableName"
            $w = New-FormFromObject -Def $spec -HandlersDir $global:FormsDir
            Write-PsLog "OnOpenData: built, showing"
            $w.Owner = $Form
            [void]$w.ShowDialog()
            Write-PsLog "OnOpenData: dialog closed"
        } catch {
            Write-PsLog "OnOpenData ERROR: ${tableName}: $_"
            Write-AppLog -Source 'OnOpenData' -Level 'ERROR' -Message "${tableName}: $_"
            [System.Windows.MessageBox]::Show("データ画面エラー:`n$_`n`n詳細はログ画面へ", 'Error')
        }
        return
    }
    Write-AppLog -Source 'OnOpenData' -Level 'WARN' -Message "table definition not found: $tableName"
    [System.Windows.MessageBox]::Show("テーブル定義が見つかりません: $tableName", 'Error')
}

function global:OnRunJob {
    param($Form, $Controls, $Sender, $EventArgs)
    $cmb = $Controls['cboJobs']
    $sel = [string]$cmb.SelectedItem
    if (-not $sel -or -not ($cmb.Tag -is [hashtable]) -or -not $cmb.Tag[$sel]) {
        [System.Windows.MessageBox]::Show('実行するジョブを選択してください', 'Info')
        return
    }
    $job = $cmb.Tag[$sel]
    $Controls['btnRun'].IsEnabled = $false
    $Controls['lblStatus'].Content = "実行中: $(ConvertTo-SafeLabel $sel) ..."
    $Form.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
    try {
        if ($job.PSObject.Properties['workflowId'] -and $job.workflowId) {
            # v0.0.9: マスタ駆動Workflow経路 (app.json → M_Workflow/M_WorkflowStep → WorkflowRunner → Action)
            $result = Invoke-Workflow -WorkflowId ([string]$job.workflowId)
        } elseif ($job.PSObject.Properties['script'] -and $job.script) {
            # 互換経路: 単独実行用スクリプトを直接実行
            $scriptPath = Join-Path $job.AppDir $job.script
            $runArgs = @{}
            if ($job.PSObject.Properties['input'] -and $job.input)  { $runArgs.InputPath  = Join-Path $global:BaseDir $job.input }
            if ($job.PSObject.Properties['output'] -and $job.output) { $runArgs.OutputPath = Join-Path $global:BaseDir $job.output }
            $result = & $scriptPath @runArgs
        } else {
            throw "job '$sel' has neither workflowId nor script"
        }
        $Controls['lblStatus'].Content = "完了 ($(ConvertTo-SafeLabel ([string]$result)))"
    } catch {
        Write-AppLog -Source 'OnRunJob' -Level 'ERROR' -Message "${sel}: $_"
        $Controls['lblStatus'].Content = "エラー: $(ConvertTo-SafeLabel ([string]$_))"
        [System.Windows.MessageBox]::Show("ジョブエラー:`n$_`n`n詳細はログ画面を確認してください", 'Error')
    } finally {
        $Controls['btnRun'].IsEnabled = $true
    }
}

function global:OnOpenSettings {
    param($Form, $Controls, $Sender, $EventArgs)
    $w = New-FormFromJson -JsonPath (Join-Path $global:FormsDir 'settings.json') -HandlersDir $global:FormsDir
    $w.Owner = $Form
    [void]$w.ShowDialog()
}

function global:OnOpenLog {
    param($Form, $Controls, $Sender, $EventArgs)
    $w = New-FormFromJson -JsonPath (Join-Path $global:FormsDir 'log.json') -HandlersDir $global:FormsDir
    $w.Owner = $Form
    [void]$w.ShowDialog()
}

function global:ConvertTo-SafeLabel {
    # WPF Label は `_` をアクセスキー mnemonic として解釈するため、表示前に `__` へエスケープする (F6)
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return $Text.Replace('_', '__')
}
