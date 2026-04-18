@echo off
setlocal EnableExtensions EnableDelayedExpansion

:: ========= CONFIG (edit if you want to pre-seed SMB creds) =========
set SERVER_IP=192.168.88.200
set SERVER_USER=MINECLUB-SRV\admin
set SERVER_PASS=collapso
:: Leave SERVER_USER/SERVER_PASS blank to skip saving creds

:: ========= Locate source (USB) =========
set "SCRIPT_NAME=MCBackupUtility.ps1"
set "SRC_DIR=%~dp0"
if not exist "%SRC_DIR%%SCRIPT_NAME%" (
  echo [ERROR] Could not find "%SCRIPT_NAME%" in "%SRC_DIR%".
  echo Place this .bat file in the same folder as %SCRIPT_NAME% and run again.
  pause
  exit /b 1
)

rem (LOG_DIR will be created after TARGET_DIR is finalized)

:: ========= Init installer log on USB (source) =========
set "USB_LOG_DIR=%SRC_DIR%logs"
mkdir "%USB_LOG_DIR%" >nul 2>&1
for /f %%A in ('powershell -NoProfile -Command "(Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')"') do set "TS=%%A"
set "INSTALL_LOG=%USB_LOG_DIR%\installer_%TS%.log"
echo 1. Starting >"%INSTALL_LOG%"
echo 1. Starting
echo 1a. SRC_DIR=%SRC_DIR% >>"%INSTALL_LOG%"
if exist "%SRC_DIR%%SCRIPT_NAME%" (
  echo 1b. Found script: %SRC_DIR%%SCRIPT_NAME% >>"%INSTALL_LOG%"
) else (
  echo 1b. ERROR: Script not found at %SRC_DIR%%SCRIPT_NAME% >>"%INSTALL_LOG%"
)

:: ========= Choose install directory (admin -> C:\MineClub, else -> user/profile fallbacks) =========
set "IS_ADMIN=0"
net session >nul 2>&1 && set "IS_ADMIN=1"
if "%IS_ADMIN%"=="1" (
  set "TRY1=C:\MineClub"
  echo 2. Admin=Yes >>"%INSTALL_LOG%"
  echo 2. Admin=Yes
) else (
  set "TRY1=%USERPROFILE%\MineClub"
  echo 2. Admin=No >>"%INSTALL_LOG%"
  echo 2. Admin=No
)
set "TRY2=%LOCALAPPDATA%\MineClub"
set "TRY3=%PUBLIC%\MineClub"
set "TRY4=%ProgramData%\MineClub"
set "TRY5=%TEMP%\MineClub"
set "TRY6=%SRC_DIR%MineClub"

call :TryInstallDir "%TRY1%"
if not defined TARGET_DIR call :TryInstallDir "%TRY2%"
if not defined TARGET_DIR call :TryInstallDir "%TRY3%"
if not defined TARGET_DIR call :TryInstallDir "%TRY4%"
if not defined TARGET_DIR call :TryInstallDir "%TRY5%"
if not defined TARGET_DIR call :TryInstallDir "%TRY6%"

if not defined TARGET_DIR (
  echo 2. ERROR: Could not create any install folder. >>"%INSTALL_LOG%"
  echo [ERROR] Could not create any install folder. Tried: %TRY1% ; %TRY2% ; %TRY3% ; %TRY4% ; %TRY5% ; %TRY6%
  pause
  exit /b 1
)

echo 2b. Selected install folder: %TARGET_DIR% >>"%INSTALL_LOG%"
echo 2b. Selected install folder: %TARGET_DIR%

set "LOG_DIR=%TARGET_DIR%\Logs"
mkdir "%LOG_DIR%" >nul 2>&1

:: ========= Copy script =========
echo 3. About to copy: "%SRC_DIR%%SCRIPT_NAME%" -> "%TARGET_DIR%\%SCRIPT_NAME%" >>"%INSTALL_LOG%"
copy /Y "%SRC_DIR%%SCRIPT_NAME%" "%TARGET_DIR%\%SCRIPT_NAME%" >nul
if errorlevel 1 (
  echo [ERROR] Failed to copy %SCRIPT_NAME% to "%TARGET_DIR%".
  echo ERROR copying script to %TARGET_DIR% >>"%INSTALL_LOG%"
  pause
  exit /b 1
)
echo 3. Copied script to %TARGET_DIR% >>"%INSTALL_LOG%"
echo 3. Copied script to %TARGET_DIR%

