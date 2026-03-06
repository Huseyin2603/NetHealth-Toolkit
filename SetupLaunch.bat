@echo off
title NetHealth-Toolkit Otomatik Baslatici (Auto-Run)
color 0A

echo ==================================================
echo   NetHealth-Toolkit Baslangic Yoneticisi
echo ==================================================
echo.

:: 1. Yonetici Haklari Kontrolu
net session >/dev/null 2>&1
if %errorLevel% NEQ 0 (
    echo [!] Bu script yonetici haklari gerektirir.
    echo Lutfen sag tiklayip "Yonetici Olarak Calistir" deyin.
    pause
    exit /b 1
)

:: 2. Dizin Ayarlari
set WORKDIR=%~dp0
cd /d "%WORKDIR%"

echo [*] Calisma dizini: %WORKDIR%
echo [*] Logs klasoru kontrol ediliyor...
if not exist "logs" mkdir logs

:: 3. Arka Planda Flask Sunucusunu (Web Arayuzu) Baslat
echo [+] Flask Sunucusu (Web Paneli) baslatiliyor...
start /b "NetHealth Web" cmd /c "python web\app.py >> logs\system.log 2>&1"

:: 4. Arka Planda Powershell Tarayicisini Baslat
echo [+] PowerShell Ag Tarayicisi baslatiliyor...
start /b "NetHealth Scanner" powershell.exe -ExecutionPolicy Bypass -NoProfile -WindowStyle Hidden -File "%WORKDIR%Scanner.ps1" >> logs\system.log 2>&1

echo.
echo [OK] NetHealth arka planda calisiyor!
echo [OK] Web arayuzune ulasmak icin: http://127.0.0.1:5000
echo.
echo [*] Hatalar ve uyarilar logs\system.log dosyasina kaydedilecektir.
echo ==================================================
pause
