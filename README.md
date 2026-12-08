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

## Xdebug

> si besoin

aller sur [https://xdebug.org/wizard](https://xdebug.org/wizard)

lancer `php -i | clip` puis coller sur le site et suivre les instructions

placer le `.dll` dans le dossier `ext` du php concerné

ajouter dans le `php.ini` en dessous du bloc `OPcache` :

```ini
zend_extension = xdebug
```

## MariaDB

> si besoin

télécharger mariadb (ZIP) depuis le lien `_Télécharger MariaDB.url` (dans `bin/mariadb/`)

dézipper dans `bin/mariadb/`  
puis lancer `mariadb-install.bat` (dans `bin/mariadb/`)
