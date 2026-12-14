#Requires -Version 7.2
# Construit dist/gamp.zip depuis un commit (git archive : fichiers versionnés, sans ceux marqués export-ignore).
# La version vient du tag (1.2.0, v1.2.0, 1.2.0-beta.1), écrite dans bin/gamp/VERSION du zip : le dépôt n'a pas
# de fichier VERSION. Sans -Tag (essai local) : 0.0.0-dev.
param([string] $Ref = 'HEAD', [string] $Tag, [string] $Output)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..").Path
if (-not $Output) { $Output = Join-Path $repo 'dist\gamp.zip' }
if ($Tag) {
    $version = $Tag -replace '^v', ''
    if ($version -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') { throw "Tag $Tag : version attendue de la forme 1.2.3 ou v1.2.3." }
}
else { $version = '0.0.0-dev' }
New-Item -ItemType Directory -Path (Split-Path $Output) -Force | Out-Null
git -C $repo archive --worktree-attributes --format=zip --output=$Output $Ref
if ($LASTEXITCODE -ne 0) { throw 'git archive a échoué' }
# Version du tag dans le zip
Add-Type -AssemblyName System.IO.Compression
$zip = [IO.Compression.ZipFile]::Open($Output, 'Update')
try {
    $zip.GetEntry('bin/gamp/VERSION')?.Delete()
    $w = [IO.StreamWriter]::new($zip.CreateEntry('bin/gamp/VERSION').Open(), [Text.UTF8Encoding]::new($false))
    try { $w.Write("$version`n") } finally { $w.Dispose() }
}
finally { $zip.Dispose() }
[pscustomobject]@{ Version = $version; Prerelease = $version.Contains('-'); Path = $Output; Sha256 = (Get-FileHash -LiteralPath $Output -Algorithm SHA256).Hash.ToLowerInvariant() }
