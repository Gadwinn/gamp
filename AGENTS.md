# gamp pour les agents (Claude, scripts)

gamp gère Apache, PHP, MariaDB et Mailpit sur ce poste Windows. Pilote-le par sa ligne de commande, jamais en éditant ses fichiers générés.

## Appeler gamp

```
gamp.cmd <commande> [arguments] --json
```

- La section « Toutes les commandes » ci-dessous est la **liste complète**. Paramètres, valeurs et exemples d'une commande : `gamp.cmd help <commande>` ou `gamp.cmd <commande> -h` (avec `--json` : description complète).
- Toujours passer `--json` : la sortie est une enveloppe stable, en ASCII (caractères accentués échappés) :

```json
{ "ok": true, "command": "config get", "data": { }, "warnings": [], "error": null }
```

En cas d'échec, `ok` vaut `false` et `error` contient `code` (identifiant stable), `message` et `details`.

## Codes de sortie

| Code | Sens |
|---|---|
| 0 | succès |
| 1 | erreur (dont configuration invalide) |
| 2 | utilisation incorrecte (commande, option ou argument) |
| 3 | droits administrateur requis ou refusés |
| 4 | introuvable |

## Règles

- **Droits administrateur** : une commande *admin* relance gamp en administrateur ; une fenêtre UAC s'affiche sur l'écran de l'utilisateur, qui doit l'accepter. Ajouter `--no-elevate` pour échouer immédiatement (code 3), par exemple si personne n'est devant l'écran.
- **Fichiers générés, jamais à modifier** : `bin/apache/conf/httpd.conf` et `conf/gamp/`, les `php.ini`, les `my.ini`. Changer `gamp.ini` avec `gamp config set`, puis régénérer (`gamp apache config`, `gamp php config`, `gamp mariadb config`). Directives Apache libres : `bin/apache/conf/user/*.conf`, vhosts : `bin/apache/vhosts/*.conf`.
- **Configuration** : `bin/gamp/gamp.ini.dist` documente toutes les options et leurs valeurs par défaut (ne pas le modifier). Une section dont le nom contient des points s'écrit entre guillemets : `gamp config set 'sites."www.exemple.com"' php 8.2`. Valeur `""` pour retirer un réglage.
- **Téléchargement impossible** (`download_failed`) : `details` donne `page`, `fileName` et `cacheDir`. Demander à l'utilisateur de télécharger le fichier depuis `page` et de le placer dans `cacheDir` sous le nom `fileName`, puis relancer la même commande.
- **PHP** : `bin/php/current/php.exe` = branche par défaut ; une branche précise : `bin/php/php<branche>.cmd` (ex. `php7.4.cmd`).
- **Sites** : tout dossier `www/<dossier>` est servi en `http(s)://<dossier>.localhost` sans configuration ; un nouveau dossier passe en HTTPS au prochain `gamp apache restart`. `gamp site remove` ne supprime jamais le dossier.
- **MariaDB** : lire avec `gamp db query` (compte en lecture seule, l'écriture est refusée par le serveur) ; écrire avec `gamp db exec`. `db drop --dry-run` d'abord ; `db drop` et `restore --force` copient la base dans `dumps/mariadb/<aaaa-mm-jj>/` avant. Mot de passe : seulement par `gamp mariadb password` (gamp.ini et my.ini suivent). Écoute sur `127.0.0.1`, port `[mariadb] port`.
- **Mailpit** : rien ne part réellement ; PHP `mail()` y envoie sans réglage, frameworks : `MAILER_DSN=smtp://127.0.0.1:1025`. Mails lisibles par l'API `http://localhost:8025/api/v1/messages`.
- **Au premier plan** (`apache run`, `mariadb run`, `mailpit run`, `db shell`, `log --follow`) : la commande ne rend pas la main avant Ctrl+C ; la lancer en arrière-plan. `gamp menu` (et `gamp` sans argument dans une console) est le menu pour les humains : jamais pour un agent. `gamp mcp` est le serveur MCP, lancé par le client MCP (Claude Desktop) : jamais à la main.

## Toutes les commandes

<!-- commandes:début (généré par tools/Update-AgentsMd.ps1, ne pas modifier) -->
- `gamp admin check` : Vérifie que gamp obtient les droits administrateur *(lecture seule, admin)*
- `gamp apache config [--no-restart]` : Régénère la configuration d'Apache depuis gamp.ini et la teste
- `gamp apache install [version] [--force]` : Installe ou met à jour Apache et mod_fcgid
- `gamp apache restart` : Redémarre le service Apache après avoir régénéré et testé la configuration
- `gamp apache run` : Lance Apache dans cette console, sans service (Ctrl+C pour arrêter)
- `gamp apache service install` : Crée le service Windows d'Apache (démarrage automatique) *(admin)*
- `gamp apache service remove` : Arrête et supprime le service Windows d'Apache *(admin)*
- `gamp apache start` : Démarre le service Apache
- `gamp apache status` : État d'Apache : version installée, service, port *(lecture seule)*
- `gamp apache stop` : Arrête le service Apache
- `gamp apache test` : Teste la configuration en place (httpd -t) *(lecture seule)*
- `gamp backup [databases...] [--max-age <string>]` : Sauvegarde les bases MariaDB et les comptes ([backup] dir, un dossier par jour)
- `gamp config get [section] [key]` : Lit la configuration effective (gamp.ini, sinon valeur par défaut) *(lecture seule)*
- `gamp config path` : Chemins de gamp.ini et de sa référence *(lecture seule)*
- `gamp config set <section> <key> <value>` : Écrit une option dans gamp.ini (créé depuis la référence si besoin)
- `gamp config sync` : Ajoute à gamp.ini, en commentaire, les nouvelles options de la référence
- `gamp db create <name>` : Crée une base (utf8mb4)
- `gamp db drop <name> [--dry-run]` : Supprime une base, après une copie de sécurité dans le dossier des sauvegardes
- `gamp db exec <sql> [--db <string>]` : Exécute du SQL avec le compte de gamp (écriture possible)
- `gamp db list` : Bases de données (hors bases système) : tables, taille *(lecture seule)*
- `gamp db query <sql> [--db <string>]` : Exécute du SQL en lecture seule (compte gamp_ro, garanti par le serveur) *(lecture seule)*
- `gamp db shell [name]` : Ouvre le client mariadb dans cette console (compte de gamp)
- `gamp doctor [--fix]` : Vérifie l'installation (ports, services, configuration, HTTPS, PATH) et dit quoi faire
- `gamp download get <component> [version] [--force]` : Télécharge un composant dans le cache et vérifie le fichier
- `gamp download list [component]` : Versions disponibles d'un composant (sans argument : composants téléchargeables) *(lecture seule)*
- `gamp help [command...]` : Liste les commandes ou décrit une commande *(lecture seule)*
- `gamp https install` : Active le HTTPS local : CA gamp reconnue par Windows et les navigateurs *(admin)*
- `gamp https remove` : Retire la CA locale de gamp (Windows, PHP) et le certificat d'Apache *(admin)*
- `gamp https status` : État du HTTPS local : CA, confiance de Windows, certificat d'Apache *(lecture seule)*
- `gamp install [--php <string>] [--mariadb] [--mailpit] [--services] [--https] [--path] [--claude]` : Installation guidée : Apache, PHP, MariaDB, Mailpit, services, HTTPS, PATH, Claude Desktop
- `gamp install system [--vcredist] [--apache-service] [--mariadb-service] [--https]` : Étapes administrateur de gamp install : services Apache et MariaDB, HTTPS local *(admin)*
- `gamp log <name> [--lines <int>] [--branch <string>] [--follow]` : Dernières lignes d'un journal (Apache, accès, PHP, MariaDB) *(lecture seule)*
- `gamp mailpit install [version] [--force]` : Installe ou met à jour Mailpit
- `gamp mailpit run` : Lance Mailpit dans cette console (Ctrl+C pour arrêter)
- `gamp mailpit status` : État de Mailpit : version, lancé ou non, ports *(lecture seule)*
- `gamp mariadb config [branch] [--no-restart]` : Régénère my.ini depuis gamp.ini ([mariadb], [mariadb.ini])
- `gamp mariadb install [version] [--force]` : Installe une branche de MariaDB ou la met à jour (dernier correctif)
- `gamp mariadb list` : Branches de MariaDB installées et branche active *(lecture seule)*
- `gamp mariadb password <password>` : Change le mot de passe du compte de gamp ([mariadb] user, root)
- `gamp mariadb remove <branch> [--force]` : Supprime une branche de MariaDB
- `gamp mariadb restart` : Redémarre le service MariaDB
- `gamp mariadb run` : Lance MariaDB dans cette console, sans service (Ctrl+C pour arrêter)
- `gamp mariadb service install` : Crée le service Windows de MariaDB (démarrage automatique) *(admin)*
- `gamp mariadb service remove` : Arrête et supprime le service Windows de MariaDB (les données restent) *(admin)*
- `gamp mariadb start` : Démarre le service MariaDB
- `gamp mariadb status` : État de MariaDB : branche active, service, port *(lecture seule)*
- `gamp mariadb stop` : Arrête le service MariaDB
- `gamp mariadb use <branch> [--migrate] [--force]` : Change la branche active de MariaDB
- `gamp mcp` : Serveur MCP (stdio) pour Claude Desktop et les autres clients MCP
- `gamp mcp install [--config <string>]` : Branche gamp à Claude Desktop (serveur MCP gamp dans sa configuration)
- `gamp mcp remove [--config <string>]` : Débranche gamp de Claude Desktop (retire le serveur MCP gamp de sa configuration)
- `gamp menu [--no-mouse]` : Menu interactif : toutes les commandes à la souris ou au clavier (gamp sans argument)
- `gamp migrate [--dry-run] [--mariadb-password <string>] [--cleanup]` : Reprend une ancienne installation (.bat) : réglages, MariaDB et ses bases, services, HTTPS, PATH
- `gamp migrate system <backup>` : Étapes administrateur de gamp migrate : services, MariaDB, HTTPS, PATH système *(admin)*
- `gamp path install` : Ajoute gamp, php et mariadb au PATH de l'utilisateur
- `gamp path remove` : Retire du PATH de l'utilisateur les dossiers ajoutés par gamp
- `gamp path status` : Dossiers de gamp dans le PATH de l'utilisateur, et quel php / mariadb une console trouve *(lecture seule)*
- `gamp php cacert` : Met à jour bin/php/cacert.pem (certificats racines de curl.se)
- `gamp php config [branch]` : Régénère le php.ini depuis gamp.ini (une branche ou toutes)
- `gamp php extension install <name> [branch] [--version <string>]` : Installe une extension PECL (xdebug, imagick, apcu, redis...) dans une branche
- `gamp php extension list [branch]` : Extensions d'une branche : intégrées, livrées, installées par gamp ; activées ou non *(lecture seule)*
- `gamp php extension remove <name> [branch]` : Retire une extension installée par gamp (PECL) d'une branche
- `gamp php install [version] [--force]` : Installe ou met à jour une branche de PHP (build NTS)
- `gamp php list` : Branches de PHP installées et branche par défaut *(lecture seule)*
- `gamp php remove <branch>` : Supprime une branche de PHP installée par gamp
- `gamp php use <branch>` : Change la branche de PHP par défaut (php du terminal et sites sans réglage)
- `gamp restart` : Redémarre les services de gamp (Apache, MariaDB)
- `gamp restore [name] [--date <string>] [--file <string>] [--users] [--force]` : Restaure une base (ou les comptes) depuis une sauvegarde
- `gamp self-update [version] [--check] [--force]` : Met à jour gamp lui-même (dernière version publiée sur GitHub)
- `gamp site list` : Sites de www/ : adresses, branche PHP, dossier servi *(lecture seule)*
- `gamp site remove <site>` : Retire les réglages d'un site de gamp.ini (le dossier n'est jamais touché)
- `gamp site set <site> <key> <value>` : Règle un site : branche PHP ou sous-dossier servi
- `gamp start` : Démarre les services de gamp (Apache, MariaDB)
- `gamp status` : État de tous les composants : versions, services, adresses *(lecture seule)*
- `gamp stop` : Arrête les services de gamp (Apache, MariaDB)
- `gamp upgrade [component] [--dry-run]` : Met à jour les composants installés (dernier correctif de chaque branche)
- `gamp vcredist install` : Installe ou met à jour le runtime Visual C++ (dernière version Microsoft) *(admin)*
- `gamp vcredist status` : Version du runtime Visual C++ installée *(lecture seule)*
- `gamp version` : Affiche la version de gamp et son environnement *(lecture seule)*
<!-- commandes:fin -->
