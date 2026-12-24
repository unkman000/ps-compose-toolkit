# drive the running 業務メニュー window via UIAutomation: click 実行, then dump control states
# run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\check-gui.ps1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

$root = [System.Windows.Automation.AutomationElement]::RootElement
$winCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, '業務メニュー (WPF)')
$win = $root.FindFirst([System.Windows.Automation.TreeScope]::Children, $winCond)
if (-not $win) { throw 'window not found: 業務メニュー (WPF)' }
"window found: $($win.Current.Name)"

$btnCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, '実行')
$btn = $win.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $btnCond)
if (-not $btn) { throw 'button not found: 実行' }
$btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
"clicked: 実行"
Start-Sleep -Seconds 4

"--- controls after run ---"
$all = $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
foreach ($e in $all) {
    $n = $e.Current.Name
    if ($n) { "{0}: {1}" -f $e.Current.ControlType.ProgrammaticName, $n }
}
