#Requires -Version 7.2
# Construit dist/gamp.zip depuis un commit (git archive : fichiers versionnés, sans ceux marqués export-ignore).
# -Tag v1.2.0 : vérifie que bin/gamp/VERSION de ce commit vaut 1.2.0 (utilisé par la CI avant de publier la release).
param([string] $Ref = 'HEAD', [string] $Tag, [string] $Output)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..").Path
if (-not $Output) { $Output = Join-Path $repo 'dist\gamp.zip' }
$version = (git -C $repo show "${Ref}:bin/gamp/VERSION").Trim()
if ($LASTEXITCODE -ne 0) { throw "bin/gamp/VERSION introuvable dans $Ref" }
if ($Tag -and $Tag -ne "v$version") { throw "Le tag $Tag ne correspond pas à bin/gamp/VERSION ($version)." }
New-Item -ItemType Directory -Path (Split-Path $Output) -Force | Out-Null
git -C $repo archive --worktree-attributes --format=zip --output=$Output $Ref
if ($LASTEXITCODE -ne 0) { throw 'git archive a échoué' }
[pscustomobject]@{ Version = $version; Path = $Output; Sha256 = (Get-FileHash -LiteralPath $Output -Algorithm SHA256).Hash.ToLowerInvariant() }
