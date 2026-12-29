# uia-inspect.ps1 - UIA コントロールツリーのダンプ(RPA 作成補助ツール)
# 使い方:
#   tools/uia-inspect.ps1 -ProcessName notepad          # プロセス名で探す(メインウィンドウ)
#   tools/uia-inspect.ps1 -Title '業務メニュー'          # タイトル部分一致
#   tools/uia-inspect.ps1 -ProcessName notepad -Depth 6 -Patterns
# 出力: ControlType | AutomationId | Name | (Patterns 指定時は利用可能パターン)
# 対象が見つからない場合は候補一覧(全トップレベルウィンドウ)を出して終了 1。
param(
    [string]$ProcessName,
    [string]$Title,
    [int]$Depth = 5,
    [switch]$Patterns
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

$root = [System.Windows.Automation.AutomationElement]::RootElement

function Show-Candidates {
    # 未検出時に候補を出す(プロセス未検出とタイトル未検出で共通)
    param([string]$Reason)
    Write-Host ("target not found: " + $Reason + ". top-level windows:")
    foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
        Write-Host ("  pid=" + $w.Current.ProcessId + "  [" + $w.Current.ControlType.ProgrammaticName + "]  " + $w.Current.Name)
    }
}

$win = $null
if ($ProcessName) {
    $proc = Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    if (-not $proc) {
        Show-Candidates -Reason ("process '" + $ProcessName + "' not found or has no main window")
        exit 1
    }
    $cond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ProcessIdProperty, $proc.Id)
    $win = $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $cond)
    if (-not $win) { Show-Candidates -Reason ("pid " + $proc.Id + " has no UIA window"); exit 1 }
} elseif ($Title) {
    # PropertyCondition は完全一致のため、部分一致は列挙して絞り込む(説明どおりの使い方を可能にする)
    foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
        if ($w.Current.Name -like ("*" + $Title + "*")) { $win = $w; break }
    }
    if (-not $win) { Show-Candidates -Reason ("title containing '" + $Title + "' not found"); exit 1 }
} else {
    throw 'specify -ProcessName or -Title'
}
Write-Host ("window: " + $win.Current.Name + "  (pid=" + $win.Current.ProcessId + ", class=" + $win.Current.ClassName + ")")

function Walk {
    param($Element, [int]$Level)
    if ($Level -gt $Depth) { return }
    $ct = $Element.Current.ControlType.ProgrammaticName -replace '^ControlType\.', ''
    $aid = $Element.Current.AutomationId
    $nm = $Element.Current.Name
    if ($nm) { $nm = $nm.Substring(0, [Math]::Min(60, $nm.Length)) }
    $line = ('  ' * $Level) + "[$ct] id=[$aid] name=[$nm]"
    if ($Patterns) {
        $pats = @()
        foreach ($pi in $Element.GetSupportedPatterns()) { $pats += ($pi.ProgrammaticName -replace 'PatternIdentifier$', '') }
        $line += '  {' + ($pats -join ',') + '}'
    }
    Write-Host $line
    foreach ($c in $Element.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
        Walk -Element $c -Level ($Level + 1)
    }
}
Walk -Element $win -Level 0
