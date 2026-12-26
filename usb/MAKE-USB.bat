@echo off
REM ============================================================
REM  TRINITY LINUX - USB stick maker (launcher)
REM  Downloads the Trinity repo, then hands off to the
REM  PowerShell builder (usb\build-stick.ps1) that asks the
REM  questions, downloads the stock Kali ISO, formats the
REM  stick you pick, and lays down the self-installing build.
REM  Optional: put an OpenClaw tarball in a "payload" folder
REM  next to this file before running - it rides the stick.
REM
REM  First thing this file does is relaunch itself from TEMP:
REM  cmd reads batch files live off the disk, so if this file
REM  sat on the very drive being formatted, the format would
REM  delete the script out from under its own run. (Learned
REM  the hard way, 2026-12-26.) The original folder is passed
REM  along through a small text file so the payload pickup
REM  still looks beside the file you double-clicked.
REM ============================================================
if /i "%~f0"=="%TEMP%\MAKE-USB-run.bat" goto elevated
copy /y "%~f0" "%TEMP%\MAKE-USB-run.bat" >nul
> "%TEMP%\trinity-kitdir.txt" echo %~dp0.
"%TEMP%\MAKE-USB-run.bat"
exit /b
:elevated
net session >nul 2>&1
if %errorlevel% neq 0 goto elevate
goto main
:elevate
echo Asking for administrator rights - formatting a USB drive
echo needs them. Click Yes on the Windows prompt.
powershell -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b
:main
set "ORIGDIR=%~dp0."
if exist "%TEMP%\trinity-kitdir.txt" set /p ORIGDIR=<"%TEMP%\trinity-kitdir.txt"
set "KIT=%TEMP%\trinity-usb-kit"
if exist "%KIT%" rmdir /s /q "%KIT%"
mkdir "%KIT%"
echo Downloading the Trinity files...
curl.exe -L -o "%KIT%\repo.zip" https://github.com/fixxxxer101/Trinity-Linux/archive/refs/heads/main.zip
if %errorlevel% neq 0 goto fail
powershell -Command "Expand-Archive -Path '%KIT%\repo.zip' -DestinationPath '%KIT%' -Force"
if %errorlevel% neq 0 goto fail
powershell -ExecutionPolicy Bypass -File "%KIT%\Trinity-Linux-main\usb\build-stick.ps1" -KitDir "%ORIGDIR%"
if %errorlevel% neq 0 goto fail
echo.
pause
exit /b 0
:fail
echo.
echo Something failed - the message above says what. Nothing
echo was installed anywhere; if the stick was picked already it
echo may be half-built, so just run this again to redo it.
pause
exit /b 1
