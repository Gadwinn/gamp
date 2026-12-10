# PHP pour Windows (windows.php.net) : builds NTS x64, adaptés à FastCGI.
# releases.json donne la dernière version de chaque branche maintenue (avec SHA256) ;
# les autres versions sont dans archives/, sans somme de contrôle publiée.

$script:GampPhpBase = 'https://downloads.php.net/~windows/releases/'

# releases.json -> une entrée par branche : @{ branch; version; fileName; sha256; status = current }
function ConvertFrom-GampPhpReleaseIndex {
    param([System.Collections.IDictionary] $Index)
    foreach ($branch in $Index.Keys) {
        $entry = $Index[$branch]
        if ($entry -isnot [System.Collections.IDictionary]) { continue }
        $key = @($entry.Keys | Where-Object { $_ -match '^nts-v[cs]\d+-x64$' }) | Select-Object -First 1
        if (-not $key -or $entry[$key] -isnot [System.Collections.IDictionary]) { continue }
        $zip = $entry[$key]['zip']
        if ($zip -isnot [System.Collections.IDictionary] -or -not $zip['path']) { continue }
        [ordered]@{ branch = [string] $branch; version = [string] $entry['version']; fileName = [string] $zip['path']; sha256 = [string] $zip['sha256']; status = 'current' }
    }
}

# Index HTML de archives/ -> une entrée par version (NTS x64)
function ConvertFrom-GampPhpArchiveIndex {
    param([string] $Html)
    $seen = @{}
    foreach ($m in [regex]::Matches($Html, 'php-((\d+\.\d+)\.\d+)-nts-Win32-(?:vc|vs)\d+-x64\.zip', 'IgnoreCase')) {
        $version = $m.Groups[1].Value
        if ($seen.ContainsKey($version)) { continue }
        $seen[$version] = $true
        [ordered]@{ branch = $m.Groups[2].Value; version = $version; fileName = $m.Value; sha256 = $null; status = 'archive' }
    }
}

function Get-GampPhpCurrent {
    $url = "${script:GampPhpBase}releases.json"
    $entries = @(ConvertFrom-GampPhpReleaseIndex (Invoke-GampWebJson $url))
    if (-not $entries.Count) { throw (New-GampSourceChanged 'php' $url 'https://windows.php.net/download/') }
    $entries
}

function Get-GampPhpArchive {
    $url = "${script:GampPhpBase}archives/"
    $entries = @(ConvertFrom-GampPhpArchiveIndex (Invoke-GampWebRequest $url))
    if (-not $entries.Count) { throw (New-GampSourceChanged 'php' $url 'https://windows.php.net/downloads/releases/archives/') }
    $entries
}

# État des branches publié par php.net (stable, security) ; une branche absente n'est plus maintenue.
# Information de confort : $null si indisponible.
function Get-GampPhpBranchState {
    try { $json = Invoke-GampWebJson 'https://www.php.net/releases/states.php' } catch { return $null }
    $states = @{}
    if ($json -isnot [System.Collections.IDictionary]) { return $null }
    foreach ($major in $json.Values) {
        if ($major -isnot [System.Collections.IDictionary]) { continue }
        foreach ($b in $major.Keys) { if ($major[$b] -is [System.Collections.IDictionary]) { $states[[string] $b] = [string] $major[$b]['state'] } }
    }
    $states
}

