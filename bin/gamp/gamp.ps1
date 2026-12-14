#Requires -Version 7.2
# Point d'entrée de gamp (lancé par gamp.cmd à la racine).
# gamp <commande> [arguments] [--json] [--quiet] [--no-elevate] [--help]
# Pas de bloc param : les arguments sont lus tels quels dans $args.

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$OutputEncoding = [Text.UTF8Encoding]::new($false)

$script:GampHome = $PSScriptRoot
foreach ($file in (Get-ChildItem -LiteralPath "$PSScriptRoot\lib" -Filter '*.ps1' | Sort-Object Name)) { . $file.FullName }
foreach ($file in (Get-ChildItem -LiteralPath "$PSScriptRoot\components" -Filter '*.ps1' -Recurse | Sort-Object FullName)) { . $file.FullName }
foreach ($file in (Get-ChildItem -LiteralPath "$PSScriptRoot\commands" -Filter '*.ps1' | Sort-Object Name)) { . $file.FullName }
foreach ($file in (Get-ChildItem -LiteralPath "$PSScriptRoot\migrations" -Filter '*.ps1' -ErrorAction Ignore | Sort-Object Name)) { . $file.FullName }

exit (Invoke-Gamp -Arguments ([string[]] $args))
