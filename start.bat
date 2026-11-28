@echo off
chcp 65001 >nul
title MiniTeamCreate Server v1.0
cd /d "%~dp0"

where node >nul 2>nul
if errorlevel 1 (
    echo [ERROR] Node.js не найден / Node.js is not installed!
    echo Скачайте и установите Node.js LTS: https://nodejs.org/
    echo После установки перезапустите start.bat.
    echo.
    pause
    exit /b 1
)

echo Запуск MiniTeamCreate Server...
node server.js
echo.
echo Сервер остановлен.
pause