Register-GampSource -Name 'php' -Summary 'PHP pour Windows (NTS x64)' -Page 'https://windows.php.net/download/' `
    -List {
        $current = @(Get-GampPhpCurrent)
        $old = @(Get-GampPhpArchive | Where-Object { $_.branch -notin $current.branch })
        $latestOld = foreach ($g in ($old | Group-Object { $_.branch })) {
            $v = Select-GampVersion @($g.Group.version)
            $g.Group | Where-Object version -EQ $v
        }
        $states = Get-GampPhpBranchState
        foreach ($e in @($current) + @($latestOld) | Sort-Object { ConvertTo-GampVersionKey $_.branch } -Descending) {
            $status = if ($null -eq $states) { $null } elseif ($states.ContainsKey($e.branch)) { $states[$e.branch] } else { 'eol' }
            [ordered]@{ branch = $e.branch; version = $e.version; status = $status }
        }
    } `
    -Resolve {
        param($Spec)
        $current = @(Get-GampPhpCurrent)
        $pick = $null
        $v = Select-GampVersion @($current.version) $(if ($Spec -eq 'latest') { '' } else { $Spec })
        if ($v) {
            $pick = $current | Where-Object version -EQ $v | Select-Object -First 1
            $url = "${script:GampPhpBase}$($pick.fileName)"
        } else {
            $archive = @(Get-GampPhpArchive)
            $v = Select-GampVersion @($archive.version) $Spec
            if (-not $v) { throw (New-GampVersionNotFound 'php' $Spec 'Seules les versions x64 (PHP 5.5 et plus) sont proposées') }
            $pick = $archive | Where-Object version -EQ $v | Select-Object -First 1
            $url = "${script:GampPhpBase}archives/$($pick.fileName)"
        }
        New-GampRelease -Source 'php' -Version $pick.version -Branch $pick.branch -FileName $pick.fileName -Url $url `
            -Page 'https://windows.php.net/download/' -Sha256 $pick.sha256
    }

# Extensions PECL compilées pour Windows : <base>/<nom>/<version>/php_<nom>-<version>-<branche PHP>-nts-<vs>-x64.zip
# Pas de somme de contrôle publiée (HTTPS seulement).
$script:GampPeclBase = 'https://downloads.php.net/~windows/pecl/releases/'

# Versions publiées d'une extension, de la plus récente à la plus ancienne : stables d'abord, préversions ensuite.
function Get-GampPeclVersion {
    param([Parameter(Mandatory)][string] $Name)
    $html = Invoke-GampWebRequest "$script:GampPeclBase$Name/" -AllowNotFound
    if ($null -eq $html) { throw (New-GampError not_found "Extension PECL introuvable : $Name (liste : $script:GampPeclBase)" ([ordered]@{ page = $script:GampPeclBase })) }
    $all = @([regex]::Matches($html, 'href="(?:[^"]*/)?(\d+\.\d+[^"/]*)/"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $stable = @($all | Where-Object { $_ -match '^\d+(\.\d+)*$' } | Sort-Object { ConvertTo-GampVersionKey $_ } -Descending)
    $pre = @($all | Where-Object { $_ -notmatch '^\d+(\.\d+)*$' } | Sort-Object { ConvertTo-GampVersionKey $_ } -Descending)
    @($stable) + @($pre)
}

# Nom du zip d'une version pour une branche de PHP (NTS x64), ou $null si cette version n'a pas ce build.
function Find-GampPeclFile {
    param([string] $Html, [string] $Name, [string] $Version, [string] $PhpBranch, [string] $Vs)
    $pattern = 'php_' + [regex]::Escape($Name) + '-' + [regex]::Escape($Version) + '-' + [regex]::Escape($PhpBranch) + '-nts-' + [regex]::Escape($Vs) + '-x64\.zip'
    $m = [regex]::Match($Html, $pattern, 'IgnoreCase')
    if ($m.Success) { $m.Value } else { $null }
}

# Version la plus récente (stable de préférence) qui a un build pour cette branche de PHP ; Version force une version.
function Resolve-GampPeclRelease {
    param([Parameter(Mandatory)][string] $Name, [Parameter(Mandatory)][string] $PhpBranch, [Parameter(Mandatory)][string] $Vs, [string] $Version)
    $candidates = if ($Version) { @($Version) } else { @(Get-GampPeclVersion $Name | Select-Object -First 60) }
    foreach ($v in $candidates) {
        $dir = "$script:GampPeclBase$Name/$v/"
        $html = Invoke-GampWebRequest $dir -AllowNotFound
        if ($null -eq $html) { continue }
        $file = Find-GampPeclFile $html $Name $v $PhpBranch $Vs
        if ($file) {
            return New-GampRelease -Source "pecl-$Name" -Version $v -Branch $PhpBranch -FileName $file -Url "$dir$file" -Page "https://pecl.php.net/package/$Name"
        }
    }
    $which = if ($Version) { "$Name $Version" } else { $Name }
    throw (New-GampError not_found "Pas de build Windows de $which pour PHP $PhpBranch (NTS x64, $Vs) : $script:GampPeclBase$Name/" ([ordered]@{ page = "$script:GampPeclBase$Name/" }))
}
