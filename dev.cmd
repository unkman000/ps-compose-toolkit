@echo off
setlocal
set BASE=%~dp0
if "%BASE:~-1%"=="\" set BASE=%BASE:~0,-1%

powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%BASE%\framework\scripts\main.ps1" ^
    -DbPath     "%BASE%\data\data.accdb" ^
    -SqlDir     "%BASE%\framework\sql" ^
    -FormsDir   "%BASE%\framework\forms" ^
    -ConfigPath "%BASE%\framework\config\app.config.json" ^
    -BaseDir    "%BASE%"
endlocal
