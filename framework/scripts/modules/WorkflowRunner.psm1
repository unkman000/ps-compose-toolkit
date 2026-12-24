# WorkflowRunner.psm1 - マスタ駆動ワークフロー実行
#
# マスタテーブル (M_WorkflowStep) に登録された
# 「ステップ順序、PowerShell 関数名、引数(JSON)、有効期間」を読み、
# 該当する PowerShell 関数を動的に呼び出す。
#
# VBA 時代の「論理テーブル + FROM-TO カラム」発想を継承。

function Invoke-Workflow {
    <#
    .SYNOPSIS
        マスタ駆動でワークフローを実行する
    .DESCRIPTION
        M_WorkflowStep テーブル (の論理クエリ Q_ActiveSteps) から
        「今日有効なステップ」を読み、StepOrder 順に PowerShell 関数を呼び出す。
    .PARAMETER WorkflowId
        実行するワークフローの ID (M_Workflow.WorkflowId)
    .PARAMETER Connection
        DB 接続 (省略時は $global:Cn を使用)
    .PARAMETER Context
        各ステップに渡される追加コンテキスト (hashtable)
    .EXAMPLE
        Invoke-Workflow -WorkflowId 'customer_import'
    .EXAMPLE
        Invoke-Workflow -WorkflowId 'sample' -Context @{ TargetDate = '2026-06-24' }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]
        [string]$WorkflowId,

        $Connection = $null,

        [hashtable]$Context = @{}
    )

    if ($null -eq $Connection) {
        if ($null -eq $global:Cn) {
            throw "No DB connection. Provide -Connection or set `$global:Cn"
        }
        $Connection = $global:Cn
    }

    if (Get-Command -Name 'Write-AppLog' -ErrorAction SilentlyContinue) {
        Write-AppLog -Source 'WorkflowRunner' -Level 'INFO' `
                     -Message "Workflow start: $WorkflowId"
    }

    # 論理クエリ取得 (なければ標準クエリを使う)
    $sql = $null
    if (Get-Command -Name 'Get-SqlText' -ErrorAction SilentlyContinue) {
        try {
            $sql = Get-SqlText -SqlDir $global:SqlDir -Name 'select_workflow_steps'
        } catch {
            $sql = $null
        }
    }

    if (-not $sql) {
        # 標準クエリ (Access SQL) - 識別子は [ ] で括る(Jet予約語対策: Parameters 等)
        $sql = @"
SELECT [StepOrder], [ActionName], [Parameters], [Note]
FROM   [M_WorkflowStep]
WHERE  [WorkflowId] = ?
  AND  [IsActive] = True
  AND  ([ValidFrom] IS NULL OR [ValidFrom] <= Date())
  AND  ([ValidTo]   IS NULL OR [ValidTo]   >= Date())
ORDER  BY [StepOrder]
"@
    }

    $steps = Invoke-AccessQuery -Connection $Connection -Sql $sql -Parameters @($WorkflowId)

    if ($steps.Rows.Count -eq 0) {
        # v0.0.9: 0件は正常終了扱いにしない。原因を区別してエラー (レビュー指摘)
        $exists = Invoke-AccessQuery -Connection $Connection -Sql 'SELECT COUNT(*) AS C FROM [M_Workflow] WHERE [WorkflowId] = ?' -Parameters @($WorkflowId)
        $msg = if ([int]$exists.Rows[0]['C'] -gt 0) {
            "Workflow '$WorkflowId' exists but has no active steps (IsActive / ValidFrom / ValidTo を確認してください)"
        } else {
            "Workflow not defined: '$WorkflowId' (M_Workflow に登録がありません)"
        }
        if (Get-Command -Name 'Write-AppLog' -ErrorAction SilentlyContinue) {
            Write-AppLog -Source 'WorkflowRunner' -Level 'ERROR' -Message $msg
        }
        throw $msg
    }

    foreach ($row in $steps.Rows) {
        $stepOrder  = [int]$row.StepOrder
        $actionName = [string]$row.ActionName
        $paramsJson = [string]$row.Parameters

        if (Get-Command -Name 'Write-AppLog' -ErrorAction SilentlyContinue) {
            Write-AppLog -Source 'WorkflowRunner' -Level 'INFO' `
                         -Message "Step $stepOrder : $actionName"
        }

        # Parameters JSON を hashtable に
        $params = @{}
        if (-not [string]::IsNullOrWhiteSpace($paramsJson)) {
            try {
                # PowerShell 5.1 では -AsHashtable が ConvertFrom-Json に無いので変換
                $obj = $paramsJson | ConvertFrom-Json
                foreach ($p in $obj.PSObject.Properties) {
                    $params[$p.Name] = $p.Value
                }
            } catch {
                throw "Failed to parse Parameters JSON at Step $stepOrder : $_"
            }
        }

        # Context を各ステップへ渡す (Action 間の受け渡しはこの hashtable 経由。同じオブジェクトなので積める)
        $params['Context'] = $Context

        # 関数の存在チェック
        $action = Get-Command -Name $actionName -ErrorAction SilentlyContinue
        if (-not $action) {
            throw "Action not found: '$actionName' at Step $stepOrder"
        }

        # 動的呼び出し
        try {
            & $actionName @params
        } catch {
            if (Get-Command -Name 'Write-AppLog' -ErrorAction SilentlyContinue) {
                Write-AppLog -Source 'WorkflowRunner' -Level 'ERROR' `
                             -Message "Step $stepOrder failed: $_"
            }
            throw "Step $stepOrder ($actionName) failed: $_"
        }
    }

    if (Get-Command -Name 'Write-AppLog' -ErrorAction SilentlyContinue) {
        Write-AppLog -Source 'WorkflowRunner' -Level 'INFO' `
                     -Message "Workflow complete: $WorkflowId"
    }
}

Export-ModuleMember -Function Invoke-Workflow
