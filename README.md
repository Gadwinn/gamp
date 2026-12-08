## Prérequis

lancer `Ninite VC Redist x64 2015 Installer.exe` (dans `bin/`)

## Apache

télécharger apache depuis le lien `_Télécharger Apache.url` (dans `bin/apache/`)

dézipper dans le dossier `Apache24`

## PHP

télécharger php via `php-download-version.bat` (dans `bin/php/`), qui crée aussi le `php.ini` (extensions courantes, limites d'upload, dossiers `tmp/` et `logs/`, `cacert.pem`)

pour une version déjà téléchargée sans `php.ini` : `php-init-ini.bat` (dans `bin/php/`) ; un `php.ini` existant n'est jamais écrasé, le renommer pour le régénérer

activer la version php via `php-change-version.bat` (dans `bin/php/`), même pour la version par défaut (met à jour le PATH)

## Service Apache

lancer `apache-install.bat` (dans `bin/apache/`)

## Extensions PHP (Xdebug, redis, imagick…)

> si besoin

lancer `php-install-extension.bat` (dans `bin/php/`), ou directement `php-install-extension.bat 8.5 xdebug`

le script télécharge la DLL compatible, l'active dans le `php.ini` et redémarre Apache si c'est la version active

le `php.ini` doit exister dans le dossier de la version (voir `php-init-ini.bat`)

au premier lancement, le module PowerShell [PhpManager](https://github.com/mlocati/powershell-phpmanager) est installé pour l'utilisateur courant

## MariaDB

> si besoin

télécharger mariadb (ZIP) depuis le lien `_Télécharger MariaDB.url` (dans `bin/mariadb/`)

dézipper dans `bin/mariadb/`  
puis lancer `mariadb-install.bat` (dans `bin/mariadb/`)
