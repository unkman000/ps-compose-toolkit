# list ALL top-level windows of the app process (any name)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient
$root = [System.Windows.Automation.AutomationElement]::RootElement
$app = Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -like '*業務メニュー*' } | Select-Object -First 1
if (-not $app) { $app = Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID } | Select-Object -First 1 }
"target pid: $($app.Id)  MainWindowTitle: '$($app.MainWindowTitle)'"
$cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $app.Id)
foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)) {
    "TOP: '{0}' class={1} offscreen={2}" -f $w.Current.Name, $w.Current.ClassName, $w.Current.IsOffscreen
}
