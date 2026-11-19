@ECHO OFF
SETLOCAL enableDelayedExpansion
CHCP 65001 >NUL

@REM Exécuter en tant qu'administrateur
NET SESSION >NUL 2>&1
IF !errorLevel! NEQ 0 (Powershell start -verb runas '%0' & exit /b)

@REM Vérifier si Apache est en cours d'exécution
SC QUERY Apache2.4 | FIND "RUNNING" >NUL 2>&1
IF !errorLevel! EQU 0 (
    ECHO Le service Apache2.4 est déjà démarré.
    ECHO.
) ELSE (
    NET START Apache2.4
)

IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF

ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
