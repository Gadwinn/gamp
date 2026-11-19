@ECHO OFF
SETLOCAL
CHCP 65001 >NUL

@REM Met à jour le PATH propre au service Apache2.4 (valeur "Environment" de sa clé de registre).
@REM Windows relit cette valeur à chaque démarrage du service, mais ne la met jamais à jour seul,
@REM même après un redémarrage du PC : il faut donc l'appeler juste avant chaque NET START.
@REM Contenu : dossier PHP actif (lu dans 00-php-version.conf) + PATH machine actuel.
@REM Nécessite les droits administrateur (à appeler depuis un script déjà élevé).

SET "dp0=%~dp0"
SET "confFile=%dp0%Apache24\conf\extra\conf.d\00-php-version.conf"

SET "phpVersion="
IF EXIST "%confFile%" (
    FOR /F "tokens=3" %%V IN ('FINDSTR /B /C:"Define PHP_VERSION " "%confFile%"') DO SET "phpVersion=%%~V"
)
IF NOT DEFINED phpVersion (
    ECHO ERREUR : version PHP introuvable dans %confFile%
    EXIT /B 1
)

FOR %%I IN ("%dp0%..\php\php%phpVersion%") DO SET "PHP_PATH=%%~fI"

POWERSHELL -NoProfile -ExecutionPolicy Bypass -Command ^
    "$svcPath = $env:PHP_PATH + ';' + [Environment]::GetEnvironmentVariable('Path', 'Machine'); " ^
    "New-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Apache2.4' -Name Environment -PropertyType MultiString -Value @('PATH=' + $svcPath) -Force | Out-Null"

EXIT /B 0
