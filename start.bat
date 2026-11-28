@echo off
chcp 65001 >nul
title MiniTeamCreate Server v1.0
cd /d "%~dp0"

if not exist "server.js" (
    echo [ERROR] server.js not found! Keep start.bat in the same folder as server.js.
    pause
    exit /b 1
)

where node >nul 2>nul
if errorlevel 1 (
    echo [ERROR] Node.js is not installed!
    echo Download Node.js LTS: https://nodejs.org/
    echo After installation, run start.bat again.
    echo.
    pause
    exit /b 1
)

echo Starting MiniTeamCreate Server...
node server.js
echo.
echo Server stopped.
pause