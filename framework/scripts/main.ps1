# scripts/main.ps1 (WPF版 - v0.0.7)
# v0.0.7 変更:
#   - PSModulePath: lib → modules
#   - BaseDir パラメータ追加 (Launcher.exe / dev.cmd から受け取る)
#   - WorkflowRunner.psm1 を追加読込
param(
    [Parameter(Mandatory=$true)][string]$DbPath,
    [Parameter(Mandatory=$true)][string]$SqlDir,
    [Parameter(Mandatory=$true)][string]$FormsDir,
    [Parameter(Mandatory=$true)][string]$ConfigPath,
    [string]$BaseDir = $null,
    [string]$AppsDir = $null   # v0.0.8: Launcher.cs が既に渡していた(潜在バグ fix)
)

$ErrorActionPreference = 'Stop'

# BaseDir が未指定なら ConfigPath から推定
# 新構造: framework/config/app.config.json -> 3階層上が BaseDir
if (-not $BaseDir) {
    $BaseDir = Split-Path $ConfigPath -Parent | Split-Path -Parent | Split-Path -Parent
}

# --- ログ ---
$global:PsLogPath = Join-Path $BaseDir 'main_ps.log'
function global:Write-PsLog([string]$msg) {
    try {
        $line = "{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $msg
        Add-Content -LiteralPath $global:PsLogPath -Value $line -Encoding UTF8
    } catch { Write-Verbose ("log write failed: " + $_.Exception.Message) }
}
try { Set-Content -LiteralPath $global:PsLogPath -Value '' -Encoding UTF8 } catch { Write-Verbose ("log truncate failed: " + $_.Exception.Message) }

Write-PsLog "=== main.ps1 (WPF) start ==="
Write-PsLog "PSVersion      = $($PSVersionTable.PSVersion)"
Write-PsLog "ApartmentState = $([System.Threading.Thread]::CurrentThread.GetApartmentState())"
Write-PsLog "BaseDir        = $BaseDir"

try {
    Write-PsLog "Loading WPF assemblies..."
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    Add-Type -AssemblyName System.Xaml
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Write-PsLog "Assemblies loaded."

    $libDir = Join-Path $PSScriptRoot 'modules'   # v0.0.7: lib → modules
    if (-not (Test-Path -LiteralPath $libDir)) {
        throw "modules directory not found: $libDir"
    }

    Import-Module (Join-Path $libDir 'AccessDb.psm1')        -Force -Global
    Import-Module (Join-Path $libDir 'SqlLoader.psm1')       -Force -Global
    Import-Module (Join-Path $libDir 'FolderPicker.psm1')    -Force -Global
    Import-Module (Join-Path $libDir 'WpfBuilder.psm1')      -Force -Global
    Import-Module (Join-Path $libDir 'WorkflowRunner.psm1')  -Force -Global   # v0.0.7 新規
    Import-Module (Join-Path $libDir 'FileIo.psm1')          -Force -Global   # v0.0.8: 取込/出力
    Import-Module (Join-Path $libDir 'Logger.psm1')          -Force -Global   # v0.0.8: 業務ログ
    Import-Module (Join-Path $libDir 'AppLoader.psm1')       -Force -Global   # v0.0.8: apps/<name> 動的読込
    Import-Module (Join-Path $libDir 'UiaRpa.psm1')          -Force -Global   # 0.3.0: UiA ヘルパー(RPA/外部アプリ自動操作)
    Write-PsLog "Modules loaded."

    $global:BaseDir    = $BaseDir
    $global:DbPath     = $DbPath
    $global:SqlDir     = $SqlDir
    $global:FormsDir   = $FormsDir
    $global:ConfigPath = $ConfigPath
    $global:Cn         = $null

    # v0.0.8: apps/<name> 読込 + DBスキーマ同期 + 永続接続
    if (-not $AppsDir) { $AppsDir = Join-Path $BaseDir 'apps' }
    $global:AppsDir = $AppsDir
    Import-Apps -AppsDir $AppsDir | Out-Null
    Initialize-Store -DbPath $DbPath -AppJson (Get-MergedTables) | Out-Null
    $global:Cn = New-AccessConnection -DbPath $DbPath
    Sync-Workflows -Connection $global:Cn | Out-Null   # v0.0.9: app.json workflows → M_Workflow/M_WorkflowStep 同期
    Write-PsLog "Apps loaded ($($global:Apps.Count)), store initialized."

    $mainJson = Join-Path $FormsDir 'main.json'
    if (-not (Test-Path -LiteralPath $mainJson)) {
        throw "main.json not found: $mainJson"
    }

    $mainWindow = New-FormFromJson -JsonPath $mainJson -HandlersDir $FormsDir
    Write-PsLog "Main window created. ShowDialog..."
    [void]$mainWindow.ShowDialog()
    Write-PsLog "ShowDialog returned."
}
catch {
    Write-PsLog "[ERROR] $($_.Exception.GetType().FullName): $($_.Exception.Message)"
    Write-PsLog "  At: $($_.InvocationInfo.PositionMessage)"
    try {
        [System.Windows.MessageBox]::Show(
            "main.ps1 error:`n$($_.Exception.Message)`n`nSee main_ps.log",
            "PS Error")
    } catch { Write-Verbose ("messagebox failed: " + $_.Exception.Message) }
    throw
}
finally {
    if ($null -ne $global:Cn) {
        try { $global:Cn.Close() } catch { Write-Verbose ("cn close failed: " + $_.Exception.Message) }
    }
    Write-PsLog "=== main.ps1 end ==="
}
