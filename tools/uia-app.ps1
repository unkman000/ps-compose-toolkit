# UIA driver for the WPF app (jobs combo / run button / status label / modal dialogs).
# Usage:
#   tools/uia-app.ps1 -Command list
#   tools/uia-app.ps1 -Command select -Value "<job title>"
#   tools/uia-app.ps1 -Command run
#   tools/uia-app.ps1 -Command status [-TimeoutSec 20]
#   tools/uia-app.ps1 -Command dismiss
param(
    [Parameter(Mandatory = $true)][ValidateSet('list', 'select', 'run', 'status', 'dismiss')][string]$Command,
    [string]$Value,
    [int]$TimeoutSec = 20,
    [int]$StableCount = 2
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

$p = Get-Process powershell -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowTitle -match 'WPF' } | Select-Object -First 1
if (-not $p) { Write-Output 'FAIL: app window not found (dev.cmd started?)'; exit 1 }

$root = [System.Windows.Automation.AutomationElement]::RootElement
$pidCond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ProcessIdProperty, $p.Id)

function Find-Aid([System.Windows.Automation.AutomationElement]$Root, [string]$Aid) {
    $cond = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::AutomationIdProperty, $Aid)
    return $Root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
}

$win = [System.Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle)
$liCond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::ListItem)

switch ($Command) {
    'list' {
        Write-Output ("window: " + $win.Current.Name)
        $cbo = Find-Aid $win 'cboJobs'
        $exp = $cbo.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern)
        $exp.Expand(); Start-Sleep -Milliseconds 800
        foreach ($it in $cbo.FindAll([System.Windows.Automation.TreeScope]::Descendants, $liCond)) {
            Write-Output ("job: " + $it.Current.Name)
        }
        $exp.Collapse()
    }
    'select' {
        if (-not $Value) { throw 'select requires -Value' }
        $cbo = Find-Aid $win 'cboJobs'
        $exp = $cbo.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern)
        $exp.Expand(); Start-Sleep -Milliseconds 800
        $hit = $null
        foreach ($it in $cbo.FindAll([System.Windows.Automation.TreeScope]::Descendants, $liCond)) {
            if ($it.Current.Name -eq $Value) { $hit = $it; break }
        }
        if (-not $hit) { throw ("job not found: " + $Value) }
        $hit.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
        Start-Sleep -Milliseconds 400
        $exp.Collapse()
        Write-Output ("selected: " + $Value)
    }
    'run' {
        $btn = Find-Aid $win 'btnRun'
        if (-not $btn.Current.IsEnabled) { Write-Output 'FAIL: btnRun is disabled'; exit 1 }
        $btn.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        Write-Output 'run clicked'
    }
    'status' {
        $aidS = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::AutomationIdProperty, 'lblStatus')
        $last = ''; $stable = 0; $i = 0
        while ($i -lt ([Math]::Max(1, [int]($TimeoutSec / 2)))) {
            Start-Sleep -Seconds 2; $i++
            $s = $win.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $aidS)
            if ($s) {
                $cur = $s.Current.Name
                if ($cur -ne $last) { $last = $cur; $stable = 0; Write-Output ("status[" + $i + "]: " + $cur) }
                else { $stable++; if ($stable -ge $StableCount) { break } }
            }
        }
        Write-Output ("final: " + $last)
    }
    'dismiss' {
        $btnCond = New-Object System.Windows.Automation.PropertyCondition(
            [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
            [System.Windows.Automation.ControlType]::Button)
        $mainName = $win.Current.Name
        foreach ($round in 1..5) {
            $wins = $root.FindAll([System.Windows.Automation.TreeScope]::Children, $pidCond)
            $extra = $null
            foreach ($w in $wins) { if ($w.Current.Name -ne $mainName) { $extra = $w; break } }
            if (-not $extra) { break }
            Write-Output ("dialog: " + $extra.Current.Name)
            foreach ($b in $extra.FindAll([System.Windows.Automation.TreeScope]::Descendants, $btnCond)) {
                try { $b.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); break }
                catch { Write-Output ('  skip button (not invokable): ' + $_.Exception.Message) }
            }
            Start-Sleep -Milliseconds 600
        }
        Write-Output 'dismiss done'
    }
}
