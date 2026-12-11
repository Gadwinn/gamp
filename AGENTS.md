# gamp pour les agents (Claude, scripts)

gamp gère Apache, PHP et les bases de données sur ce poste Windows. Pilote-le par sa ligne de commande, jamais en éditant ses fichiers générés.

## Appeler gamp

```
gamp.cmd <commande> [arguments] --json
```

- `gamp.cmd help --json` : liste complète des commandes, de leurs paramètres, et pour chacune `readOnly` (sans effet) et `requiresAdmin`.
- `gamp.cmd help <commande>` : usage et exemples d'une commande.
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

## Droits administrateur

Une commande `requiresAdmin` relance gamp en administrateur : une fenêtre UAC s'affiche sur l'écran de l'utilisateur, qui doit l'accepter ; la sortie revient normalement. Ajouter `--no-elevate` pour échouer immédiatement (code 3) au lieu d'afficher la fenêtre, par exemple si personne n'est devant l'écran.

## Configuration

- `gamp.ini` (racine) : réglages de l'utilisateur. Lire et écrire avec `gamp config get` / `gamp config set <section> <cle> <valeur>`, qui conservent les commentaires.
- `bin/gamp/gamp.ini.dist` : référence documentée de toutes les options et de leurs valeurs par défaut. Ne pas la modifier : elle est remplacée à chaque mise à jour.
- Une section dont le nom contient des points s'écrit entre guillemets : `gamp config set 'sites."www.exemple.com"' php 8.2`.

## Téléchargements

- `gamp download list [composant]` : composants téléchargeables, puis versions disponibles d'un composant (branche, dernière version, état).
- `gamp download get <composant> [version]` : `latest`, `lts` (mariadb), une branche (`8.2`) ou une version (`8.2.30`). Le fichier va dans `tmp/downloads/`, vérifié par SHA256 (ou signature Microsoft pour vcredist).
- Erreur `download_failed` : `details` donne `page`, `fileName` et `cacheDir`. Demander à l'utilisateur de télécharger le fichier depuis `page` et de le placer dans `cacheDir` sous le nom `fileName`, puis relancer la même commande : le fichier déposé est vérifié et repris.

## PHP

- `gamp php list` : branches installées et branche par défaut ; `gamp php install <branche>` ; `gamp php use <branche>`.
- Ne jamais modifier un `php.ini` : il est généré. Changer `[php.ini]` (ou `[php.ini."<branche>"]`) avec `gamp config set`, puis `gamp php config`.
- Extensions : `gamp php extension list [branche]`, `gamp php extension install <nom> [branche]` (PECL), `gamp php extension remove <nom> [branche]`.
- Lancer une branche précise : `bin/php/php<branche>.cmd` (ex. `php7.4.cmd`) ; `bin/php/current/php.exe` = branche par défaut.

## Sites et HTTPS

- Tout dossier `www/<dossier>` est servi en `http://<dossier>.localhost` (et `http://localhost/<dossier>/`), sans configuration.
- `gamp site list` : sites, adresses, branche PHP. `gamp site set <dossier> php 7.4` (branche du site), `gamp site set <dossier> root public` (sous-dossier servi) ; valeur `""` pour retirer un réglage ; `gamp site remove <dossier>` retire ses réglages (jamais le dossier).
- HTTPS : `gamp https install` (admin, une fois) ; `gamp https status`. Un nouveau dossier passe en HTTPS au prochain `gamp apache restart`.
