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
call "%dp0%apache\apache-restart.bat" -q
call "%dp0%mariadb\mariadb-restart.bat" -q

IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF

ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
