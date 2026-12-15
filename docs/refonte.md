# Refonte de gamp

Document de travail : vision, décisions, résultats de tests, questions ouvertes et plan.
Rien n'est commencé tant que les questions ouvertes bloquantes ne sont pas tranchées.

## Vision

gamp = gestionnaire Apache + PHP (multi-versions) + MariaDB (et autres composants) sous Windows.
Un seul programme remplace tous les `.bat` : ligne de commande, menu, MCP, puis interface graphique.

- Utilisateurs : Willy et des collègues (public non figé), tous administrateurs de leur poste.
- Objectif n°1 : simplicité (pas rapidité). Imposer PowerShell 7 ou Internet à l'installation est acceptable.
- Distribution : un zip ; on le dézippe, on lance `gamp.cmd`, on se laisse guider, installation depuis zéro.
- Mise à jour : dézipper le nouveau zip par-dessus sans rien casser, sauf écrasement voulu (config obsolète ou vulnérable).
- AI friendly : Claude (Code, Desktop) doit pouvoir piloter gamp facilement.
- Ouvert : un utilisateur doit pouvoir ajouter ce qui n'est pas prévu (directive php.ini, module Apache, composant).
- Usage dev, sans exclure la prod.

## Décisions validées

| Sujet | Décision |
|---|---|
| Langage | PowerShell 7 ; `gamp.cmd` installe pwsh via winget s'il manque puis se relance |
| Structure | `gamp.cmd` à la racine, code dans `bin/gamp/` |
| Config | `gamp.ini`, sections imbriquées `[a.b]` (le point n'imbrique que les sections, les clés restent littérales : `date.timezone`) ; complet et commenté comme php.ini ; listes séparées par des virgules |
| Admin | élévation une seule fois ; détection via `[Security.Principal.WindowsBuiltInRole]::Administrator` (jamais un nom de groupe traduit) |
| Versions | jamais figées : dernière version, ou branche (`2.4`, `8.2`), ou version précise si l'utilisateur le veut |
| MariaDB | optionnel (pas imposé) ; par défaut dernière LTS (pas la rolling) |
| Téléchargements | automatiques ; sinon mode guidé (ouvre la page, surveille un dossier ou attend une validation) |
| Zip | sans binaires Apache/PHP/MariaDB, tout est téléchargé à l'installation |
| Fichiers | séparation fichiers gamp (écrasés) / générés (régénérés) / utilisateur (jamais dans le zip) |
| Conf Apache | sortie de `Apache24/` : binaires remplaçables, conf générée + conf utilisateur à part |
| Migration | depuis les anciens `.bat` et entre versions de gamp : migrations numérotées, rejouables, lancées au premier démarrage après mise à jour |
| MCP | `gamp mcp` ; outils par domaine, lecture et écriture séparées (`php_get` / `php_set`…) ; `doctor` pour dépanner ; SQL MariaDB (lecture garantie côté serveur, écriture dans un outil distinct) |
| Registre | CLI, menu, MCP et aide générés depuis un seul registre de commandes |
| PHP dans Apache | **mod_fcgid uniquement** (pas de mod_php, pas de cohabitation) : une version de PHP par site |
| Build PHP | **NTS** (adapté à FastCGI) ; PHP 5.x secondaire (dernier projet 5.6 en cours de migration) |
| Repo | GitHub **public** |
| CI | GitHub Actions sur runner Windows (admin) : Pester, tests d'intégration (service, fcgid, mise à jour par dézippage), release du zip sur tag ; `.githooks/post-merge` remplacé (ou gardé pour des tests locaux) |
| Sites | catch-all `<dossier>.localhost` + `[sites.<dossier>]` dans `gamp.ini` (`php`, `root`) ; **pas de détection automatique de `public/`** (2026-12-10 : trop de mécanique pour peu, `root = public` ou un `.htaccess` suffisent) ; commandes `site list|set|remove` (pas de `site add` : créer le dossier suffit) ; domaines « style prod » (fichier hosts) reportés |
| Redis | **non proposé** (pas de build Windows officiel, pas indispensable) |
| Mailpit | `gamp mailpit run` au premier plan (fenêtre ouverte tant qu'on l'utilise, Ctrl+C pour arrêter), pas de service Windows ; pas de raccourci `gamp mailpit` seul (2026-12-11 : même forme que `apache run` / `mariadb run`) ; écoute sur 127.0.0.1 seulement ; mails gardés entre deux lancements dans `tmp/mailpit.db` (`[mailpit] max`, 500) ; identifiants SMTP quelconques acceptés ; PHP : `SMTP = 127.0.0.1` et `smtp_port` de `[mailpit]` dans chaque `php.ini` |
| Nommage | `gamp self-update` (gamp lui-même, depuis les releases GitHub) ; `gamp upgrade [composant]` (Apache, PHP, MariaDB) : commande globale de l'étape 8 qui enchaîne les `install` ; mise à jour d'un composant = relancer son `install` (dernier correctif de la branche), pareil pour Apache, PHP et MariaDB (2026-12-11) |
| Dossiers par branche | `<composant>-<branche>` partout (`apache-2.4`, `php-8.6`, `mariadb-11.8`, `postgresql-17`) ; les `php8.x` existants sont renommés par la migration ; mise à jour de correctif sur place sans toucher à ce qui appartient à l'utilisateur (données MariaDB) ; `php.ini` et `my.ini` sont générés depuis `gamp.ini` |
| Bases de données | données dans le dossier de branche (`mariadb-11.8/data`) ; plusieurs branches installées possibles mais **une seule active à la fois** (même port, `gamp mariadb use <branche>`) ; plusieurs en parallèle = YAGNI |
| Changement de branche | nouvelle branche installée à côté ; migration des données **optionnelle** (copie du dossier `data` vers la nouvelle branche puis `mariadb-upgrade`, après un arrêt propre ; repli par sauvegarde/restauration si échec) ; **l'ancien dossier n'est jamais supprimé automatiquement** (un vieux projet peut en avoir besoin) ; installer une branche plus ancienne = installation vierge, aucune migration |
| PostgreSQL | composant optionnel géré comme MariaDB (zip officiel EDB sans installateur, `initdb`, service via `pg_ctl register`, `pg_dump`) |
| Composants étrangers | gamp ne touche jamais un composant qu'il n'a pas installé (ex. PostgreSQL installé par l'installateur EDB chez les collègues) ; `doctor` signale un conflit de port ; import optionnel et explicite (`gamp postgresql import`, sauvegarde de l'ancien puis restauration, désinstallation de l'ancien laissée à l'utilisateur) : Willy le fera pour son poste |
| Sauvegarde | `gamp backup` / `gamp restore` officialisent `dumps/` : un dossier par jour `dumps/mariadb/<aaaa-mm-jj>/` (un `.sql` par base, `_users.sql` pour les comptes et droits, `gamp-backup.json` quand c'est terminé), **7 jours glissants** (`[backup] keep_days`, 2026-12-11), relancée le même jour = remplace celle du jour ; Kopia appelle `gamp backup --max-age 24h` ; serveur arrêté = démarré le temps de la sauvegarde ; `db drop` et `restore --force` font d'abord une copie de la base dans le dossier du jour |
| Comptes MariaDB | base neuve : **root / root** (2026-12-11 : root sans mot de passe finit toujours par poser problème dans un projet), changé par `gamp mariadb password` (MariaDB + `gamp.ini` + `my.ini`) ; `my.ini` de la branche donne le compte aux clients (`mariadb` en terminal se connecte seul) ; compte `gamp_ro@localhost` (`SELECT`, `SHOW VIEW`) pour `db query` et le MCP |
| HTTPS | sans dépendance (PowerShell natif) ; CA ajoutée à `LocalMachine\Root` par `gamp https install` (admin, sans fenêtre de confirmation, tous les utilisateurs) ; **CA limitée par contrainte de noms à `localhost`, `*.localhost`, 127.0.0.0/8 et ::1** (inutilisable pour usurper un vrai site si sa clé fuit) ; clé de la CA non exportable dans le magasin `CurrentUser\My` (aucun fichier de clé) ; un certificat dont le SAN liste chaque dossier de `www/` (les navigateurs refusent `*.localhost`), refait par `apache start|restart|run|config` quand la liste change ; CA ajoutée aussi au `cacert.pem` de PHP |
| Réglages MariaDB | section ouverte `[mariadb.ini]` dans `gamp.ini` (comme `[php.ini]`), recopiée dans `my.ini` ; défauts dev : `innodb_buffer_pool_size` relevé, `innodb_flush_log_at_trx_commit = 2` ; pas de `skip-name-resolve` (gain nul en local, casse les comptes `@localhost`) |
| Xdebug | installé à la demande (`gamp php extension install xdebug`, source PECL) ; une fois installé : `xdebug.mode = develop,debug`, `start_with_request = trigger`, **`xdebug.control_socket = off`** (canal de contrôle d'Xdebug 3.5 responsable de la lenteur sous Windows, voir questions ouvertes) ; pas de commande on/off (coût ~×2,5 sur du calcul pur, mesuré) ; couverture PHPUnit : `php -d xdebug.mode=coverage vendor/bin/phpunit` (usage de Willy, inchangé) ; jamais `coverage` permanent. Validé par Willy le 2026-12-10 après mesure sur son `C:\gamp` (boucle de 2 M tours : 2 846 ms avec le canal, 359 ms en `debug` sans le canal, 292 ms en `develop`) |
| PHP en ligne de commande | `bin/php/current` = lien de dossier (jonction) vers la branche par défaut, réorienté par `gamp php use` : `php` reste un vrai `php.exe`, le PATH n'est jamais réécrit ; PATH **utilisateur** complété une seule fois, par l'assistant d'installation ou une commande explicite |
| Extensions PHP hors noyau | une seule source : `downloads.php.net/~windows/pecl/releases/<ext>/<version>/` (vérifié le 2026-12-10 : xdebug, imagick, apcu, redis, ssh2, pdo_sqlsrv, sqlsrv, opentelemetry ont tous un build 8.6 NTS vs18 x64) ; pas de PhpManager ; étape 4 découpée en 4a (PHP, `php.ini`, extensions livrées, Xdebug, cacert, fcgid) et 4b (autres extensions) |
| Branche git | toute la refonte sur `feature/gamp-core` jusqu'au bout ; nettoyage des anciens `.bat` à la fin (migration 0001) |
| AGENTS.md | règles écrites à la main (ce que `help` ne dit pas) + **index complet des commandes généré** depuis le registre (`tools/Update-AgentsMd.ps1`, un test échoue s'il n'est plus à jour) ; 2026-12-11 : une liste partielle pousserait l'IA à ne pas appeler `help` |
| PATH | `gamp path install` ajoute au PATH **utilisateur** la racine de gamp (commande `gamp`), `bin/php/current` et `bin/mariadb/current/bin` (2026-12-11) |
| Interfaces (2026-12-11) | MCP **indispensable** (Willy utilise beaucoup Claude Desktop) ; `-h`, `--help` et `/?` donnent l'aide d'une commande, `gamp <groupe>` seul (`gamp php`) liste ses commandes ; **menu console, pas de WPF** (validé sur prototype : pas de clignotement, souris) : `gamp` seul dans une console, trois colonnes (groupes, commandes, paramètres et résultat) générées depuis le registre, **jamais de bascule vers la ligne de commande ni de fenêtre en plus**, sauf les commandes au premier plan (`run`, `db shell`, `log --follow`) ouvertes dans un onglet de Windows Terminal ; chaque action lance `gamp <commande>` dans un processus caché (même chemin que la ligne de commande) et affiche la commande équivalente |
| Migration 0001 (2026-12-14) | **manuelle** : `gamp migrate --dry-run` puis `gamp migrate` (un lancement de gamp ne touche jamais les services ni les données ; il signale la migration en attente) ; les migrations entre versions de gamp, elles, sont automatiques ; anciens PHP inutilisables (builds TS pour mod_php) : PHP réinstallé en NTS, **seulement la branche active** (8.6), les autres plus tard à la demande ; MariaDB 10.11 **adopté sur place** (mis au dernier correctif 10.11, bases gardées), changement de branche plus tard avec `use --migrate` ; service MariaDB renommé `gamp-mariadb`, le script Kopia de Willy passe à `gamp backup --max-age 24h` (modifié par Willy, hors repo) ; mot de passe cherché dans l'ancien `my.ini` puis `%APPDATA%\MariaDB\my.cnf`, sinon demandé ; anciens dossiers gardés jusqu'à `gamp migrate --cleanup` (jamais un dossier qui contient `data/`) ; `.bat` connus supprimés directement |
| Page d'accueil (2026-12-14) | `http://localhost/` affiche la page de gamp, livrée dans `bin/gamp/www/index.php` (mise à jour par self-update) ; `www/index.php` ou `www/index.html` la remplacent ; l'ancienne page du repo (`www/index.php`) est abandonnée, plus rien de suivi dans `www/` |
| Scripts perso | `C:\gamp\scripts` et le nom de service `MySQL` ne sont pas des contraintes : Willy adaptera ses scripts |

## Recommandations en attente de validation

Aucune pour l'instant.

## Résultats de tests (2026-12-09, hors `C:\gamp`, en lecture seule)

- **UAC depuis Claude Code** : la fenêtre UAC s'affiche sur l'écran de l'utilisateur ; `Start-Process -Verb RunAs -Wait` attend le clic ; le résultat revient via un fichier. Un processus élevé ne renvoie pas sa sortie : il faut un relais (résultat JSON UTF-8 dans un fichier).
- **`IsInRole('Administrators')`** renvoie faux sur un Windows français : utiliser l'énumération.
- **LoadFile** (mod_php sans PATH) : sans LoadFile, curl, intl, openssl, pdo_pgsql, pdo_sqlite et sodium échouent ; avec un LoadFile par DLL de la racine PHP, tout charge. Devenu inutile si fcgid est retenu.
- **mod_fcgid 2.3.10** (Apache Lounge VS18) : un Apache, trois vhosts, PHP 7.4.33 / 8.2 / 8.6 en parallèle, un `php.ini` par vhost via `PHPRC`, Xdebug OK, aucun PATH nécessaire. 1re requête ~1,5 s (démarrage de php-cgi), puis 30 requêtes parallèles en 145 ms.
- **Orphelins php-cgi** : seulement si httpd est tué brutalement. Un arrêt du service (y compris à l'extinction du PC) les arrête. `doctor` devra détecter et nettoyer les orphelins après un crash.
- **Téléchargements automatisables** :
  - Apache : page `https://www.apachelounge.com/download/`, lien `httpd-2.4.x-…-Win64-VSxx.zip` (le `VSxx` change : le lire sur la page), SHA1 dans le `.txt` ; mod_fcgid aussi dans `/download/VSxx/modules/`.
  - MariaDB : API `https://downloads.mariadb.org/rest-api/mariadb/` (branches, statut LTS/Stable/RC, fin de support) puis `/<branche>/latest/` (zip `winx64` + SHA256).
  - VC Redist : `https://aka.ms/vc14/vc_redist.x64.exe` (à revérifier, `aka.ms/vs/17/…` pointe vers un autre fichier).
  - PHP : index `downloads.php.net/~windows/releases/` (déjà utilisé par `php-download-version.bat`).
- **PhpManager 1.36.2** : `Install-PhpExtension` exige un `php.ini` avec `extension_dir` valide.
- **HTTPS sans dépendance** (PowerShell 7 natif, Apache de `C:\gamp` sur 127.0.0.1:8443, tout nettoyé ensuite) :
  - CA créée par `New-SelfSignedCertificate` (sans admin), certificat de site signé par elle avec les sites en SAN, export PEM natif (`ExportCertificatePem`, clé CNG réimportée en mémoire pour `ExportPkcs8PrivateKeyPem`).
  - Ajout à `CurrentUser\Root` : sans admin mais **fenêtre de confirmation Windows** (à l'ajout et au retrait) ; le retrait via `Remove-Item Cert:\…` échoue (« interface utilisateur non autorisée »), passer par `X509Store` ; Windows recopie la CA dans `CurrentUser\CA`, à nettoyer aussi.
  - .NET valide la chaîne ; un nom hors SAN est bien refusé (`SEC_E_WRONG_PRINCIPAL`).
  - `curl.exe` de Windows (Schannel) refuse faute de liste de révocation (`CRYPT_E_NO_REVOCATION_CHECK`) : normal pour une CA locale, contournable par `--ssl-revoke-best-effort` ; les navigateurs ne bloquent pas sur ce point (à confirmer en vrai).
  - Firefox (>= 120) fait confiance par défaut aux racines ajoutées au magasin Windows (notes de version) ; **testé : Firefox 161, Edge/Chrome et le navigateur intégré de VS Code acceptent le certificat (CA dans `LocalMachine\Root`), un nom hors SAN affiche bien une erreur de certificat**.
- **PostgreSQL** : EDB publie des zips sans installateur avec SHA256 (`get.enterprisedb.com/postgresql/postgresql-<version>-windows-x64-binaries.zip`, vu pour 15 à 19).
- **MariaDB** (doc officielle) : sauter des versions majeures lors d'une mise à jour sur place est supporté pour un serveur seul (avec `mariadb-upgrade`) ; revenir en arrière n'est pas supporté (format sur disque, tables système).

## État de l'existant

- Repo (Google Drive) = dossier de dev, on peut tout casser. **Ne jamais écrire dans `C:\gamp`** (installation réelle quotidienne, pas un repo git, scripts plus anciens que le repo).
- `C:\gamp` contient aussi `bin/apache/apache-ca-install.ps1` (certificat auto-signé `localhost` dans `LocalMachine\Root`) et `conf.d/20-https.conf` : à reprendre dans la refonte.
- `C:\gamp\dumps` et `C:\gamp\scripts` : sauvegarde perso de Willy, **hors périmètre mais à ne pas casser**. `scripts/kopia-before-gamp.ps1` (action avant snapshot Kopia) lance `backup-databases.ps1`, qui écrit un `.sql` par base dans `dumps/mariadb/`. Dépendances sur gamp :
  - client cherché par `C:\gamp\bin\mariadb\mariadb-*\bin` (le dernier par ordre alphabétique) ;
  - service testé sous le nom `MySQL` (s'il change, le dump est sauté avec un simple WARN : sauvegarde perdue en silence) ;
  - connexion `127.0.0.1`, port par défaut, identifiants dans `%APPDATA%\MariaDB\my.cnf`.
- Service MariaDB actuel : `MySQL`, binaire `bin\mariadb\mariadb-10.11\bin\mysqld.exe`, **données dans `bin\mariadb\mariadb-10.11\data`** (dans le dossier de version). Un `mariadb-11.8.6-winx64` est aussi présent (c'est lui dans le PATH et celui que prend le script de sauvegarde).
- Autre service sur le poste : `postgresql-x64-17` (hors gamp).
- `www/` contient des dossiers avec points et tirets (`bayeuxshuttle.com-api`, `equine-quest.com`) et des fichiers (`.code-workspace`, `index.php`).
- Bug actuel : le zip contient `Apache24/conf/extra/conf.d/00-php-version.conf`, une mise à jour par dézippage réinitialise la version PHP.
- `dist/gamp.zip` est généré par `.githooks/post-merge` après un merge dans `main` (`git archive`).

## Conception

### Fichiers

| Catégorie | Exemples | Dans le zip | À la mise à jour |
|---|---|---|---|
| gamp | `gamp.cmd`, `bin/gamp/**`, `bin/gamp/gamp.ini.dist` | oui | écrasés |
| générés | `bin/apache/conf/httpd.conf`, `bin/apache/conf/gamp/*.conf`, `php.ini` des versions | non | régénérés depuis `gamp.ini` |
| utilisateur | `gamp.ini`, `bin/apache/conf/user/*.conf`, `bin/apache/vhosts/*.conf`, `www/`, données MariaDB | jamais | intacts |

```
gamp.cmd  gamp.ini  README.md  AGENTS.md
bin/gamp/                      code, modèles, gamp.ini.dist, migrations, composants
bin/apache/apache-2.4/         binaires seuls (Apache lancé avec -f), contenu de Apache24/ du zip + mod_fcgid.so
bin/apache/conf/               httpd.conf + gamp/ (généré) + user/ (utilisateur)
bin/apache/vhosts/             vhosts explicites (utilisateur)
bin/php/php-<branche>/         une branche par dossier ; bin/php/cacert.pem partagé
bin/mariadb/ …                 optionnel
www/  logs/  tmp/  dumps/      dumps/ : sauvegardes de gamp backup (utilisateur)
```

### gamp.ini

- Référence complète et commentée livrée dans `bin/gamp/gamp.ini.dist`.
- `gamp.ini` créé au premier lancement ; après mise à jour, les nouvelles options y sont ajoutées en commentaire sans toucher aux valeurs.
- Option absente = valeur par défaut.
- Ouverture : `[php.ini]` accepte n'importe quelle directive (recopiée telle quelle) ; listes de modules Apache et d'extensions PHP ouvertes ; directives Apache libres dans `conf/user/`.

### Composants

- Apache (obligatoire), PHP, MariaDB, Mailpit… : chacun optionnel, dans `bin/gamp/components/<nom>/`, ajoute ses commandes au registre.
- L'assistant d'installation demande quels composants installer.

### Sites

- Catch-all : `www/<dossier>` accessible en `http(s)://<dossier>.localhost` sans aucune config (`mod_vhost_alias`, `VirtualDocumentRoot ".../www/%-2+"`, `ServerAlias *.localhost`).
  - `www/site1` → `site1.localhost` ; `www/www.mondomaine.com` → `www.mondomaine.com.localhost`.
  - `*.localhost` pointe vers 127.0.0.1 dans les navigateurs sans toucher au fichier hosts.
- `http://localhost/<dossier>/` continue de marcher (DocumentRoot `www/`).
- Réglages par site dans `gamp.ini` (`[sites.<dossier>]` : version PHP, sous-dossier public…) : gamp génère un bloc dédié prioritaire sur le catch-all.
- Commandes `gamp site list|add|set|remove`, aussi dans le menu et le MCP.
- Domaine sans `.localhost` (style prod) : vhost explicite + fichier hosts (admin).

### HTTPS local

- CA locale gamp créée une fois et ajoutée au magasin de confiance Windows (comme `symfony serve` ou mkcert).
- Certificats signés par cette CA, avec la liste des sites en SAN, régénérés quand un site apparaît (les wildcards `*.localhost` sont refusés par les navigateurs).
- Reprend et remplace `apache-ca-install.ps1`.

### Mise à jour, migration, distribution

- Fichier d'état avec la version de gamp ; migrations en attente exécutées au premier lancement.
- Migration 0001 : version PHP active → `gamp.ini`, conf Apache déplacée, passage à fcgid, PATH machine nettoyé, service mis à jour (`-f`, droits utilisateur), anciens `.bat` supprimés.
- Le zip exclut les fichiers de dev (`export-ignore`) ; un test dézippe le zip sur une fausse installation.

### Services et droits

- À l'installation (admin) : droits de démarrage/arrêt des services donnés à l'utilisateur (`sc sdset`) → usage quotidien sans UAC.
- PATH utilisateur (pas machine) pour `php`, `mariadb` en terminal.
- Arrêt propre (service ou `httpd -k shutdown`) ; l'extinction du PC arrête les services proprement.

### AI friendly

- Commandes non interactives, `--json` partout, codes de sortie fixes, erreurs sur stderr, `help --json`, commandes rejouables, `--dry-run` pour le destructif.
- Commande nécessitant l'admin sans élévation possible : échec immédiat avec code dédié.
- `AGENTS.md` à la racine.

### Règles de non-régression

- Ne jamais supprimer un fichier ou dossier inconnu : le nettoyage (migrations, mises à jour) ne touche que les fichiers listés comme appartenant à gamp.
- Changer un nom de service, un chemin de binaire ou de données = migration explicite, annoncée, avec sauvegarde préalable pour les données.

## Questions ouvertes

1. À tester pendant l'implémentation : arrêt du service Apache avec fcgid (fcgid avec PHP 5.6 et 7.4 : testé, OK).
2. À mesurer à l'étape 3 : OPcache avec fcgid (cache partagé ou non entre les `php-cgi` d'une même version ; effet de `opcache.file_cache` après l'arrêt d'un processus inactif) et réglages fcgid (processus gardés en vie).
3. Xdebug : constat 2026-12-10 sur le `C:\gamp` actuel (mod_php 8.6 TS, service LocalSystem), Xdebug 3.5.3 simplement chargé en `debug` + `trigger`, sans session de débogage : boucle PHP ~50 à 100 fois plus lente, phpMyAdmin 1,2 s au lieu de 0,24 s, pages à 6 s voire 30 s (timeout). Même `php.ini` en ligne de commande : pas de pénalité notable. Xdebug retiré à la main (`;zend_extension=xdebug`, sauvegarde `php.ini.bak-20261210-xdebug`) : iAdapt sous 100 ms. À mesurer à l'étape 4 sous fcgid (php-cgi NTS) : sans Xdebug, Xdebug `off`, `develop` (var_dump lisible, demandé par Willy), `debug` + `trigger`. Besoin : déboguer sans manipulation lourde (pas de « décommenter + redémarrer » à chaque séance). Pistes : Xdebug seulement pour un site (`php.ini` par vhost via `PHPRC`), ou un second nom d'hôte « debug » servi par un php-cgi avec Xdebug, sans redémarrage ; `dump()` de Symfony VarDumper comme alternative au var_dump de Xdebug. Orientation retenue avec Willy (2026-12-10) : `debug` activé à la demande par une commande gamp ; `develop` sur le web seulement si la mesure le permet ; si un `php.ini` propre à la ligne de commande est retenu (Xdebug chargé en `off`, pour que `php -d xdebug.mode=coverage …` reste inchangé), gamp le génère depuis la même source que celui du web, seule différence le chargement de Xdebug : Willy refuse deux fichiers maintenus à la main (une IA en ligne de commande doit retrouver les mêmes erreurs que le web) ; sinon une seule config et `-d zend_extension=xdebug` dans la commande de couverture ; `profile` et `trace` hors périmètre ; pas d'extension maison ni d'`auto_prepend_file` pour rendre `var_dump` lisible. Issue : si Xdebug est raisonnable sous fcgid, `develop` possible sur le web ; sinon `var_dump` brut (ou Xdebug activé à la demande, avec sa lenteur), VarDumper restant au choix de chaque projet.
   - **Cause trouvée (2026-12-10)** : le canal de contrôle d'Xdebug 3.5 (`xdebug.control_socket`, interrogé en permanence ; bug connu sous Windows, corrigé en partie en 3.5.1) ; ne touche pas la ligne de commande. Mesuré sous fcgid (php-cgi 8.6 NTS, Xdebug 3.5.3, boucle de 2 M tours, médianes bruitées) : sans Xdebug ~120 ms ; Xdebug `off` ~115 ms ; `debug` + `trigger` ~280 ms, ~2 500 ms avec le canal actif ; `develop` ~300 ms, ~1 600 ms avec le canal actif. `xdebug.control_socket = off` mis par défaut dans `gamp.ini.dist`. Décidé : `develop,debug` (même coût que `develop` seul, mesuré), voir décisions.
4. Antivirus : rien pour l'instant (lenteur expliquée par Xdebug, Defender coupé sans effet mesurable le 2026-12-10). Pistes gardées si besoin : jamais le dossier `www` entier (code Composer, uploads) ; exclure seulement les données MariaDB et les processus `httpd.exe` / `php-cgi.exe`, en option à l'installation, après mesure du gain.
5. phpMyAdmin / Adminer comme composant facultatif (idée 2026-12-11, hors plan) : Willy mitigé, chaque version de phpMyAdmin dépend des versions de PHP qu'elle supporte. Piste : un site `pma.localhost` épinglé sur une branche PHP compatible (`[sites.pma] php`), version de phpMyAdmin choisie selon cette branche. Adminer (un seul fichier PHP) plus simple. À trancher plus tard.

## Avancement

- **Étape 1 (socle)** : fait. `gamp.cmd` (installe pwsh via winget s'il manque), `bin/gamp/` (registre, CLI, sortie texte/JSON, codes de sortie, `gamp.ini` + `gamp.ini.dist`, relais d'élévation), commandes `help`, `version`, `config path|get|set|sync`, `admin check` ; 42 tests Pester ; CI GitHub Actions ; `AGENTS.md`.
  - Choix faits en cours de route : JSON en ASCII (accents échappés) pour être lisible quelle que soit la console ; `--no-elevate` pour échouer (code 3) au lieu d'afficher l'UAC ; une section se désigne comme dans le fichier (`sites."www.exemple.com"`) et la clé à part (`gamp config set <section> <cle> <valeur>`) ; sections ouvertes sans avertissement : `[php.ini]` et `[sites.*]` ; `export-ignore` sur `tests/`, `docs/`, `.github/`, `.githooks/`.

- **Étape 2 (téléchargements)** : fait. Sources déclarées par composant (`bin/gamp/components/<nom>/source.ps1`) : `php`, `apache`, `mod_fcgid`, `mariadb`, `postgresql`, `mailpit`, `vcredist` ; commandes `download list [composant]` et `download get <composant> [version]` ; cache `tmp/downloads/` ; tests hors ligne + tests `Online` (CI, non bloquants).
  - Faits constatés (2026-12-09) :
    - Apache Lounge redirige l'user-agent de PowerShell vers `http://localhost/` : gamp envoie le sien (`gamp/<version>`). Seule la dernière version d'Apache est en ligne ; pas de `.txt` de sommes pour les modules (mod_fcgid vérifié par HTTPS seulement).
    - PHP : `releases.json` (dernière version de chaque branche, SHA256, clé `nts-vs18-x64` pour 8.6) ; `archives/` sans somme ; état des branches via `php.net/releases/states.php`.
    - MariaDB : 12.3 est la LTS la plus récente (défaut) ; les branches en fin de vie (10.6) ne sont plus dans l'API.
    - PostgreSQL EDB : plusieurs builds par version (`17.12-1` à `-3`), on prend le plus haut ; `.sha256` absent pour les anciennes versions.
    - Mailpit : SHA256 dans le champ `digest` de l'API GitHub ; zip au nom fixe, renommé `mailpit-<version>-…` dans le cache.
  - Mode guidé : en console, si le téléchargement échoue, gamp ouvre la page et surveille `tmp/downloads/` et le dossier Téléchargements (copie, ne déplace pas) ; hors console (`--json`), erreur `download_failed` avec la page, le nom du fichier et le dossier où le déposer. Limite : si la page de versions elle-même est inaccessible ou a changé de format (`source_invalid`), pas de mode guidé, l'erreur donne la page.
- **Étape 3 (Apache + fcgid)** : fait (testé à la main le 2026-12-10 : service créé et supprimé avec UAC, start/stop/restart/status sans UAC, `apache run`).
  - Commandes : `apache status|install|config|test|start|stop|restart|run`, `apache service install|remove` (admin), `vcredist status|install` (admin).
  - Installation : préparée à côté (`.apache-2.4.new`), Apache en place arrêté le temps de l'échange, ancien dossier mis de côté puis supprimé, retour arrière si la configuration est refusée ; `gamp-component.json` marque le dossier comme appartenant à gamp (un dossier sans ce fichier n'est jamais touché). Runtime Visual C++ manquant détecté au lancement de `httpd -v` (erreur `vcredist_required`).
  - Configuration : `bin/apache/conf/httpd.conf` généré, testé par `httpd -t` dans un dossier de préparation avant d'être mis en place ; inclut `conf/gamp/*.conf` (généré, étapes suivantes), `conf/user/*.conf` et `vhosts/*.conf` (utilisateur). Nouvelles options `[apache] allow` (local et/ou IP, reprend le `Require ip 192.168.0.0/16` de l'existant ; `local` seul = écoute sur 127.0.0.1 et ::1 uniquement, sans alerte du pare-feu Windows, constatée au premier test) et `[apache] service` (défaut `gamp-apache`).
  - Journaux : `logs/apache-error.log` et `logs/apache-access.log` par `rotatelogs` (15 × 5 Mo), lancé sans shell (`||`) pour supporter un chemin avec espaces (testé).
  - Service : `httpd -k install -n <service> -f <conf>` puis droits démarrer/arrêter donnés aux utilisateurs connectés (`IU`, `sc sdset`) : start/stop/restart sans UAC. Un service qui ne pointe pas vers cet Apache n'est jamais touché.
  - Tests : unitaires + tag `Integration` (installation réelle, `apache run`, service si administrateur : testé seulement en CI).
  - Limite connue : Ctrl+C dans `apache run` laisse `cmd.exe` demander « Terminer le programme de commandes (O/N) ? » (vient de `gamp.cmd`) ; Apache est déjà arrêté, les deux réponses sont sans effet. À revoir avec le lanceur (étape menu).

- **Étape 4a (PHP)** : fait (testé par Willy le 2026-12-10 : 8.6 + 8.2, `php use`, lanceurs, page servie par fcgid, HTTPS par cacert).
  - Commandes : `php list|install|remove|use|config|cacert`, `php extension install <nom> [branche]` (PECL).
  - `bin/php/php-<branche>` (NTS, marqueur `gamp-component.json`), `php.ini` généré depuis `php.ini-development` + `[php.ini]` / `[php.ini."<branche>"]` + `[php.extensions]` (liste d'une branche = remplace la commune), testé par `php.exe` avant mise en place ; chemins remis entre guillemets (gamp.ini perd les guillemets) ; `zend_extension` en chemin absolu ; `gd` → `gd2` avant PHP 8 ; `opcache` ajouté à la liste par défaut (intégré à partir de 8.5).
  - `bin/php/current` (jonction) et `bin/php/php<branche>.cmd` (marqués, les orphelins de gamp sont supprimés) ; PATH non touché.
  - Apache : fragment `conf/gamp/php.conf` (mécanisme de fragments générés par les composants) : `FcgidWrapper` vers le `php-cgi.exe` de la branche par défaut, chemin entre guillemets échappés (mod_fcgid découpe sur les espaces, constaté), `SystemRoot`/`TEMP` passés à php-cgi, délais longs (débogage), corps jusqu'à 1 Go.
  - Mise à jour d'une branche : service Apache arrêté le temps de l'échange ; refus si un php.exe / php-cgi.exe de l'utilisateur tourne depuis la branche ; extensions PECL reprises.
  - Extensions PECL : stable la plus récente ayant un build pour la branche (préversion à défaut), DLL de dépendances (imagick) copiées à côté de `php.exe` sans écraser celles de PHP ; pas de somme publiée (avertissement).
  - Tests : unitaires + `Integration` (installation réelle, Xdebug, page servie par fcgid avec un chemin à espaces).

- **Étape 4b (extensions)** : fait (testé par Willy le 2026-12-10 : 4 branches, `extension list`, apcu installée puis retirée).
  - `php extension list [branche]` (intégrée / livrée / PECL ; toujours / activée / disponible / absente) et `php extension remove <nom> [branche]` (PECL seulement ; dépendances partagées gardées ; sortie de `enabled` quand plus aucune branche ne la fournit).
  - Extensions compilées dans PHP (`php -n -m`, ex. `zip` en 7.4) : comptées comme chargées, sans ligne ni avertissement.
  - Testé dans un dossier à espaces : imagick 3.8.1 sur 8.6 (ImageMagick 7.1.1, 273 formats, PNG généré) ; PHP 7.4.33 + Xdebug 3.1.3 et **PHP 5.6.40 + Xdebug 2.5.5 servis par fcgid** (question ouverte 1 : fcgid avec PHP 5.x, résolue) ; réinstallation (`--force`) qui reprend les extensions PECL ; retrait d'imagick.
  - Limites : les lanceurs `.cmd` passent mal du code `-r` avec guillemets depuis PowerShell (utiliser un fichier ou `php.exe`) ; `sqlsrv`/`pdo_sqlsrv` demandent en plus le pilote ODBC Microsoft du système (non installé par gamp, avertissement à l'installation s'il manque ; le pilote « SQL Server » livré avec Windows ne suffit pas).

- **Étape 5 (sites et HTTPS)** : fait (testé par Willy le 2026-12-11 dans Chrome, Edge et Firefox : CA reconnue, `_` et points dans le nom acceptés, PHP 7.4 et 8.6 côte à côte, nom absent du certificat refusé `ERR_CERT_COMMON_NAME_INVALID`, UAC seulement pour `https install|remove`).
  - Commandes : `site list|set|remove`, `https install|remove|status` ; `apache start|restart|run` régénèrent maintenant la configuration (sites, certificat) avant de démarrer.
  - Fragment `conf/gamp/sites.conf` : hôte `localhost` (www/, hôte par défaut), hôtes dédiés des sections `[sites.<dossier>]` (`DocumentRoot` sur `root`, `FcgidWrapper` vers la branche `php`), puis catch-all `*.localhost` (`VirtualDocumentRoot www/%-2+`) ; les mêmes en HTTPS (`[apache] https_port`, 443) quand la CA existe. Réglage invalide (branche absente, sous-dossier absent) : avertissement, site laissé au catch-all.
  - Testé (dossier à espaces, ports 18080/18443, CA créée dans le magasin utilisateur sans l'ajouter à `Root`, curl d'OpenSSL de PHP avec le `cacert.pem` de gamp) : catch-all, `root = public`, `php = 7.4` à côté de 8.6, `gest_tickets.localhost`, `equine-quest.com.localhost`, `127.0.0.1`, `::1` en HTTP et HTTPS ; `DOCUMENT_ROOT` juste avec `VirtualDocumentRoot` ; nom absent du certificat refusé ; contrainte de noms appliquée par Windows (`HasNotPermittedNameConstraint` pour un certificat `www.google.com` signé par la CA).
  - Non testé dans les navigateurs : la contrainte de noms elle-même (il faudrait un certificat hors `localhost` signé par la CA) ; vérifiée par le moteur de Windows.

- **Étape 6 (MariaDB)** : fait (testé par Willy le 2026-12-11 : `mariadb service install|remove` avec UAC, `mariadb start|stop`, `db list` et `backup` par le service sans UAC).
  - Commandes : `mariadb status|list|install|use|remove|config|password|start|stop|restart|run`, `mariadb service install|remove` (admin), `db list|create|drop|query|exec|shell`, `backup`, `restore`.
  - Dossiers : `bin/mariadb/mariadb-<branche>/` (zip `winx64`), `data/` dedans, `my.ini` généré dans le dossier de la branche (lu aussi par ses clients : constaté, le client lit `<dossier d'installation>/my.ini` sans option) ; `bin/mariadb/current` = jonction vers la branche active, par laquelle passe le service : `mariadb use` change de branche sans admin.
  - Base neuve : `mariadb-install-db --datadir --password` (pas de `--service`), son `data/my.ini` remplacé par celui de gamp, base `test` retirée, `gamp_ro` créé. Constaté sur 12.3.4 : root existe pour `localhost`, `127.0.0.1`, `::1` et le nom du poste, avec `OR gssapi USING 'SID:BA'` (les administrateurs Windows se connectent sans mot de passe) ; `mariadb password` passe par `SET PASSWORD` pour garder ce mode.
  - Mise à jour (`install` sur une branche installée) : MariaDB arrêté, binaires préparés à côté puis échangés, `data/` (et `data.avant-migration-*`) repris, `mariadb-upgrade`, retour arrière si échec.
  - `use <branche> --migrate` : copie `data/` de la branche active vers une branche plus récente puis `mariadb-upgrade` ; refusé vers une branche plus ancienne ; bases déjà présentes dans la cible : `--force`, elles restent dans `data.avant-migration-<date>`.
  - SQL : client `--xml` (NULL distinct de la chaîne vide), sortie en UTF-8 ; `db query` refusé en écriture par le serveur (erreur `sql_error`).
  - Sauvegarde : `mariadb-dump --single-transaction --routines --triggers --events --hex-blob --databases <base>` (le fichier recrée la base avec son jeu de caractères), comptes par `--system=users --insert-ignore` (`CREATE USER IF NOT EXISTS` : restaurer ne touche pas aux comptes existants).
  - Testé (dossier à espaces, port 13306, sans service) : install 12.3 puis 11.8, `use`, `--migrate` 11.8 → 12.3, `remove`, mot de passe avec `"` et `\`, sauvegarde, `--max-age`, restauration, `db drop`, mise à jour sur place ; 15 tests (unitaires + `Integration`).
  - Reste : reprise du MariaDB 10.11 de `C:\gamp` (migration 0001, étape 10 : son mot de passe root devra être dans `[mariadb] password`).

- **Étape 7 (Mailpit)** : fait (testé par Willy le 2026-12-11).
  - Commandes : `mailpit install` (installe ou met à jour, refusé si Mailpit tourne), `mailpit run`, `mailpit status`.
  - Lancement : `--listen` et `--smtp` sur 127.0.0.1 (par défaut Mailpit écoute sur toutes les interfaces : alerte du pare-feu, mails lisibles depuis le réseau), `--database tmp/mailpit.db`, `--max`, `--smtp-auth-accept-any --smtp-auth-allow-insecure` (un `MAILER_DSN` avec identifiants marche tel quel).
  - Testé : SMTP avec `AUTH PLAIN`, mail gardé après redémarrage (5 tests, dont 2 `Integration`) ; `mail()` de PHP 8.6 reçu par Mailpit 1.35.0 sans réglage.

- **Étape 8 (commandes globales)** : fait (testé par Willy le 2026-12-11 : `install` en mode questions, une seule fenêtre UAC pour les deux services et le HTTPS, démarrage, `status`, `doctor`, `upgrade --dry-run`, `log`, `path`, `stop`).
  - `AGENTS.md` : règles + index généré des 72 commandes ; `tests/Agents.Tests.ps1` vérifie qu'il est à jour.
  - Commandes : `install` (guidé ; `install system` pour les étapes administrateur), `status`, `start|stop|restart` (services Apache et MariaDB ; composant sans service signalé, pas en erreur), `upgrade [composant] [--dry-run]`, `log apache|access|php|mariadb [--lines] [--branch] [--follow]`, `path status|install|remove`, `doctor [--fix]`.
  - `install` : questions en console pour ce qui n'est pas en option ; sans console, Apache + dernière branche de PHP + options données ; rejouable (déjà installé = sauté, mises à jour par `upgrade`) ; une fenêtre UAC pour services + HTTPS, plus une avant si le runtime Visual C++ manque (Apache, PHP et MariaDB ne s'installent pas sans).
  - `doctor` : configuration, runtime, `httpd -t`, services (absents, étrangers, arrêtés), ports pris par un autre programme (nommé), `php.ini`, jonctions `current`, `php-cgi` orphelins, CA et certificat, ports de Mailpit, PATH (dossiers absents, autre `php.exe`/`mariadb.exe` trouvé avant) ; `--fix` : orphelins arrêtés, jonctions refaites.
  - PATH : écrit dans `HKCU\Environment` en gardant le type `REG_EXPAND_SZ` (les `%...%` restent intacts), ajouts en fin de liste, puis message `WM_SETTINGCHANGE` (nouvelles consoles).
  - Constaté sur le poste de Willy : `php.exe` et `mariadb.exe` de l'ancien `C:\gamp` passent avant (PATH du système) : à nettoyer par la migration 0001 ; `doctor` les signale.
- **Étape 9a (menu)** : fait (testé par Willy le 2026-12-14 : Apache, PHP, MariaDB, install, remove, config, extensions, SQL, commandes générales, onglet de `mailpit run`, UAC ; aide du champ sélectionné sur une ligne fixe en bas).
  - `commands/menu.ps1` : `gamp` seul (console non redirigée, sans `--json`) ou `gamp menu [--no-mouse]` ; groupes depuis le premier mot des commandes (`backup`/`restore` dans Bases, Général dans l'ordre d'usage) ; formulaire par paramètre (case, liste ←→, texte libre ; `""` = valeur vide) ; résultat dans la 3e colonne, défilable à la molette ; état (`status --json`) rafraîchi après chaque commande.
  - Rendu sans clignotement : écran alternatif, curseur en haut, chaque ligne réécrite (`ESC[K`) en une seule écriture (mode synchronisé 2026) ; souris : entrée VT + SGR 1006, appui seul (le relâchement doublait les clics du prototype).
  - Processus enfant : entrée fermée, donc `install` sans questions (les cases du formulaire font foi) et pas de mode guidé de téléchargement (`download_failed` affiché) ; Ctrl+C lu comme une touche (plus de question de `cmd.exe`).
  - Registre : `-Foreground` (run, `db shell` ; `Foreground` sur un paramètre : `log --follow`) et `Choices` (branches installées, sites, bases lues sur le disque) ; `/?` en plus de `-h` ; `gamp php` liste les commandes du groupe.
- **Étape 9b (MCP)** : fait ; testé par Willy dans Claude Desktop le 2026-12-14 (outils listés, état, extensions, création de base et service MariaDB avec UAC, lecture de table). Reste : un `install` long.
  - `commands/mcp.ps1`, `gamp mcp` : stdio, une ligne JSON par message ; révision **2026-07-28** (`server/discover`, version dans `_meta`, `-32022` pour une version inconnue) et anciennes (`initialize` 2024-11-05 à 2025-11-25, `ping`).
  - 24 outils : `<groupe>_read` / `<groupe>_write` pour chaque groupe du menu (`gamp_*` pour Général), arguments `command` (enum) + `arguments` (paramètres par nom) ; description générée (résumés, paramètres, admin) ; `readOnlyHint` sur les outils de lecture ; commandes au premier plan exclues.
  - Chaque appel lance `gamp <commande> --json` dans un processus caché (comme le menu) : `structuredContent` = enveloppe, `isError` = `!ok` ; UAC sur l'écran pour les commandes admin.
  - Configuration de Claude Desktop : `pwsh -NoProfile -ExecutionPolicy Bypass -File <racine>\bin\gamp\gamp.ps1 mcp` (un client Node refuse de lancer un `.cmd` sans shell).
  - `gamp mcp install|remove [--config]` écrit cette entrée (`mcpServers.gamp`) dans `claude_desktop_config.json` : installeur classique (`%APPDATA%\Claude`) ou Microsoft Store (`%LOCALAPPDATA%\Packages\Claude_*\LocalCache\Roaming\Claude`, ou `%LOCALAPPDATA%\Claude-Data\claude_*` constaté chez Willy) ; reste du fichier gardé, copie `.bak-gamp-<date>`, JSON illisible refusé. Groupe « Claude Desktop » du menu, question de `gamp install` (`--claude`) si Claude Desktop est présent ; absent des outils MCP.
  - Limites : appels traités un par un, annulation ignorée ; un `install` long peut dépasser le délai du client (à vérifier).
- **Étape 10a (migration)** : faite ; répétition générale réussie par Willy le 2026-12-14 sur une copie de `C:\gamp` (12 bases reprises, MariaDB 10.11.6 → 10.11.20, PHP 8.6 NTS avec imagick et Xdebug, HTTPS). Corrigé après : liste des extensions écrite après PHP (faux avertissements), anciens dossiers repérés avant la migration.
  - `lib/Migration.ps1` : `gamp.state.json` à la racine (version de gamp, migrations passées) ; au lancement, migration qui ne concerne pas l'installation marquée, migration automatique appliquée, migration manuelle signalée en avertissement ; nouvelle version de gamp = nouvelles options ajoutées en commentaire à `gamp.ini`.
  - `migrations/0001-bat.ps1`, `gamp migrate [--dry-run] [--mariadb-password] [--cleanup]` : lit l'ancienne installation (ports, `Require ip`, HTTPS, `PHP_VERSION`, extensions et directives du `php.ini` différentes de `php.ini-development`, chemins ramenés à `{root}`, dossier MariaDB qui porte les bases, son port et ses directives, services qui lancent `Apache24` ou `mariadb-*`, PATH système), plan lisible, puis : copie de sécurité (`dumps/migration-0001-<date>` : confs, `php.ini`, `my.ini`, `services.json` + `restaurer-services.cmd`, PATH système, données MariaDB), réglages dans `gamp.ini` (une option déjà présente est gardée), Apache et PHP installés à côté, extensions PECL, puis une fenêtre UAC (`migrate system`) : anciens services arrêtés et supprimés, MariaDB renommé si besoin, adopté (marqueur `adopted-<version>`) et mis à jour sur place, `gamp_ro`, services de gamp, HTTPS, ancien certificat retiré (seulement si l'ancien service Apache était celui de cette racine), PATH système nettoyé, démarrage ; enfin PATH utilisateur et anciens `.bat` supprimés. Rejouable après une erreur (MariaDB adopté repris).
  - 8 tests (fausse ancienne installation) ; la répétition sur une copie de `C:\gamp` valide le reste (téléchargements, services, données réelles).
  - Pare-feu : `apache service install` crée la règle entrante `<service>` (groupe `gamp`, réseaux privés, ports d'Apache, adresses de `[apache] allow`) quand `allow` ouvre au réseau ; mise à jour ou retirée au même endroit, retirée par `service remove` ; `apache config` prévient si elle n'est plus à jour. Un service n'a pas de question du pare-feu : sans règle, le réseau local serait bloqué sans rien dire.
- **Étape 10b (distribution)** : codée.
  - `gamp self-update [version] [--check] [--force]` : release GitHub (asset `gamp.zip`, SHA256 du champ `digest`, source `gamp` de `download list`), extraction dans `tmp/self-update`, sauvegarde puis miroir de `bin/gamp` et copie des fichiers de la racine du zip (`gamp.cmd` seulement s'il change), retour arrière si la copie échoue, puis premier lancement de la nouvelle version (migrations, options nouvelles). Refusé dans un dépôt git.
  - `gamp.cmd` : lancement de PowerShell et sortie sur une seule ligne (`& CALL EXIT /B %%ERRORLEVEL%%`), car cmd relit le fichier après chaque commande et self-update peut le remplacer.
  - Zip : `tools/Build-Release.ps1` (`git archive`, `export-ignore` : tests, docs, outils, `.github`, `www/`, `dist/`, `.git*`) ; CI : un tag `1.2.3` (ou `v1.2.3`) publie la release avec `gamp.zip`, la version du tag écrite dans son `bin/gamp/VERSION` (pas de `bin/gamp/VERSION` dans le dépôt, gamp y affiche `0.0.0-dev` ; GitFlow de Willy : `develop` → `main` sans branche release, version donnée par le tag ; tag avec suffixe `1.2.0-beta.1` = pré-release GitHub, à rendre installable par `self-update <version>` le jour de la première bêta). Hook `post-merge` et `dist/gamp.zip` local abandonnés.
  - Repo nettoyé : anciens `.bat`, `.url`, `Apache24/conf`, installeur Ninite ; README réécrit.
  - 5 tests : contenu du zip, dézippage par-dessus une installation (fichiers de l'utilisateur intacts), fichiers remplacés par self-update, `--check`, refus dans un dépôt git.
- **Page d'accueil** : `bin/gamp/www/index.php`, refaite le 2026-12-15 après comparaison avec l'ancienne page (validée par Willy). En-tête fixe : icône SVG, version, pastilles des services (Apache et ports, PHP NTS/ZTS et branche par défaut, MariaDB, Mailpit ; vert s'il répond), recherche approximative (Entrée ouvre le premier, Échap efface). Trois colonnes : Sites (📁/🔗, clic = `https://<dossier>.localhost` s'il est dans le certificat, sinon `http://<dossier>.localhost` si le nom est un hôte valide, sinon `localhost/<dossier>/` ; menu ⋯ pour forcer l'une des trois, choix impossible grisé avec la raison ; badge seulement si branche PHP ≠ défaut ou sous-dossier), Fichiers de `www/` (sans `index.*` ni `.code-workspace`), Outils (PHP infos = phpinfo + xdebug_info, Diagnostic, phpMyAdmin/Adminer de `www/`, Mailpit). Diagnostic : extensions, HTTPS sortant (cacert), HTTPS local (PHP fait confiance à la CA de gamp), MariaDB, Mailpit, Imagick, Xdebug, OPcache, sockets, heure, avec la commande gamp qui corrige. Servie par `Alias /.gamp/` et, dans l'hôte `localhost` seulement, un `<If>` qui en fait l'index de `/` tant que `www/` n'a ni `index.php` ni `index.html`. Données dans `conf/gamp/home.json` (écrit à chaque `apache config`). Pas de page sans PHP installé. Compatible PHP 5.6. Nom écrit « gamp » partout.
  - Reste : première release (version à fixer), migration réelle de `C:\gamp`, nettoyage de fin.



## Nettoyage de fin de refonte

Demandé par Willy (2026-12-14) : retirer tout ce que le développement a laissé sur le poste et qui ne sert plus. **Fait le 2026-12-15** :

- Pare-feu : seule reste la règle `gamp-apache` (réseaux privés). Retirées : règles de l'ancien Apache24 et de `mysqld`, racines de test et répétition, et deux règles « Apache HTTP Server » qui autorisaient le gamp actuel sur les réseaux publics (réponse « Autoriser » à Windows).
- Services : seuls `gamp-apache` et `gamp-mariadb`. PATH utilisateur : les trois dossiers de `C:\gamp`, PATH système sans gamp.
- Claude Desktop rebranché sur `C:\gamp` (`gamp mcp install`), copies `claude_desktop_config.json.bak*` supprimées.
- Scratchpad (répétition, `root 2`, prototypes), racines `%TEMP%\gamp test *`, zips de test (test corrigé), `dist/` et `gamp.state.json` du dépôt : supprimés.
- `C:\gamp` : `gamp migrate --cleanup` (Apache24, anciens PHP, `mariadb-12.3.3-winx64`), `mariadb-11.8.6-winx64` à la main, anciens scripts de sauvegarde, anciens dumps et `last-run.log` supprimés. Kopia : `pwsh ... gamp.ps1 backup` sans `--max-age` (chaque snapshot refait le dump du jour, celui de 18 h part sur le Synology) ; `kopia-nas-sync.ps1` gardé.
- Restent volontairement : CA `gamp local CA` (celle de l'installation), copie de sécurité `dumps/migration-0001-2026-12-15-105342` (1,8 Go) à supprimer par Willy d'ici quelques semaines, Pester dans le scratchpad tant que la session de développement continue.

## À faire (prochaine version)

- PostgreSQL : **pas maintenant** (YAGNI, décidé avec Willy le 2026-12-15). gamp ne gère pas PostgreSQL (seulement une source de téléchargement) ; sa sauvegarde viendra le jour où PostgreSQL deviendra un composant de gamp, pour toutes les installations et pas seulement celle de Willy (pistes : `pg_dump` trouvé par le composant, bases listées d'abord et rien à faire s'il n'y en a pas, mot de passe par `pgpass.conf` sans jamais le demander, `dumps/postgresql/<date>/`). D'ici là, aucune base PostgreSQL de Willy n'est sauvegardée.

Fait le 2026-12-15 (non publié) :

- Configuration d'Apache pas à jour : `Test-GampApacheConfigCurrent` compare ce que gamp générerait avec les fichiers en place (sans rien écrire). Avertissement au premier lancement d'une nouvelle version (« configuration d'Apache à régénérer : gamp apache restart », rien n'est redémarré) et dans `gamp doctor` (couvre aussi un `gamp.ini` modifié sans régénération). La page d'accueil lit `bin/gamp/VERSION` : une version seule ne change pas la configuration générée.
- Plan de `gamp migrate` : annonce la règle de pare-feu quand les adresses autorisées ouvrent au réseau.
- Menu : « Maj+glisser : sélectionner » dans les touches du formulaire, qui passent sur une deuxième ligne quand la largeur l'exige (la souris de gamp bloque la sélection du terminal, sauf avec Maj ; `--no-mouse` la rend aussi). Pas de touche de copie : Maj+glisser suffit.

## Plan (après validation)

1. Socle : `gamp.cmd`, `bin/gamp/gamp.ps1`, registre, sortie texte/JSON, codes de sortie, `gamp.ini` (+ `.dist`), relais d'élévation, Pester, CI GitHub.
2. Téléchargements : résolution de la dernière version, checksum, mode guidé.
3. Apache : installation, service avec droits utilisateur, conf générée, fcgid, `httpd -t` avant redémarrage.
4. PHP : list, install (NTS), use (défaut), ini, extensions, cacert.
5. Sites et HTTPS.
6. MariaDB (optionnel) : installation et mise à jour (`mariadb install`), service, SQL, `gamp backup` / `restore`.
7. Composant Mailpit (commande au premier plan, PHP configuré en SMTP `localhost:1025`).
8. Commandes globales : `install` guidé, `start`/`stop`/`status`, `doctor`, `log`.
9. Interfaces : menu console (9a), `gamp mcp` (9b).
10. Migration 0001, `gamp self-update`, test de mise à jour par dézippage, release.
