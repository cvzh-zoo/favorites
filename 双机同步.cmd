@echo off
chcp 65001 >nul
rem 末尾加个 . 是必须的：%~dp0 自带结尾反斜杠，cd "C:\路径\" 会被 cmd 当成转义而失败
cd /d "%~dp0."

if not exist ".machine" (
    echo.
    echo   First run on this machine - setting it up...
    echo.
    powershell -NoProfile -ExecutionPolicy Bypass -File "tools\setup-machine.ps1"
    if errorlevel 1 (
        echo.
        echo   Setup failed.
        pause
        exit /b 1
    )
    echo.
)

powershell -NoProfile -ExecutionPolicy Bypass -File "tools\sync.ps1" %*

echo.
pause