:: ========= Ensure saves folder exists for current user =========
set "SAVES_DIR=%APPDATA%\.minecraft\saves"
powershell -NoProfile -Command "New-Item -ItemType Directory -Force -Path '%SAVES_DIR%' | Out-Null" 1>>"%INSTALL_LOG%" 2>>&1
echo 4. Ensured saves folder: %SAVES_DIR% >>"%INSTALL_LOG%"
echo 4. Ensured saves folder: %SAVES_DIR%

:: ========= Unblock the script (remove download marker) =========
powershell -NoProfile -Command "Unblock-File -LiteralPath '%TARGET_DIR%\%SCRIPT_NAME%'" 1>>"%INSTALL_LOG%" 2>>&1
echo 5. Unblocked script: %TARGET_DIR%\%SCRIPT_NAME% >>"%INSTALL_LOG%"
echo 5. Unblocked script.

:: ========= Create NORMAL .cmd launcher =========
set "SHORTCUT_NORMAL_CMD=%USERPROFILE%\Desktop\MineClub Backup & Fetch (Start).cmd"
(
  echo @echo off
  echo setlocal
  echo rem Ensure we start in the install folder
  echo cd /d "%TARGET_DIR%"
  echo rem Launch PowerShell with WinForms-friendly STA and policy bypass
  echo powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -STA -File "%TARGET_DIR%\%SCRIPT_NAME%"
  echo rem If anything failed, keep the window open so the user can read it
  echo if errorlevel 1 ^(echo [ERROR] Exit code %%ERRORLEVEL%% ^&^& pause^)
  echo endlocal
) > "%SHORTCUT_NORMAL_CMD%"
if exist "%SHORTCUT_NORMAL_CMD%" (
  echo [OK] Normal launcher created: %SHORTCUT_NORMAL_CMD%
  echo 6a. Normal launcher created: %SHORTCUT_NORMAL_CMD% >>"%INSTALL_LOG%"
) else (
  echo [WARN] Could not create normal launcher at: %SHORTCUT_NORMAL_CMD%
  echo 6a. WARNING creating normal launcher >>"%INSTALL_LOG%"
)

:: ========= Create Desktop shortcut that runs the NORMAL .cmd =========
set "SHORTCUT_NAME=MineClub Backup & Fetch.lnk"
set "SHORTCUT_PATH=%USERPROFILE%\Desktop\%SHORTCUT_NAME%"

powershell -NoProfile -Command ^
  "$W = New-Object -ComObject WScript.Shell; " ^
  "$S = $W.CreateShortcut('%SHORTCUT_PATH%'); " ^
  "$S.TargetPath = '%SHORTCUT_NORMAL_CMD%'; " ^
  "$S.WorkingDirectory = '%TARGET_DIR%'; " ^
  "$S.IconLocation = 'shell32.dll,167'; " ^
  "$S.WindowStyle = 1; " ^
  "$S.Save()" 1>>"%INSTALL_LOG%" 2>>&1

if exist "%SHORTCUT_PATH%" (
  echo [OK] Desktop shortcut created: %SHORTCUT_PATH%
  echo 6b. Shortcut created: %SHORTCUT_PATH% >>"%INSTALL_LOG%"
) else (
  echo [WARN] Could not create desktop shortcut. Use: "%SHORTCUT_NORMAL_CMD%"
  echo 6b. WARNING creating shortcut >>"%INSTALL_LOG%"
)

:: Define debug launcher paths (used below)
set "SHORTCUT_DEBUG=%USERPROFILE%\Desktop\MineClub Backup & Fetch (Debug).cmd"
set "SHORTCUT_DEBUG_USB=%SRC_DIR%MineClub Backup & Fetch (Debug).cmd"

