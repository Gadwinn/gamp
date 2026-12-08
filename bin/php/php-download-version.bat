@echo off
setlocal EnableDelayedExpansion

chcp 65001 >nul

rem Determine script directory without trailing backslash
set "SCRIPT_DIR=%~dp0"
if "%SCRIPT_DIR:~-1%"=="\" set "SCRIPT_DIR=%SCRIPT_DIR:~0,-1%"

rem Get PHP version from argument or prompt user
if not "%~1"=="" (
    set "PHP_VERSION=%~1"
) else (
    set "PHP_VERSION="
    set /p PHP_VERSION="Entrez la version (ex : 8.5) : "
)
for /f "tokens=1" %%v in ("%PHP_VERSION%") do set "PHP_VERSION=%%v"
if not defined PHP_VERSION (
    echo Erreur : version non specifiee.
    echo Usage: %0 [version]
    echo Example: %0 7.2
    set "EXIT_CODE=1"
    goto :cleanup
)

set "LATEST_URL=https://downloads.php.net/~windows/releases/latest/"
set "ARCHIVES_URL=https://downloads.php.net/~windows/releases/archives/"
set "INDEX_FILE=%TEMP%\php_latest_%RANDOM%%RANDOM%.html"
set "EXIT_CODE=0"
set "ZIP_NAME="
set "ZIP_URL="
set "DOWNLOAD_PATH="

echo Telechargement de l'index latest...
curl -fsS "%LATEST_URL%" -o "%INDEX_FILE%"
if errorlevel 1 (
    echo Erreur : impossible de telecharger l'index latest.
    set "EXIT_CODE=1"
    goto :cleanup
)
if not exist "%INDEX_FILE%" (
    echo Erreur : fichier d'index introuvable.
    set "EXIT_CODE=1"
    goto :cleanup
)

for /f "usebackq delims=" %%A in (`powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $html = Get-Content -LiteralPath '%INDEX_FILE%' -Raw; $pattern = 'php-%PHP_VERSION%-Win32-v\w+-x64-latest\.zip'; $matches = [regex]::Matches($html, $pattern, 'IgnoreCase'); $result = $matches | ForEach-Object { $_.Value } | Where-Object { $_ -notmatch '-nts-' } | Select-Object -First 1; if ($result) { $result }"`) do (
    if not defined ZIP_NAME set "ZIP_NAME=%%A"
)

if defined ZIP_NAME (
    set "ZIP_URL=!LATEST_URL!!ZIP_NAME!"
) else (
    @REM rechercher dans ARCHIVES_URL la derniere version, "latest" n'existe pas donc il faut prendre la version la plus haut parmis le pattern 'php-%PHP_VERSION%\.\d+-Win32-v\w+-x64\.zip'
    echo Latest non trouve pour PHP %PHP_VERSION%.
    echo Recherche dans les archives...
    curl -fsS "!ARCHIVES_URL!" -o "%INDEX_FILE%"
    if errorlevel 1 (
        echo Erreur : impossible de telecharger l'index des archives.
        set "EXIT_CODE=1"
        goto :cleanup
    )
    if not exist "%INDEX_FILE%" (
        echo Erreur : fichier d'index introuvable.
        set "EXIT_CODE=1"
        goto :cleanup
    )

    for /f "usebackq delims=" %%A in (`powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $html = Get-Content -LiteralPath '%INDEX_FILE%' -Raw; $pattern = 'php-%PHP_VERSION%\.(\d+)-Win32-v\w+-x64\.zip'; $matches = [regex]::Matches($html, $pattern, 'IgnoreCase'); $result = $matches | ForEach-Object { $_.Value } | Where-Object { $_ -notmatch '-nts-' } | Sort-Object { [int]($_ -replace '.*\.(\d+).*', '$1') } | Select-Object -Last 1; if ($result) { $result }"`) do (
        if not defined ZIP_NAME set "ZIP_NAME=%%A"
    )

    if defined ZIP_NAME (
        set "ZIP_URL=!ARCHIVES_URL!!ZIP_NAME!"
    ) else (
        echo Aucun package Thread Safe x64 trouve pour PHP !PHP_VERSION!.
        echo Recherche de la version 32 bits...
        for /f "usebackq delims=" %%A in (`powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $html = Get-Content -LiteralPath '%INDEX_FILE%' -Raw; $pattern = 'php-%PHP_VERSION%\.(\d+)-Win32-v\w+-x86\.zip'; $matches = [regex]::Matches($html, $pattern, 'IgnoreCase'); $result = $matches | ForEach-Object { $_.Value } | Where-Object { $_ -notmatch '-nts-' } | Sort-Object { [int]($_ -replace '.*\.(\d+).*', '$1') } | Select-Object -Last 1; if ($result) { $result }"`) do (
            if not defined ZIP_NAME set "ZIP_NAME=%%A"
        )

        if defined ZIP_NAME (
            set "ZIP_URL=!ARCHIVES_URL!!ZIP_NAME!"
        ) else (
            echo Erreur : aucun package Thread Safe x86 trouve pour PHP !PHP_VERSION!.
            set "EXIT_CODE=1"
            goto :cleanup
        )
    )
)

set "DOWNLOAD_PATH=%SCRIPT_DIR%\%ZIP_NAME%"
set "TARGET_DIR=%SCRIPT_DIR%\php%PHP_VERSION%"

echo URL detectee : %ZIP_URL%

echo Telechargement de l'archive dans %SCRIPT_DIR% ...
if exist "%DOWNLOAD_PATH%" del "%DOWNLOAD_PATH%" 2>nul
curl -f -L -o "%DOWNLOAD_PATH%" "%ZIP_URL%"
if errorlevel 1 (
    echo Erreur : telechargement du package echoue.
    if exist "%DOWNLOAD_PATH%" del "%DOWNLOAD_PATH%" 2>nul
    set "EXIT_CODE=1"
    goto :cleanup
)
if not exist "%DOWNLOAD_PATH%" (
    echo Erreur : archive non creee.
    set "EXIT_CODE=1"
    goto :cleanup
)

echo Telechargement termine : %DOWNLOAD_PATH%

if not exist "%TARGET_DIR%" (
    mkdir "%TARGET_DIR%"
    if errorlevel 1 (
        echo Erreur : impossible de creer le dossier %TARGET_DIR%.
        set "EXIT_CODE=1"
        goto :cleanup
    )
)

echo Extraction du package dans %TARGET_DIR% ...
powershell -NoProfile -Command "Expand-Archive -LiteralPath '%DOWNLOAD_PATH%' -DestinationPath '%TARGET_DIR%' -Force" >nul
if errorlevel 1 (
    echo Erreur : echec de l'extraction.
    set "EXIT_CODE=1"
    goto :cleanup
)

echo Extraction terminee.

rem Creer le php.ini avec les reglages gamp (sans ecraser un php.ini existant)
if not exist "%TARGET_DIR%\php.ini" call "%SCRIPT_DIR%\php-init-ini.bat" %PHP_VERSION% -q

:cleanup
if exist "%INDEX_FILE%" del "%INDEX_FILE%" 2>nul
if exist "%DOWNLOAD_PATH%" del "%DOWNLOAD_PATH%" 2>nul
if not "%EXIT_CODE%"=="0" (
    echo.
    echo Operation interrompue.
)
endlocal & exit /b %EXIT_CODE%
