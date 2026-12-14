# MariaDB : API REST officielle (branches, statut, support LTS, fin de support ; zip winx64 avec SHA256).
# Par défaut, la dernière LTS stable (comme en production) ; "latest" = dernière branche stable, LTS ou non.

$script:GampMariaDbApi = 'https://downloads.mariadb.org/rest-api/mariadb/'
$script:GampMariaDbPage = 'https://mariadb.org/download/'

function Get-GampMariaDbBranch {
    $json = Invoke-GampWebJson $script:GampMariaDbApi
    $majors = if ($json -is [System.Collections.IDictionary]) { @($json['major_releases']) } else { @() }
    $list = foreach ($r in $majors) {
        if ($r -isnot [System.Collections.IDictionary] -or -not $r['release_id']) { continue }
        [ordered]@{
            branch  = [string] $r['release_id']
            status  = [string] $r['release_status']
            lts     = [string] $r['release_support_type'] -eq 'Long Term Support'
            eol     = [string] $r['release_eol_date']
        }
    }
    if (-not @($list).Count) { throw (New-GampSourceChanged 'mariadb' $script:GampMariaDbApi $script:GampMariaDbPage) }
    @($list)
}

# Réponse de l'API pour une release -> fichier zip winx64
function ConvertFrom-GampMariaDbRelease {
    param([System.Collections.IDictionary] $Release)
    $file = @($Release['files']) | Where-Object { $_ -is [System.Collections.IDictionary] -and $_['file_name'] -match '^mariadb-[\d.]+-winx64\.zip$' } | Select-Object -First 1
    if (-not $file) { return $null }
    [ordered]@{
        version  = [string] $Release['release_id']
        fileName = [string] $file['file_name']
        url      = ([string] $file['file_download_url']) -replace '^http://', 'https://'
        sha256   = [string] $file['checksum']['sha256sum']
    }
}

Register-GampSource -Name 'mariadb' -Summary 'MariaDB Server (zip winx64)' -Page $script:GampMariaDbPage -DefaultSpec 'lts' -Keywords @('latest', 'lts') `
    -List {
        foreach ($b in (Get-GampMariaDbBranch | Sort-Object { ConvertTo-GampVersionKey $_.branch } -Descending)) {
            [ordered]@{ branch = $b.branch; status = $b.status + $(if ($b.lts) { ', LTS' } else { '' }); eol = $b.eol }
        }
    } `
    -Resolve {
        param($Spec)
        $branches = @(Get-GampMariaDbBranch)
        $stable = @($branches | Where-Object status -EQ 'Stable')
        $release = $null
        if ($Spec -eq 'lts') { $branch = Select-GampVersion @(($stable | Where-Object lts).branch) }
        elseif ($Spec -eq 'latest') { $branch = Select-GampVersion @($stable.branch) }
        elseif ($Spec -in $branches.branch) { $branch = $Spec }
        elseif (($Spec -split '\.').Count -ge 3) {
            # Version précise
            $branch = $null
            $json = Invoke-GampWebJson "$script:GampMariaDbApi$Spec/" -AllowNotFound
            if ($json -is [System.Collections.IDictionary] -and $json['release_data'] -is [System.Collections.IDictionary]) {
                $release = ConvertFrom-GampMariaDbRelease $json['release_data'][$Spec]
            }
            if (-not $release) { throw (New-GampVersionNotFound 'mariadb' $Spec) }
        } else { $branch = Select-GampVersion @($stable.branch) $Spec }

        if (-not $release) {
            if (-not $branch) { throw (New-GampVersionNotFound 'mariadb' $Spec) }
            $url = "$script:GampMariaDbApi$branch/latest/"
            $json = Invoke-GampWebJson $url
            $first = if ($json -is [System.Collections.IDictionary] -and $json['releases'] -is [System.Collections.IDictionary]) { @($json['releases'].Values)[0] }
            $release = if ($first) { ConvertFrom-GampMariaDbRelease $first }
            if (-not $release) { throw (New-GampSourceChanged 'mariadb' $url $script:GampMariaDbPage) }
        }
        New-GampRelease -Source 'mariadb' -Version $release.version -Branch ($release.version -replace '\.\d+$') -FileName $release.fileName `
            -Url $release.url -Page $script:GampMariaDbPage -Sha256 $release.sha256
    }
