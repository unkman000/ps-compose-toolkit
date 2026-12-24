# AppLoader.psm1 - apps/<name>/ 動的読込 (Phase 1 TODO: AppLoader)
# apps/<name>/app.json を集約し、scripts/actions/*.ps1 を取り込む。
# app.json は ConvertFrom-Json(PSCustomObject) 前提。

function Import-Apps {
    <#
    .SYNOPSIS
        apps/<name>/ を走査して $global:Apps (ordered: name→app) を構築し、Action スクリプトを取り込む
    .EXAMPLE
        Import-Apps -AppsDir (Join-Path $BaseDir 'apps')
    #>
    param([Parameter(Mandatory=$true)][string]$AppsDir)

    $global:Apps = [ordered]@{}
    if (-not (Test-Path -LiteralPath $AppsDir)) { return $global:Apps }

    foreach ($dir in (Get-ChildItem -LiteralPath $AppsDir -Directory | Sort-Object Name)) {
        $appJsonPath = Join-Path $dir.FullName 'app.json'
        if (-not (Test-Path -LiteralPath $appJsonPath)) { continue }
        try {
            $app = Get-Content -LiteralPath $appJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        } catch {
            Write-Warning "app.json parse failed: $appJsonPath : $_"
            continue
        }
        if (-not $app.PSObject.Properties['name']) { $app | Add-Member NoteProperty name $dir.Name }
        $app | Add-Member NoteProperty Dir $dir.FullName -Force
        $global:Apps[[string]$dir.Name] = $app

        # App 固有の Action 関数 (WorkflowRunner から呼ばれる Verb-Noun 関数) を取り込む
        $actionsDir = Join-Path $dir.FullName 'scripts\actions'
        if (Test-Path -LiteralPath $actionsDir) {
            Get-ChildItem -LiteralPath $actionsDir -Filter '*.ps1' | ForEach-Object { . $_.FullName }
        }
    }
    $global:Apps
}

function Get-MergedTables {
    <#
    .SYNOPSIS
        全 App の tables 定義を1個にマージして Initialize-Store へ渡せる形で返す
    .NOTES
        同名テーブルが複数 App で定義された場合は後勝ち(警告出力)。
        app.json は PSCustomObject 前提なので .PSObject.Properties で列挙してよい。
    #>
    $merged = @{}
    foreach ($name in $global:Apps.Keys) {
        $app = $global:Apps[$name]
        if ($app.PSObject.Properties['tables'] -and $app.tables) {
            foreach ($prop in $app.tables.PSObject.Properties) {
                if ($merged.ContainsKey($prop.Name)) {
                    Write-Warning "table '$($prop.Name)' defined in multiple apps (last wins: $name)"
                }
                $merged[$prop.Name] = $prop.Value
            }
        }
    }
    @{ tables = $merged }
}

function Get-MergedWorkflows {
    <#
    .SYNOPSIS
        全 App の workflows 定義を配列で返す (id 重複は後勝ち+警告)
    .NOTES
        app.json は PSCustomObject 前提。Get-MergedTables と同じパターン。
    #>
    $merged = [ordered]@{}
    foreach ($name in $global:Apps.Keys) {
        $app = $global:Apps[$name]
        if (-not $app.PSObject.Properties['workflows'] -or -not $app.workflows) { continue }
        foreach ($w in @($app.workflows)) {
            $id = if ($w.PSObject.Properties['id']) { [string]$w.id } else { '' }
            if (-not $id) { Write-Warning "workflow without id in app '$name' (skipped)"; continue }
            if ($merged.Contains($id)) { Write-Warning "workflow '$id' defined in multiple apps (last wins: $name)" }
            $merged[$id] = $w
        }
    }
    @($merged.Values)
}

function Sync-Workflows {
    <#
    .SYNOPSIS
        app.json の workflows 定義を唯一の正として M_Workflow / M_WorkflowStep へ全同期する
    .DESCRIPTION
        起動時に呼ぶ。DELETE→INSERT の全同期なので、DB上の手動編集は次回起動時に上書きされる。
        # ponytail: Phase 1 は差分保護なし。マスタ手動調整が必要になったら差分同期を設計(Issue #4 の将来論点)
    .EXAMPLE
        Sync-Workflows -Connection $global:Cn
    #>
    param($Connection = $null)

    if ($null -eq $Connection) {
        if ($null -eq $global:Cn) { throw "No DB connection. Provide -Connection or set `$global:Cn" }
        $Connection = $global:Cn
    }

    $workflows = Get-MergedWorkflows

    # DELETE→INSERT 全同期。同期処理全体を1つのトランザクションに含め、
    # 途中失敗時は Rollback して既存のマスタを復元する (Issue #4 レビュー指摘)
    $tx = $Connection.BeginTransaction()
    try {
        [void](Invoke-AccessNonQuery -Connection $Connection -Transaction $tx -Sql 'DELETE FROM [M_WorkflowStep]')
        [void](Invoke-AccessNonQuery -Connection $Connection -Transaction $tx -Sql 'DELETE FROM [M_Workflow]')

        foreach ($w in $workflows) {
            [void](Invoke-AccessNonQuery -Connection $Connection -Transaction $tx `
                -Sql 'INSERT INTO [M_Workflow] ([WorkflowId], [Name], [IsActive]) VALUES (?, ?, True)' `
                -Parameters @([string]$w.id, [string]$w.name))
            $order = 0
            foreach ($s in @($w.steps)) {
                $order++
                $stepOrder  = if ($s.PSObject.Properties['order'] -and $s.order) { [int]$s.order } else { $order }
                $paramsJson = ''
                if ($s.PSObject.Properties['params'] -and $s.params) { $paramsJson = $s.params | ConvertTo-Json -Compress }
                $note = if ($s.PSObject.Properties['note']) { [string]$s.note } else { '' }
                [void](Invoke-AccessNonQuery -Connection $Connection -Transaction $tx `
                    -Sql 'INSERT INTO [M_WorkflowStep] ([WorkflowId], [StepOrder], [ActionName], [Parameters], [Note], [IsActive]) VALUES (?, ?, ?, ?, ?, True)' `
                    -Parameters @([string]$w.id, $stepOrder, [string]$s.action, $paramsJson, $note))
            }
        }
        $tx.Commit()
    } catch {
        try { $tx.Rollback() } catch { Write-Warning "Sync-Workflows rollback failed: $_" }
        throw
    }

    # ログは Commit 成功後に Transaction 外で書く (T_Log への INSERT は同期の Rollback 対象外。
    # Transaction 中に Write-AppLog すると無 Transaction のコマンドになり ACE が拒否 → file fallback になる: レビュー指摘)
    if (Get-Command -Name 'Write-AppLog' -ErrorAction SilentlyContinue) {
        foreach ($w in $workflows) {
            Write-AppLog -Source 'Sync-Workflows' -Level 'INFO' -Message "workflow '$($w.id)': $(@($w.steps).Count) steps synced"
        }
    }
    $workflows.Count
}

Export-ModuleMember -Function Import-Apps, Get-MergedTables, Get-MergedWorkflows, Sync-Workflows
