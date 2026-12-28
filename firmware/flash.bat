@echo off
setlocal
if "%~1"=="" (
  echo Usage: flash.bat COM5
  echo Find the ESP32-S3 UART COM port in Device Manager.
  exit /b 1
)
set "PY=C:/Users/LENOVO/.workbuddy/binaries/python/versions/3.13.12/python.exe"
if not exist "%PY%" set "PY=python"
"%PY%" -m esptool --chip esp32s3 --port %~1 --baud 460800 write_flash --flash_mode dio --flash_freq 80m --flash_size 16MB 0x0 "%~dp0bootloader.bin" 0x8000 "%~dp0partitions.bin" 0xf000 "%~dp0ota_data_initial.bin" 0x20000 "%~dp0firmware.bin"
if errorlevel 1 (
  echo.
  echo Flash failed. Hold BOOT, press RST once, release BOOT, then retry.
) else (
  echo Flashed. Press RST or power-cycle the board.
)
pause
