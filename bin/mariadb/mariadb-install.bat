@ECHO OFF
SETLOCAL enableDelayedExpansion

@REM Run as administrator (keeping arguments, e.g. -q)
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

@REM Check if mariadb-install-db is already accessible
WHERE mariadb-install-db >NUL 2>&1
IF !errorLevel! EQU 0 (
    ECHO MariaDB deja accessible dans le PATH.
    GOTO :install
)

@REM Detect MariaDB installation folders
SET "count=0"
SET "mariadbDir="
FOR /D %%D IN ("%dp0%*") DO (
    IF EXIST "%%D\bin\mariadbd.exe" (
        SET /A count+=1
        SET "folder[!count!]=%%D"
        SET "folderName[!count!]=%%~nxD"
    )
)

IF !count! EQU 0 (
    ECHO Erreur : Aucun dossier MariaDB avec bin\mariadbd.exe trouve.
    ECHO Veuillez installer MariaDB dans %dp0%
    PAUSE
    EXIT /B 1
)

IF !count! EQU 1 (
    SET "mariadbDir=!folder[1]!"
    ECHO MariaDB detecte : !folderName[1]!
) ELSE (
    ECHO Plusieurs installations MariaDB detectees :
    FOR /L %%i IN (1,1,!count!) DO (
        ECHO   %%i. !folderName[%%i]!
    )
    ECHO.
    SET /P choice="Choisissez le numero de l'installation a utiliser : "
    IF NOT DEFINED folder[!choice!] (
        ECHO Choix invalide.
        PAUSE
        EXIT /B 1
    )
    FOR /L %%i IN (1,1,!count!) DO (
        IF %%i EQU !choice! (
            SET "mariadbDir=!folder[%%i]!"
            SET "selectedFolderName=!folderName[%%i]!"
        )
    )
    ECHO Installation selectionnee : !selectedFolderName!
)

SET "mariadbBinPath=!mariadbDir!\bin"
ECHO.
ECHO Chemin bin detecte : !mariadbBinPath!
ECHO.

@REM Add to PATH if not already there
POWERSHELL -NoProfile -ExecutionPolicy Bypass -Command ^
    "$mariadbPath = '!mariadbBinPath!'; " ^
    "$envPath = [System.Environment]::GetEnvironmentVariable('Path', 'Machine'); " ^
    "if ($envPath -notmatch [regex]::Escape($mariadbPath)) { " ^
    "$newEnvPath = $envPath + ';' + $mariadbPath; " ^
    "[System.Environment]::SetEnvironmentVariable('Path', $newEnvPath, 'Machine'); " ^
    "Write-Output ('MariaDB ajoute au PATH: ' + $mariadbPath) } " ^
    "else { Write-Output 'MariaDB deja present dans le PATH' }"

@REM Refresh PATH in current session
SET "PATH=!mariadbBinPath!;%PATH%"

:install
"!mariadbBinPath!\mariadb-install-db"
"!mariadbBinPath!\mariadbd" --install MariaDB

@REM Check if MariaDB is running
SC QUERY MariaDB | FIND "RUNNING" >NUL 2>&1
IF !errorLevel! EQU 0 (
    ECHO Le service MariaDB est deja demarre.
    ECHO.
) ELSE (
    NET START MariaDB
)

@REM ALTER USER 'root'@'localhost' IDENTIFIED BY 'mdp';
@REM ALTER USER 'root'@'127.0.0.1' IDENTIFIED BY 'mdp';
@REM ALTER USER 'root'@'::1' IDENTIFIED BY 'mdp';
@REM DELETE FROM mysql.user WHERE user = 'root' AND host NOT IN ('localhost', '127.0.0.1', '::1');
@REM FLUSH PRIVILEGES;

@REM Ask user for root password
SET /P MYSQL_PASSWORD=--- Entrez un mot de passe pour le compte root : 

@REM Connect to MariaDB to apply root password and cleanup
"!mariadbBinPath!\mariadb" -u root -e "DELETE FROM mysql.user WHERE user = 'root' AND host NOT IN ('localhost', '127.0.0.1', '::1'); ALTER USER 'root'@'localhost' IDENTIFIED BY '!MYSQL_PASSWORD!'; ALTER USER 'root'@'127.0.0.1' IDENTIFIED BY '!MYSQL_PASSWORD!'; ALTER USER 'root'@'::1' IDENTIFIED BY '!MYSQL_PASSWORD!'; FLUSH PRIVILEGES;"

IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF

ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
