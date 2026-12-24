function global:OnSaveSettings {
    param($Form, $Controls, $Sender, $EventArgs)
    try {
        $config = [ordered]@{}
        foreach ($name in $Controls.Keys) {
            $c = $Controls[$name]
            $bind = $null
            if ($c.Tag -is [hashtable]) { $bind = $c.Tag.Bind }
            if ($bind) { $config[[string]$bind] = Get-ControlValue -Control $c }
        }
        $configPath = $global:ConfigPath
        $configDir = Split-Path -Path $configPath -Parent
        if (-not (Test-Path -LiteralPath $configDir)) {
            New-Item -ItemType Directory -Path $configDir -Force | Out-Null
        }
        ($config | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $configPath -Encoding UTF8
        [System.Windows.MessageBox]::Show("設定を保存しました。`n$configPath", "保存完了")
        $Form.DialogResult = $true
        $Form.Close()
    } catch {
        [System.Windows.MessageBox]::Show("保存エラー:`n$_", "Error")
    }
}

function global:OnCancelSettings {
    param($Form, $Controls, $Sender, $EventArgs)
    $Form.DialogResult = $false
    $Form.Close()
}

function global:Load-SettingsToForm {
    param($Form, $Controls)
    $configPath = $global:ConfigPath
    if (-not (Test-Path -LiteralPath $configPath)) { return }
    $cfg = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($name in $Controls.Keys) {
        $c = $Controls[$name]
        if ($c.Tag -is [hashtable] -and $c.Tag.Bind) {
            $bind = [string]$c.Tag.Bind
            if ($cfg.PSObject.Properties.Name -contains $bind) {
                Set-ControlValue -Control $c -Value $cfg.$bind
            }
        }
    }
}
