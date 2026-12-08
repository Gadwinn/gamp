@ECHO OFF
SETLOCAL enableDelayedExpansion
CHCP 65001 >NUL

@REM Exécuter en tant qu'administrateur (en conservant les arguments, ex : -q)
NET SESSION >NUL 2>&1
IF !errorLevel! NEQ 0 (
    IF "%~1"=="" (
        Powershell start -verb runas '%~f0' -Wait
    ) ELSE (
        Powershell start -verb runas '%~f0' -ArgumentList '%*' -Wait
    )
    EXIT /B
)

SET "dp0=%~dp0"
SET "PHP_ROOT=%dp0:~0,-1%"
FOR %%I IN ("%dp0%..\apache\Apache24") DO SET "APACHE_DIR=%%~fI"
SET "HTTPD_EXE=%APACHE_DIR%\bin\httpd.exe"
SET "confFile=%APACHE_DIR%\conf\extra\conf.d\00-php-version.conf"
SET "SERVICE=Apache2.4"

REM Lister les versions PHP disponibles
ECHO Versions PHP disponibles :
FOR /D %%D IN ("%dp0%php*") DO (
    SET "folder=%%~nxD"
    ECHO   !folder:~3!
)

@REM Afficher la version PHP courante (celle réellement chargée par Apache)
SET "currentVersion="
IF EXIST "%confFile%" (
    FOR /F "tokens=3" %%V IN ('FINDSTR /B /C:"Define PHP_VERSION " "%confFile%"') DO SET "currentVersion=%%~V"
)
IF DEFINED currentVersion (
    ECHO Version PHP actuelle : %currentVersion%
) ELSE (
    ECHO Version PHP actuelle : non détectée
)
ECHO.

:version
@REM Demander le numéro de version souhaitée
SET "phpVersion="
SET /P phpVersion="Saisissez la version de PHP souhaitée (ex : 7.0.1 ou 8.6) : "
IF NOT DEFINED phpVersion GOTO version

@REM Extraire la version majeure
FOR /F "tokens=1 delims=." %%A IN ("%phpVersion%") DO SET "phpVersionMajor=%%A"

@REM Vérifier si le dossier correspondant existe
IF NOT EXIST "%dp0%php%phpVersion%\" (
    ECHO Le dossier php%phpVersion% n'existe pas.
    ECHO Veuillez saisir une version valide.
    GOTO version
)

IF NOT EXIST "%dp0%php%phpVersion%\php%phpVersionMajor%apache2_4.dll" (
    ECHO ERREUR : Le fichier php%phpVersionMajor%apache2_4.dll est introuvable dans php%phpVersion%.
    GOTO :END
)

SET "PHP_PATH=%dp0%php%phpVersion%"

IF /I "%phpVersion%"=="%currentVersion%" (
    ECHO PHP %phpVersion% est déjà la version active : la configuration va être réappliquée.
    ECHO.
)

@REM Déterminer le module PHP_VERSION_MODULE selon la version majeure
SET "phpVersionModule="
IF "%phpVersionMajor%"=="5" SET "phpVersionModule=5"
IF "%phpVersionMajor%"=="7" SET "phpVersionModule=7"

@REM Écrire la nouvelle configuration en gardant une sauvegarde de l'ancienne
IF EXIST "%confFile%" COPY /Y "%confFile%" "%confFile%.bak" >NUL
(
    ECHO Define PHP_VERSION "%phpVersion%"
    ECHO Define PHP_VERSION_MAJOR "%phpVersionMajor%"
    ECHO Define PHP_VERSION_MODULE "php%phpVersionModule%_module"
) > "%confFile%"

