@echo off
setlocal
echo Cleaning build outputs...
if exist bin   rmdir /s /q bin
if exist obj   rmdir /s /q obj
if exist dist  rmdir /s /q dist
if exist Launcher.exe del /q Launcher.exe
if exist launcher.log del /q launcher.log
if exist main_ps.log  del /q main_ps.log
echo Done.
endlocal
