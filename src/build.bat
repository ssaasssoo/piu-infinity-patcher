@echo off
setlocal
cd /d "%~dp0"

set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" (
    echo [ERROR] Could not find .NET Framework 4 C# compiler at:
    echo         %CSC%
    exit /b 1
)

echo Building PIU-Infinity-Patcher.exe...
"%CSC%" /nologo /target:winexe /optimize+ /platform:anycpu ^
    /out:"..\PIU-Infinity-Patcher.exe" ^
    /win32manifest:app.manifest ^
    /win32icon:app.ico ^
    /r:System.dll ^
    /r:System.Core.dll ^
    /r:System.Drawing.dll ^
    /r:System.Windows.Forms.dll ^
    PIUInfinityPatcher.cs

if errorlevel 1 (
    echo [FAILED] Compilation failed.
    exit /b 1
)

echo [OK] Built ..\PIU-Infinity-Patcher.exe
exit /b 0
