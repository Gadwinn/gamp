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
