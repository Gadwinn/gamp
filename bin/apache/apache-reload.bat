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

@REM Vérifier si Apache est en cours d'exécution
SC QUERY Apache2.4 | FIND "RUNNING" >NUL 2>&1
IF !errorLevel! EQU 0 (
    @REM Redémarrer Apache de manière gracieuse avec `-k restart`
    "%~dp0Apache24\bin\httpd.exe" -k restart
) ELSE (
    @REM Démarrer Apache
    NET START Apache2.4
    ECHO.
)

IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF

ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
