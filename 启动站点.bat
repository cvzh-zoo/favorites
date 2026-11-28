@echo off
setlocal
cd /d "%~dp0"
title favorites - local site
set "PY=python"
where python >nul 2>nul || set "PY=py"
echo.
echo  Starting local server at http://127.0.0.1:8000/
echo  The browser opens automatically once the server is ready.
echo  Close this window to stop the server.
echo  Edit nav.json / site-config.json, then refresh the browser.
echo  (site-server.py sends no-store headers, so a normal refresh is enough.)
echo.
%PY% "%~dp0site-server.py" 8000 --open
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
echo  or run site-server.py with a different port, for example 8100.
pause
exit /b 1
