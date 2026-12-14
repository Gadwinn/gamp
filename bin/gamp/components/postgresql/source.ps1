# PostgreSQL : versions sur postgresql.org (versions.json), binaires zip d'EDB sans installateur.
# Le nom du zip EDB porte un numéro de build (17.12-1, 17.12-2…) : on prend le plus haut publié.
# EDB publie parfois après postgresql.org : si la dernière mineure n'y est pas encore, on prend la précédente.

$script:GampPgVersions = 'https://www.postgresql.org/versions.json'
$script:GampPgEdb = 'https://get.enterprisedb.com/postgresql/'
$script:GampPgPage = 'https://www.enterprisedb.com/download-postgresql-binaries'

function Get-GampPgMajor {
    $json = Invoke-GampWebJson $script:GampPgVersions
    $list = foreach ($r in @($json)) {
        if ($r -isnot [System.Collections.IDictionary] -or $null -eq $r['major'] -or $null -eq $r['latestMinor']) { continue }
        $major = [string] $r['major']
        # Avant la 10, la version majeure a deux nombres (9.6) et la mineure s'y ajoute (9.6.24)
        [ordered]@{ branch = $major; latestMinor = [int] $r['latestMinor']; supported = [bool] $r['supported']; eol = [string] $r['eolDate'] }
    }
    if (-not @($list).Count) { throw (New-GampSourceChanged 'postgresql' $script:GampPgVersions $script:GampPgPage) }
    @($list)
}

# Plus haut build EDB publié pour une version (ex : 17.12 -> @{ fileName = postgresql-17.12-3-…; sha256 }) ; $null si aucun.
# Le .sha256 n'existe que pour les versions récentes : sinon on vérifie que le zip existe.
function Find-GampPgEdbBuild {
    param([string] $Version)
    $found = $null
    for ($b = 1; $b -le 9; $b++) {
        $file = "postgresql-$Version-$b-windows-x64-binaries.zip"
        $text = Invoke-GampWebRequest "$script:GampPgEdb$file.sha256" -AllowNotFound
        if ($null -ne $text) { $found = [ordered]@{ fileName = $file; sha256 = (Get-GampChecksumFromText $text $file) } }
        elseif (Test-GampWebResource "$script:GampPgEdb$file") { $found = [ordered]@{ fileName = $file; sha256 = $null } }
        else { break }
    }
    $found
}

Register-GampSource -Name 'postgresql' -Summary 'PostgreSQL (binaires zip EDB, sans installateur)' -Page $script:GampPgPage `
    -List {
        foreach ($m in (Get-GampPgMajor | Where-Object supported | Sort-Object { ConvertTo-GampVersionKey $_.branch } -Descending)) {
            [ordered]@{ branch = $m.branch; version = "$($m.branch).$($m.latestMinor)"; status = 'supported'; eol = $m.eol }
        }
    } `
    -Resolve {
        param($Spec)
        $majors = @(Get-GampPgMajor)
        $major = if ($Spec -eq 'latest') {
            $majors | Where-Object supported | Sort-Object { ConvertTo-GampVersionKey $_.branch } | Select-Object -Last 1
        } else { $majors | Where-Object branch -EQ $Spec | Select-Object -First 1 }
        $candidates = @()
        if ($major) {
            # Dernière mineure, puis la précédente si EDB ne l'a pas encore publiée
            $candidates = @("$($major.branch).$($major.latestMinor)")
            if ($major.latestMinor -gt 0) { $candidates += "$($major.branch).$($major.latestMinor - 1)" }
        } elseif ($majors | Where-Object { $Spec.StartsWith("$($_.branch).") }) {
            $candidates = @($Spec)
        }
        foreach ($v in $candidates) {
            $build = Find-GampPgEdbBuild $v
            if (-not $build) { continue }
            if ($v -ne $candidates[0]) { Add-GampWarning "PostgreSQL $($candidates[0]) n'est pas encore publié par EDB : $v proposé à la place." }
            return New-GampRelease -Source 'postgresql' -Version $v -Branch ($v -replace '\.\d+$') -FileName $build.fileName `
                -Url "$script:GampPgEdb$($build.fileName)" -Page $script:GampPgPage -Sha256 $build.sha256
        }
        throw (New-GampVersionNotFound 'postgresql' $Spec)
    }