@REM Tester la configuration AVANT de toucher au service (PHP en tête du PATH pour charger ses DLL)
SET "PATH=%PHP_PATH%;%PATH%"
"%HTTPD_EXE%" -t >NUL 2>&1
IF !errorLevel! NEQ 0 (
    ECHO ERREUR : la configuration Apache est invalide avec PHP %phpVersion%.
    "%HTTPD_EXE%" -t
    IF EXIST "%confFile%.bak" (
        COPY /Y "%confFile%.bak" "%confFile%" >NUL
        ECHO L'ancienne configuration a été restaurée, rien n'a été modifié.
    )
    GOTO :END
)
ECHO Le fichier de configuration a été modifié : %confFile%

@REM Arrêter Apache et attendre qu'il soit réellement arrêté (mod_php peut mettre du temps à libérer)
SC QUERY %SERVICE% | FIND "STOPPED" >NUL 2>&1
IF !errorLevel! NEQ 0 NET STOP %SERVICE% >NUL 2>&1
SET /A tries=0
:waitStop
SC QUERY %SERVICE% | FIND "STOPPED" >NUL 2>&1
IF !errorLevel! EQU 0 GOTO stopped
SET /A tries+=1
IF !tries! GEQ 30 GOTO stopped
TIMEOUT /T 1 /NOBREAK >NUL
GOTO waitStop
:stopped

@REM Tuer les processus httpd restants de cette installation (arrêt trop long ou processus orphelins)
POWERSHELL -NoProfile -ExecutionPolicy Bypass -Command ^
    "Get-Process httpd -ErrorAction SilentlyContinue | Where-Object { $_.Path -like ($env:APACHE_DIR + '\*') } | Stop-Process -Force -ErrorAction SilentlyContinue"

@REM Mettre à jour le PATH machine : retirer toutes les entrées bin\php\php*, insérer la nouvelle
@REM La valeur brute est relue et réécrite en REG_EXPAND_SZ pour conserver les variables du type SystemRoot
@REM puis Windows (Explorateur, nouveaux terminaux) est prévenu que le PATH a changé (message WM_SETTINGCHANGE)
POWERSHELL -NoProfile -ExecutionPolicy Bypass -Command ^
    "$reg = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true); " ^
    "$raw = $reg.GetValue('Path', '', 'DoNotExpandEnvironmentNames'); " ^
    "$pattern = '^' + [regex]::Escape($env:PHP_ROOT) + '\\php[^\\]*$'; " ^
    "$out = New-Object System.Collections.Generic.List[string]; $idx = -1; " ^
    "foreach ($p in ($raw -split ';')) { " ^
    "  if ($p -eq '') { continue } " ^
    "  if ([Environment]::ExpandEnvironmentVariables($p).TrimEnd('\') -match $pattern) { if ($idx -lt 0) { $idx = $out.Count } } " ^
    "  else { $out.Add($p) } " ^
    "} " ^
    "if ($idx -lt 0) { $out.Add($env:PHP_PATH) } else { $out.Insert($idx, $env:PHP_PATH) } " ^
    "$reg.SetValue('Path', ($out -join ';'), 'ExpandString'); $reg.Close(); " ^
    "Write-Output ('La variable Path a été mise à jour : ' + $env:PHP_PATH); " ^
    "$q = [char]34; " ^
    "$sig = '[DllImport(' + $q + 'user32.dll' + $q + ', CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);'; " ^
    "$win = Add-Type -Namespace Gamp -Name WinMsg -MemberDefinition $sig -PassThru; " ^
    "$res = [UIntPtr]::Zero; " ^
    "[void]$win::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$res)"

@REM Donner au service son propre PATH (voir apache-refresh-env.bat)
@REM et remettre le binaire d'origine (répare les anciens lancements via apache-launcher.cmd)
CALL "%dp0%..\apache\apache-refresh-env.bat"
SC CONFIG %SERVICE% binPath= "\"%HTTPD_EXE%\" -k runservice" >NUL

@REM Démarrer Apache
NET START %SERVICE%
IF !errorLevel! NEQ 0 (
    ECHO ERREUR : Apache n'a pas démarré. Consultez les logs dans %dp0%..\..\logs
)

:END
IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF

ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
