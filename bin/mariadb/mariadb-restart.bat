@ECHO OFF
SETLOCAL enableDelayedExpansion
CHCP 65001 >NUL

@REM Run as administrator
NET SESSION >NUL 2>&1
IF !errorLevel! NEQ 0 (Powershell start -verb runas '%0' & exit /b)

@REM Check if MariaDB is running
SC QUERY MariaDB | FIND "RUNNING" >NUL 2>&1
IF !errorLevel! EQU 0 (
    NET STOP MariaDB
) ELSE (
    ECHO Le service MariaDB est deja arrete.
    ECHO.
)

@REM Start MariaDB
NET START MariaDB

IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF

ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
