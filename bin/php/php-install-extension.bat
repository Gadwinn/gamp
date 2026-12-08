@ECHO OFF
SETLOCAL enableDelayedExpansion
CHCP 65001 >NUL

@REM Usage : php-install-extension.bat [version] [extension] [-q]
@REM Télécharge la DLL compatible (version, TS/NTS, x64/x86) et l'active dans le php.ini,
@REM via Install-PhpExtension du module PowerShell PhpManager (installé au besoin).

SET "dp0=%~dp0"
SET "confFile=%dp0%..\apache\Apache24\conf\extra\conf.d\00-php-version.conf"
SET "QUIET="
SET "phpVersion="
SET "EXT="
SET "EXIT_CODE=0"

FOR %%A IN (%*) DO (
    IF /I "%%~A"=="-q" (
        SET "QUIET=1"
    ) ELSE IF /I "%%~A"=="--quiet" (
        SET "QUIET=1"
    ) ELSE IF NOT DEFINED phpVersion (
        SET "phpVersion=%%~A"
    ) ELSE IF NOT DEFINED EXT (
        SET "EXT=%%~A"
    )
)

@REM Version PHP active (celle chargée par Apache), proposée par défaut
SET "currentVersion="
IF EXIST "%confFile%" (
    FOR /F "tokens=3" %%V IN ('FINDSTR /B /C:"Define PHP_VERSION " "%confFile%"') DO SET "currentVersion=%%~V"
)

IF NOT DEFINED phpVersion (
    ECHO Versions PHP disponibles :
    FOR /D %%D IN ("%dp0%php*") DO (
        SET "folder=%%~nxD"
        ECHO   !folder:~3!
    )
    IF DEFINED currentVersion ECHO Version PHP actuelle : !currentVersion!
    ECHO.
    SET /P phpVersion="Version de PHP ciblée (Entrée = !currentVersion!) : "
    IF NOT DEFINED phpVersion SET "phpVersion=!currentVersion!"
)
IF NOT DEFINED phpVersion (
    ECHO ERREUR : version non spécifiée.
    SET "EXIT_CODE=1"
    GOTO :END
)

SET "PHP_PATH=%dp0%php%phpVersion%"
IF NOT EXIST "%PHP_PATH%\php.exe" (
    ECHO ERREUR : php.exe introuvable dans %PHP_PATH%.
    SET "EXIT_CODE=1"
    GOTO :END
)

@REM PhpManager lit extension_dir et active l'extension dans le php.ini : il doit exister
IF NOT EXIST "%PHP_PATH%\php.ini" (
    ECHO ERREUR : php.ini absent dans %PHP_PATH%.
    ECHO Créez-le à partir de php.ini-development et définissez extension_dir, puis relancez.
    SET "EXIT_CODE=1"
    GOTO :END
)

IF NOT DEFINED EXT SET /P EXT="Extension à installer (ex : xdebug, redis, imagick) : "
IF NOT DEFINED EXT (
    ECHO ERREUR : extension non spécifiée.
    SET "EXIT_CODE=1"
    GOTO :END
)

ECHO.
ECHO Installation de %EXT% pour PHP %phpVersion%...

@REM Valeurs passées par variables d'environnement pour éviter les problèmes de guillemets
POWERSHELL -NoProfile -ExecutionPolicy Bypass -Command ^
    "$ErrorActionPreference = 'Stop'; " ^
    "try { " ^
    "  if (-not (Get-Module -ListAvailable -Name PhpManager)) { " ^
    "    Write-Output 'Installation du module PowerShell PhpManager (utilisateur courant)...'; " ^
    "    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; " ^
    "    Install-Module -Name PhpManager -Scope CurrentUser -Force " ^
    "  } " ^
    "  Import-Module PhpManager; " ^
    "  Install-PhpExtension -Extension $env:EXT -Path $env:PHP_PATH " ^
    "} catch { Write-Host ('ERREUR : ' + $_.Exception.Message); exit 1 }"
IF !errorLevel! NEQ 0 (
    SET "EXIT_CODE=1"
    GOTO :END
)

@REM Vérifier que PHP charge bien l'extension
"%PHP_PATH%\php.exe" -m | FINDSTR /I /X /C:"%EXT%" >NUL
IF !errorLevel! EQU 0 (
    ECHO %EXT% est chargée par PHP %phpVersion%.
) ELSE (
    ECHO ATTENTION : %EXT% n'apparaît pas dans php -m, vérifiez le php.ini de %PHP_PATH%.
)

@REM Recharger Apache seulement si la version modifiée est celle qu'il utilise
IF /I "%phpVersion%"=="%currentVersion%" (
    SC QUERY Apache2.4 | FIND "RUNNING" >NUL 2>&1
    IF !errorLevel! EQU 0 (
        ECHO Redémarrage d'Apache pour prendre en compte l'extension...
        CALL "%dp0%..\apache\apache-restart.bat" -q
        SC QUERY Apache2.4 | FIND "RUNNING" >NUL 2>&1
        IF !errorLevel! NEQ 0 (
            ECHO ERREUR : Apache n'a pas redémarré. Consultez les logs dans %dp0%..\..\logs
            SET "EXIT_CODE=1"
        )
    )
)

:END
IF DEFINED QUIET GOTO :EXIT
ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL

:EXIT
ENDLOCAL & EXIT /B %EXIT_CODE%