:: Always create a DEBUG launcher that captures console output to the install Logs and pauses
(echo @echo off) > "%SHORTCUT_DEBUG%"
(echo setlocal) >> "%SHORTCUT_DEBUG%"
(echo set "LOGDIR=%TARGET_DIR%\Logs") >> "%SHORTCUT_DEBUG%"
(echo if not exist "%%LOGDIR%%" mkdir "%%LOGDIR%%" ^>nul 2^>^&1) >> "%SHORTCUT_DEBUG%"
(echo echo Starting at %%DATE%% %%TIME%% ^> "%%LOGDIR%%\startup_console.log") >> "%SHORTCUT_DEBUG%"
(echo powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -STA -File "%TARGET_DIR%\%SCRIPT_NAME%" 1^>^>"%%LOGDIR%%\startup_console.log" 2^>^>^&1) >> "%SHORTCUT_DEBUG%"
(echo echo Exit code %%ERRORLEVEL%% ^>^> "%%LOGDIR%%\startup_console.log") >> "%SHORTCUT_DEBUG%"
(echo pause) >> "%SHORTCUT_DEBUG%"
(echo endlocal) >> "%SHORTCUT_DEBUG%"
if exist "%SHORTCUT_DEBUG%" (
  echo 6b. Created debug launcher: %SHORTCUT_DEBUG% >>"%INSTALL_LOG%"
  echo 6b. Created debug launcher: %SHORTCUT_DEBUG%
) else (
  echo 6b. WARNING creating debug launcher. >>"%INSTALL_LOG%"
)

:: Also drop a copy of the Debug launcher onto the USB stick for manual copy
(echo @echo off) > "%SHORTCUT_DEBUG_USB%"
(echo setlocal) >> "%SHORTCUT_DEBUG_USB%"
(echo set "LOGDIR=%TARGET_DIR%\Logs") >> "%SHORTCUT_DEBUG_USB%"
(echo if not exist "%%LOGDIR%%" mkdir "%%LOGDIR%%" ^>nul 2^>^&1) >> "%SHORTCUT_DEBUG_USB%"
(echo echo Starting at %%DATE%% %%TIME%% ^> "%%LOGDIR%%\startup_console.log") >> "%SHORTCUT_DEBUG_USB%"
(echo powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -STA -File "%TARGET_DIR%\%SCRIPT_NAME%" 1^>^>"%%LOGDIR%%\startup_console.log" 2^>^>^&1) >> "%SHORTCUT_DEBUG_USB%"
(echo echo Exit code %%ERRORLEVEL%% ^>^> "%%LOGDIR%%\startup_console.log") >> "%SHORTCUT_DEBUG_USB%"
(echo pause) >> "%SHORTCUT_DEBUG_USB%"
(echo endlocal) >> "%SHORTCUT_DEBUG_USB%"
if exist "%SHORTCUT_DEBUG_USB%" (
  echo 6c. USB debug launcher: %SHORTCUT_DEBUG_USB% >>"%INSTALL_LOG%"
  echo 6c. USB debug launcher: %SHORTCUT_DEBUG_USB%
) else (
  echo 6c. WARNING creating USB debug launcher. >>"%INSTALL_LOG%"
)

echo.
echo ===============================
echo  MineClub installed to:
echo    %TARGET_DIR%
echo  Shortcuts:
echo    %SHORTCUT_PATH%
echo    %SHORTCUT_NORMAL_CMD%
echo  Installer log (USB):
echo    %INSTALL_LOG%
echo ===============================
echo.
echo You can now launch "MineClub Backup & Fetch" from the desktop icon.
echo.
echo 8. Completed >>"%INSTALL_LOG%"
echo 8. Completed
pause
endlocal

:: helper: try to create a directory and set TARGET_DIR on success
:TryInstallDir
set "CANDIDATE=%~1"
echo 2. Trying folder: %CANDIDATE% >>"%INSTALL_LOG%"
echo 2. Trying folder: %CANDIDATE%
if exist "%CANDIDATE%" (
  echo 2a. Exists already: %CANDIDATE% >>"%INSTALL_LOG%"
  set "TARGET_DIR=%CANDIDATE%"
) else (
  mkdir "%CANDIDATE%" >nul 2>&1
  set "MKERR=%errorlevel%"
  echo 2a. mkdir errorlevel %MKERR% for %CANDIDATE% >>"%INSTALL_LOG%"
  if "%MKERR%"=="0" set "TARGET_DIR=%CANDIDATE%"
)
exit /b 0
