# uia-inspect.ps1 - UIA コントロールツリーのダンプ(RPA 作成補助ツール)
# 使い方:
#   tools/uia-inspect.ps1 -ProcessName notepad          # プロセス名で探す
#   tools/uia-inspect.ps1 -Title '業務メニュー'          # タイトル部分一致
#   tools/uia-inspect.ps1 -ProcessName notepad -Depth 6 -Patterns
# 出力: ControlType | AutomationId | Name | (Patterns 指定時は利用可能パターン)
# 対象ウィンドウが見つからない場合は候補一覧(全トップレベルウィンドウ)を出して終了 1。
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
$cond = $null
if ($ProcessName) {
    $proc = Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    if (-not $proc) { throw "process not found (or no main window): $ProcessName" }
    $cond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ProcessIdProperty, $proc.Id)
} elseif ($Title) {
    $cond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::NameProperty, $Title)
} else {
    throw 'specify -ProcessName or -Title'
}
$win = $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $cond)
if (-not $win) {
    Write-Host 'target not found. top-level windows:'
    foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
        Write-Host ("  pid=" + $w.Current.ProcessId + "  [" + $w.Current.ControlType.ProgrammaticName + "]  " + $w.Current.Name)
    }
    exit 1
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
