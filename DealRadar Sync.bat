@echo off
rem Does every non-game step: checks Python, installs lupa if missing, opens the Sync window.
cd /d "%~dp0"
where python >nul 2>nul
if errorlevel 1 (
    echo Python is not installed or not in PATH. Install it from https://www.python.org/downloads/ ^(tick "Add to PATH"^).
    pause
    exit /b 1
)
python -c "import lupa" >nul 2>nul
if errorlevel 1 (
    echo Installing lupa ^(one time^)...
    python -m pip install lupa
    if errorlevel 1 (
        echo Could not install lupa.
        pause
        exit /b 1
    )
)
if /i "%~1"=="--check" (
    echo Everything is ready.
    exit /b 0
)
start "" pythonw tools\sync_gui.py
