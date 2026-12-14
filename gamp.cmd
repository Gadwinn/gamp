@ECHO OFF
@REM Point d'entrée de gamp : gamp <commande> [arguments] [--json]
@REM Lance bin\gamp\gamp.ps1 avec PowerShell 7 (installé via winget s'il manque).
SETLOCAL
CHCP 65001 >NUL

SET "PWSH="
FOR /F "delims=" %%P IN ('WHERE pwsh.exe 2^>NUL') DO IF NOT DEFINED PWSH SET "PWSH=%%P"
IF NOT DEFINED PWSH IF EXIST "%ProgramFiles%\PowerShell\7\pwsh.exe" SET "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"

IF NOT DEFINED PWSH (
    ECHO gamp a besoin de PowerShell 7, qui n'est pas installé.
    WHERE winget.exe >NUL 2>&1
    IF ERRORLEVEL 1 (
        ECHO winget est introuvable : installez PowerShell 7 depuis https://aka.ms/powershell puis relancez gamp.
        EXIT /B 1
    )
    CHOICE /C ON /M "Installer PowerShell 7 maintenant avec winget"
    IF ERRORLEVEL 2 EXIT /B 1
    winget install --id Microsoft.PowerShell --exact --source winget --accept-package-agreements --accept-source-agreements
    IF EXIST "%ProgramFiles%\PowerShell\7\pwsh.exe" SET "PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"
)
IF NOT DEFINED PWSH (
    ECHO PowerShell 7 reste introuvable : ouvrez un nouveau terminal puis relancez gamp.
    EXIT /B 1
)

@REM Une seule ligne : cmd la lit en entier avant de lancer gamp (gamp self-update peut remplacer ce fichier).
"%PWSH%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0bin\gamp\gamp.ps1" %* & CALL EXIT /B %%ERRORLEVEL%%
