@echo off
setlocal

set MSBUILD=
if exist "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\MSBuild.exe" (
    set MSBUILD=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\MSBuild.exe
)
for %%E in (Enterprise Professional Community BuildTools) do (
    if exist "C:\Program Files\Microsoft Visual Studio\2022\%%E\MSBuild\Current\Bin\MSBuild.exe" (
        set MSBUILD=C:\Program Files\Microsoft Visual Studio\2022\%%E\MSBuild\Current\Bin\MSBuild.exe
    )
)
if "%MSBUILD%"=="" (
    echo [ERROR] MSBuild.exe not found.
    exit /b 1
)

echo Using MSBUILD: %MSBUILD%
"%MSBUILD%" MyApp.csproj /nologo /t:Pack /p:Configuration=Release /v:minimal
if errorlevel 1 (
    echo [ERROR] Pack failed.
    exit /b 1
)
echo === Pack succeeded ===
rem 配布スコープの MANIFEST.json を生成し、ZIP に同梱する(apply.ps1 の期待一覧を ZIP 内容と一致させる)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\new-dist-manifest.ps1" -RepoRoot "%~dp0."
if errorlevel 1 (
    echo [ERROR] dist MANIFEST generation failed.
    exit /b 1
)
for /f "tokens=*" %%i in ('dir /b dist\*.zip 2^>nul') do echo Output: dist\%%i
endlocal
