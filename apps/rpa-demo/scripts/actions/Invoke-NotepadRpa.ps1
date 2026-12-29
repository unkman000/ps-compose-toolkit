# apps/rpa-demo/scripts/actions/Invoke-NotepadRpa.ps1
# Workflow Action: UIA による外部アプリ(メモ帳)自動操作の実証。
# 目的: 「プラットフォームから外部アプリを操作できる」ことの実測(採否判断は results/uia-rpa-spike.json)。
# 実装方針: モジュール化はしない(実証フェーズ)。ヘルパーはアクション内のネスト関数とする。
# 学習(実測): Win11 のメモ帳は MSIX アプリで、起動元プロセスとウィンドウ保持プロセスが異なる。
#   そのため pid ベースの探索は使えず、「既存を全終了→起動→クラス名でウィンドウを UIA 探索」が定石。
function global:Invoke-NotepadRpa {
    <#
    .SYNOPSIS
        メモ帳を起動し、UIA ValuePattern で文字を設定→読み返し→一致確認→後片付け
    .EXAMPLE
        Invoke-NotepadRpa -Context $ctx
    #>
    param([hashtable]$Context = @{})

    # --- ネストヘルパー(UIA 最小セット: 実証に必要な分だけ) ---
    function Get-RpaNotepadWindow {
        # クラス名 'Notepad' のトップレベルウィンドウを探す(ロケール非依存)
        $root = [System.Windows.Automation.AutomationElement]::RootElement
        $cond = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'Notepad')
        return $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $cond)
    }
    function Get-RpaTextTarget($Window) {
        # 編集領域: 新メモ帳=Document、クラシック=Edit。ロケール非依存にするため ControlType で探す
        foreach ($ct in 'Document', 'Edit') {
            $ctc = New-Object System.Windows.Automation.PropertyCondition(
                [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
                [System.Windows.Automation.ControlType]::$ct)
            $el = $Window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $ctc)
            if ($el) { return $el }
        }
        return $null
    }

    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes

    $text = 'RPA spike from ps-compose-toolkit ({0:yyyy-MM-dd HH:mm:ss})' -f (Get-Date)
    try {
        # 1) クリーンな起点: 既存メモ帳を全て終了(Win11 メモ帳は既存インスタンスへ委譲するため)
        Get-Process -Name notepad -ErrorAction SilentlyContinue | Stop-Process -Force
        Start-Sleep -Milliseconds 800

        # 2) 起動(戻り値の pid はウィンドウ保持と異なるため使わない。ウィンドウは UIA で class 探索)
        Start-Process -FilePath 'notepad.exe' | Out-Null
        $deadline = (Get-Date).AddSeconds(15)
        $win = $null
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 300
            $win = Get-RpaNotepadWindow
            if ($win) { break }
        }
        if (-not $win) { throw 'notepad window not found in 15s' }
        Write-Host ("[rpa-demo] window: " + $win.Current.Name + " (pid=" + $win.Current.ProcessId + ")")

        # 3) 編集領域を UIA で特定して ValuePattern で書き込み
        $target = Get-RpaTextTarget $win
        if (-not $target) { throw 'text target (Document/Edit) not found' }
        $vp = $target.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
        $vp.SetValue($text)

        # 4) 読み返して一致確認(RPA の基本サイクル: 書いて読めること)
        $back = $vp.Current.Value
        if ($back -ne $text) { throw "value mismatch: wrote '$text' read '$back'" }
        Write-AppLog -Source 'Invoke-NotepadRpa' -Level 'INFO' -Message ("notepad driven ok: " + $text)
        Write-Host ("[rpa-demo] wrote+read back: $text")

        $msg = "RPA OK (メモ帳 {0} 文字を書き込み・読み返し一致)" -f $text.Length
    }
    finally {
        # 5) 後片付け: 保存確認ダイアログを出さないよう強制終了(実証用途のため内容は保存しない)
        Get-Process -Name notepad -ErrorAction SilentlyContinue | Stop-Process -Force
        Write-AppLog -Source 'Invoke-NotepadRpa' -Level 'INFO' -Message 'notepad cleanup done'
    }

    $msg
}
