# gamp

Apache, PHP (plusieurs versions), MariaDB et Mailpit pour développer sous Windows, pilotés par une seule commande : `gamp`.

- Chaque dossier de `www/` est un site, sans configuration : `www/monsite` → `http(s)://monsite.localhost`.
- `http://localhost/` : page d'accueil de gamp (sites, services, phpinfo) ; `www/index.php` ou `www/index.html` la remplacent.
- Une version de PHP par site (FastCGI), HTTPS local reconnu par les navigateurs, sauvegardes datées des bases.
- Menu à la souris ou au clavier pour les humains, `--json` pour les scripts et les IA, serveur MCP pour Claude Desktop.

## Installation

1. Télécharger `gamp.zip` depuis les [releases](https://github.com/Gadwinn/gamp/releases) et le dézipper, par exemple dans `C:\gamp`.
2. Lancer `gamp.cmd install` et répondre aux questions. PowerShell 7 est installé avec winget s'il manque ; Apache, PHP et MariaDB sont téléchargés depuis leurs sites officiels et vérifiés.

Ancienne installation à base de `.bat` : dézipper par-dessus, puis `gamp migrate --dry-run` (ce qui va changer) et `gamp migrate`.

## Utilisation

- `gamp` : le menu (groupes, commandes, paramètres et résultat dans la même fenêtre).
- `gamp help`, `gamp <groupe>` (`gamp php`), `gamp <commande> -h` : l'aide.
- `gamp status`, `gamp start`, `gamp stop`, `gamp doctor` : l'essentiel au quotidien.
- Réglages dans `gamp.ini` (`gamp config set`), toutes les options documentées dans `bin/gamp/gamp.ini.dist`.

## Mise à jour

- gamp lui-même : `gamp self-update` (ou dézipper la nouvelle version par-dessus : `gamp.ini`, `www/` et les données ne sont jamais dans le zip).
- Apache, PHP, MariaDB, Mailpit : `gamp upgrade` (dernier correctif de chaque branche).

## IA

- Agents en ligne de commande (Claude Code...) : `AGENTS.md`.
- Claude Desktop : `gamp mcp install`, puis relancer Claude Desktop.

## Développement

- Tests : Pester 5 (`tests/`), `Integration` et `Online` pour les téléchargements et services réels ; la CI GitHub Actions les lance.
- Release : fusionner `develop` dans `main` puis pousser un tag `1.2.3` ; la CI publie `gamp.zip` avec cette version (`tools/Build-Release.ps1`), un tag avec suffixe (`1.2.0-beta.1`) publie une pré-release ; pas de fichier `bin/gamp/VERSION` dans le dépôt (`0.0.0-dev`).
- Conception et décisions : `docs/refonte.md`.
