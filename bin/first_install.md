## PHP

télécharger php via `php-download-version.bat`

faire modif version php via `php-change-version.bat`

## Apache

télécharger apache depuis le lien

install apache en dézippant simplement dans le dossier `Apache24`  
puis via `apache-install.bat`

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

télécharger mariadb depuis le lien

install mariadb via l'installateur MSI  
puis via `mariadb-install.bat`
