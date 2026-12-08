@ECHO OFF
SETLOCAL enableDelayedExpansion
CHCP 65001 >NUL

@REM Usage : php-init-ini.bat [version] [-q]
@REM Crée le php.ini d'une version à partir de php.ini-development avec les réglages gamp (voir php-init-ini.ps1).
@REM Un php.ini existant n'est jamais écrasé : le renommer pour le régénérer.

SET "dp0=%~dp0"
FOR %%I IN ("%dp0%..\..") DO SET "GAMP_ROOT=%%~fI"
SET "QUIET="
SET "phpVersion="
SET "EXIT_CODE=0"

FOR %%A IN (%*) DO (
    IF /I "%%~A"=="-q" (
        SET "QUIET=1"
    ) ELSE IF /I "%%~A"=="--quiet" (
        SET "QUIET=1"
    ) ELSE IF NOT DEFINED phpVersion (
        SET "phpVersion=%%~A"
    )
)

IF NOT DEFINED phpVersion (
    ECHO Versions PHP sans php.ini :
    FOR /D %%D IN ("%dp0%php*") DO (
        IF NOT EXIST "%%D\php.ini" (
            SET "folder=%%~nxD"
            ECHO   !folder:~3!
        )
    )
    ECHO.
    SET /P phpVersion="Version de PHP : "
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
IF EXIST "%PHP_PATH%\php.ini" (
    ECHO ERREUR : php.ini existe déjà dans %PHP_PATH%, renommez-le pour le régénérer.
    SET "EXIT_CODE=1"
    GOTO :END
)

POWERSHELL -NoProfile -ExecutionPolicy Bypass -File "%dp0%php-init-ini.ps1" -PhpDir "%PHP_PATH%" -Root "%GAMP_ROOT%"
IF !errorLevel! NEQ 0 (
    SET "EXIT_CODE=1"
    GOTO :END
)

@REM Démarrer PHP une fois pour afficher d'éventuels avertissements (extension manquante...)
"%PHP_PATH%\php.exe" -v

:END
IF DEFINED QUIET GOTO :EXIT
ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL

:EXIT
ENDLOCAL & EXIT /B %EXIT_CODE%
