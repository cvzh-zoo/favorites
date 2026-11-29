@echo off
setlocal
cd /d "%~dp0"
title favorites - local site

rem ------------------------------------------------------------------
rem Pick an interpreter: prefer Python, fall back to Node.
rem   site-server.py  = Python version (stdlib only)
rem   serve.mjs       = Node version   (same behaviour)
rem The Node version exists because some machines have no Python at all,
rem and build.mjs already needs Node anyway.
rem ------------------------------------------------------------------
set "SERVER="
set "PY=python"
where python >nul 2>nul || set "PY=py"
where %PY% >nul 2>nul && set "SERVER=%PY% "%~dp0site-server.py""
if not defined SERVER where node >nul 2>nul && set "SERVER=node "%~dp0serve.mjs""

if not defined SERVER (
    echo.
    echo  Neither Python nor Node.js was found on this machine.
    echo  Install one of them, then run this file again:
    echo    Python : https://www.python.org/downloads/windows/
    echo    Node.js: https://nodejs.org/
    echo.
    pause
    exit /b 4
)

echo.
echo  Starting local server at http://127.0.0.1:8000/
echo  The browser opens automatically once the server is ready.
echo  Close this window to stop the server.
echo  Edit nav.json / site-config.json, then refresh the browser.
echo  (the local server sends no-store headers, so a normal refresh is enough.)
echo.
%SERVER% 8000 --open
if errorlevel 3 goto port_taken
if errorlevel 2 goto already_running
echo.
echo  Server stopped.
pause
exit /b 0

:already_running
echo.
echo  This site is already running in another window. Browser opened.
pause
exit /b 0

:port_taken
echo.
echo  Port 8000 is used by another program. Close that program first,
echo  or run the server with a different port, for example 8100.
pause
exit /b 1
