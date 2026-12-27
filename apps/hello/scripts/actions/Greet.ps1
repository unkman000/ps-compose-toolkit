# apps/hello/scripts/actions/Greet.ps1 - 最小例: 1ステップのWorkflow Action
# 呼び出し経路: app.json -> workflowId -> WorkflowRunner -> Greet (グローバル関数)
function global:Greet {
    <#
    .SYNOPSIS
        最小例: 挨拶文字列をログ記録し、ステータス表示用の文字列を返す
    .EXAMPLE
        Greet -Context $ctx
    #>
    param([hashtable]$Context = @{})
    $msg = ("こんにちは ({0:yyyy-MM-dd})" -f (Get-Date))
    Write-AppLog -Source 'Greet' -Level 'INFO' -Message $msg
    $msg
}
