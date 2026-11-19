\# Dans le fichier `httpd.conf` de ce dossier  
\# REMPLACER au début du fichier
```
Define SRVROOT "c:/Apache24"
```
\# PAR
```
Define INSTALL_DIR "C:/{LE_CHEMIN_VERS_LE_DOSSIER_D_INSTALLATION}"
Define SRVROOT "${INSTALL_DIR}/bin/apache/Apache24"
```
\# ET AJOUTER à la toute fin du fichier
```
Include conf/extra/conf.d/*.conf
```
