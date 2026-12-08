@ECHO OFF
SETLOCAL enableDelayedExpansion
CHCP 65001 >NUL

@REM Get script directory and installation root
SET "SCRIPT_DIR=%~dp0"
SET "APACHE_DIR=%SCRIPT_DIR%Apache24"
SET "HTTPD_EXE=%APACHE_DIR%\bin\httpd.exe"
SET "HTTPD_CONF=%APACHE_DIR%\conf\httpd.conf"

@REM Get installation root (go up 2 levels from script dir)
FOR %%I IN ("%SCRIPT_DIR%..\..") DO SET "INSTALL_DIR=%%~fI"
@REM Convert backslashes to forward slashes for Apache config
SET "INSTALL_DIR_APACHE=%INSTALL_DIR:\=/%"

@REM Check if Apache directory exists
IF NOT EXIST "%APACHE_DIR%" (
    ECHO [ERREUR] Le dossier Apache24 n'existe pas : %APACHE_DIR%
    ECHO.
    ECHO Veuillez telecharger Apache et placer le dossier Apache24 dans :
    ECHO %SCRIPT_DIR%
    GOTO :ERROR
)

@REM Check if httpd.exe exists
IF NOT EXIST "%HTTPD_EXE%" (
    ECHO [ERREUR] Le fichier httpd.exe n'existe pas : %HTTPD_EXE%
    ECHO.
    ECHO Verifiez que Apache est correctement installe.
    GOTO :ERROR
)

ECHO [INFO] Apache trouve : %HTTPD_EXE%
ECHO.

@REM Create SSL directory and self-signed certificate if needed
SET "SSL_DIR=%APACHE_DIR%\conf\ssl"
SET "SSL_CERT=%SSL_DIR%\server.crt"
SET "SSL_KEY=%SSL_DIR%\server.key"

IF NOT EXIST "%SSL_DIR%" (
    ECHO [INFO] Creation du dossier SSL...
    MKDIR "%SSL_DIR%"
)

IF NOT EXIST "%SSL_CERT%" (
    ECHO [INFO] Generation du certificat SSL auto-signe...
    
    @REM Set OpenSSL config path
    SET "OPENSSL_CONF=%APACHE_DIR%\conf\openssl.cnf"
    
    "%APACHE_DIR%\bin\openssl.exe" req -new -x509 -days 3650 -nodes -out "%SSL_CERT%" -keyout "%SSL_KEY%" -subj "/C=FR/ST=France/L=Paris/O=GAMP/CN=localhost" >NUL 2>&1
    IF !errorLevel! EQU 0 (
        ECHO [OK] Certificat SSL cree : %SSL_CERT%
        ECHO      Cle privee : %SSL_KEY%
        
        @REM Re-enable HTTPS config if it was disabled
        IF EXIST "%APACHE_DIR%\conf\extra\conf.d\20-https.conf.disabled" (
            REN "%APACHE_DIR%\conf\extra\conf.d\20-https.conf.disabled" "20-https.conf" >NUL 2>&1
        )
    ) ELSE (
        ECHO [ATTENTION] Certificat SSL non cree. Desactivation temporaire de HTTPS.
        @REM Rename HTTPS config to disable it
        IF EXIST "%APACHE_DIR%\conf\extra\conf.d\20-https.conf" (
            REN "%APACHE_DIR%\conf\extra\conf.d\20-https.conf" "20-https.conf.disabled" >NUL 2>&1
        )
    )
    ECHO.
)

