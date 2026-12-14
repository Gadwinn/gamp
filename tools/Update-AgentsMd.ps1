#Requires -Version 7.2
# Régénère l'index des commandes de AGENTS.md depuis le registre (bloc entre les marqueurs commandes:début / commandes:fin).
# -Check : n'écrit rien, renvoie $true si le bloc est à jour (utilisé par les tests).
param([switch] $Check)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..").Path
$script:GampHome = Join-Path $repo 'bin\gamp'
foreach ($f in (Get-ChildItem "$script:GampHome\lib" -Filter '*.ps1' | Sort-Object Name)) { . $f.FullName }
foreach ($f in (Get-ChildItem "$script:GampHome\components" -Filter '*.ps1' -Recurse | Sort-Object FullName)) { . $f.FullName }
foreach ($f in (Get-ChildItem "$script:GampHome\commands" -Filter '*.ps1' | Sort-Object Name)) { . $f.FullName }
foreach ($f in (Get-ChildItem "$script:GampHome\migrations" -Filter '*.ps1' -ErrorAction Ignore | Sort-Object Name)) { . $f.FullName }

$file = Join-Path $repo 'AGENTS.md'
$text = [IO.File]::ReadAllText($file)
$pattern = '(?s)(<!-- commandes:début[^>]*-->\r?\n).*?(<!-- commandes:fin -->)'
if ($text -notmatch $pattern) { throw "Marqueurs commandes:début / commandes:fin absents de $file" }
$nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
$block = ((Format-GampCommandIndex) -join $nl) + $nl
$new = [regex]::Replace($text, $pattern, { param($m) $m.Groups[1].Value + $block + $m.Groups[2].Value })
if ($Check) { return $new -eq $text }
if ($new -ne $text) { [IO.File]::WriteAllText($file, $new, [Text.UTF8Encoding]::new($false)); "AGENTS.md mis à jour." } else { 'AGENTS.md déjà à jour.' }
