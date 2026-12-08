@ECHO OFF
SETLOCAL enableDelayedExpansion
CHCP 65001 >NUL

@REM Exécuter en tant qu'administrateur (en conservant les arguments, ex : -q)
@REM -Wait : l'appelant (ex : php-install-extension.bat) reprend une fois le redémarrage terminé
NET SESSION >NUL 2>&1
IF !errorLevel! NEQ 0 (
    IF "%~1"=="" (
        Powershell start -verb runas '%~f0' -Wait
    ) ELSE (
        Powershell start -verb runas '%~f0' -ArgumentList '%*' -Wait
    )
    EXIT /B
)

@REM Vérifier si Apache est en cours d'exécution
SC QUERY Apache2.4 | FIND "RUNNING" >NUL 2>&1
IF !errorLevel! EQU 0 (
    NET STOP Apache2.4
) ELSE (
    ECHO Le service Apache2.4 est déjà arrêté.
    ECHO.
)

@REM Rafraîchir le PATH du service (PHP actif + PATH machine actuel), voir apache-refresh-env.bat
CALL "%~dp0apache-refresh-env.bat"

@REM Démarrer Apache
NET START Apache2.4

IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF

ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