@REM Configure httpd.conf if needed
IF EXIST "%HTTPD_CONF%" (
    ECHO [INFO] Configuration de httpd.conf...
    
    @REM Check if already configured
    FINDSTR /C:"Define INSTALL_DIR" "%HTTPD_CONF%" >NUL 2>&1
    IF !errorLevel! NEQ 0 (
        @REM Backup original config
        COPY "%HTTPD_CONF%" "%HTTPD_CONF%.backup" >NUL 2>&1
        
        @REM Use PowerShell for reliable text replacement
        powershell -NoProfile -Command "(Get-Content '%HTTPD_CONF%') -replace '^Define SRVROOT.*', ('Define INSTALL_DIR \"%INSTALL_DIR_APACHE%\"' + \"`r`n\" + 'Define SRVROOT \"$${INSTALL_DIR}/bin/apache/Apache24\"') | Set-Content '%HTTPD_CONF%' -Encoding UTF8"
        
        @REM Add Include conf/extra/conf.d/*.conf at the end if not present
        FINDSTR /C:"Include conf/extra/conf.d" "%HTTPD_CONF%" >NUL 2>&1
        IF !errorLevel! NEQ 0 (
            ECHO. >> "%HTTPD_CONF%"
            ECHO Include conf/extra/conf.d/*.conf >> "%HTTPD_CONF%"
        )
        
        ECHO [OK] Configuration de httpd.conf terminee.
        ECHO      Sauvegarde : %HTTPD_CONF%.backup
    ) ELSE (
        ECHO [INFO] httpd.conf deja configure.
    )
    ECHO.
) ELSE (
    ECHO [ATTENTION] httpd.conf introuvable : %HTTPD_CONF%
    ECHO.
)

@REM Test Apache configuration
ECHO [INFO] Test de la configuration Apache...
"%HTTPD_EXE%" -t >NUL 2>&1
IF !errorLevel! NEQ 0 (
    ECHO [ERREUR] La configuration Apache est invalide.
    ECHO Executez cette commande pour voir les details :
    ECHO "%HTTPD_EXE%" -t
    GOTO :ERROR
)
ECHO [OK] Configuration Apache valide.
ECHO.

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

@REM Check if Apache service already exists
SC QUERY Apache2.4 >NUL 2>&1
IF !errorLevel! EQU 0 (
    ECHO [INFO] Le service Apache2.4 est deja installe.
) ELSE (
    ECHO [INFO] Installation du service Apache...
    "%HTTPD_EXE%" -k install
    
    IF !errorLevel! NEQ 0 (
        ECHO.
        ECHO [ERREUR] L'installation du service Apache a echoue.
        ECHO Verifiez la configuration dans : %APACHE_DIR%\conf\httpd.conf
        GOTO :ERROR
    )
    
    ECHO [OK] Service Apache installe avec succes.
)
ECHO.

@REM Vérifier si Apache est en cours d'exécution
SC QUERY Apache2.4 | FIND "RUNNING" >NUL 2>&1
IF !errorLevel! EQU 0 (
    ECHO [INFO] Le service Apache2.4 est deja demarre.
    ECHO.
) ELSE (
    ECHO [INFO] Demarrage du service Apache...
    NET START Apache2.4
    IF !errorLevel! EQU 0 (
        ECHO [OK] Service Apache demarre avec succes.
    ) ELSE (
        ECHO [ERREUR] Echec du demarrage du service Apache.
        GOTO :ERROR
    )
    ECHO.
)

@REM Restart Apache to apply any HTTPS changes
ECHO [INFO] Redemarrage du service Apache...
NET STOP Apache2.4 >NUL 2>&1
NET START Apache2.4 >NUL 2>&1
IF !errorLevel! EQU 0 (
    ECHO [OK] Apache redemarre avec succes (NET).
) ELSE (
    ECHO [ERREUR] Impossible de redemarrer Apache. Verifiez les logs.
    GOTO :ERROR
)
ECHO.

ECHO [SUCCES] Apache est installe et operationnel.
ECHO.

IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF

ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
GOTO :EOF

:ERROR
ECHO.
IF /I "%1"=="-q" GOTO :EOF
IF /I "%1"=="--quiet" GOTO :EOF
ECHO Appuyez sur une touche pour quitter...
PAUSE >NUL
EXIT /B 1
