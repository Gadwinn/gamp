# Apache Lounge : seule la dernière version d'Apache est en ligne, avec ses modules compilés pour le même
# Visual Studio (VSxx, lu sur la page). Sommes de contrôle dans le .txt à côté de chaque zip.

$script:GampApacheLounge = 'https://www.apachelounge.com'
$script:GampApachePage = 'https://www.apachelounge.com/download/'

# Page de téléchargement -> @{ vs; httpd = @{ version; fileName; path }; fcgid = @{ ... } ou $null }
function ConvertFrom-GampApacheLoungePage {
    param([string] $Html)
    $m = [regex]::Match($Html, 'href="(/download/(VS\d+)/binaries/(httpd-(\d+\.\d+\.\d+)-\d+-Win64-VS\d+\.zip))"', 'IgnoreCase')
    if (-not $m.Success) { return $null }
    $vs = $m.Groups[2].Value
    $f = [regex]::Match($Html, "href=`"(/download/$vs/modules/(mod_fcgid-(\d+(?:\.\d+)+)-win64-$vs\.zip))`"", 'IgnoreCase')
    [ordered]@{
        vs    = $vs
        httpd = [ordered]@{ version = $m.Groups[4].Value; fileName = $m.Groups[3].Value; path = $m.Groups[1].Value }
        fcgid = if ($f.Success) { [ordered]@{ version = $f.Groups[3].Value; fileName = $f.Groups[2].Value; path = $f.Groups[1].Value } } else { $null }
    }
}

function Get-GampApacheLounge {
    $page = ConvertFrom-GampApacheLoungePage (Invoke-GampWebRequest $script:GampApachePage)
    if (-not $page) { throw (New-GampSourceChanged 'apache' $script:GampApachePage $script:GampApachePage) }
    $page
}

function New-GampApacheLoungeRelease {
    param([string] $Source, $File, [string] $Branch)
    $url = "$script:GampApacheLounge$($File.path)"
    $sha = Get-GampChecksumFromText (Invoke-GampWebRequest "$url.txt" -AllowNotFound) $File.fileName
    New-GampRelease -Source $Source -Version $File.version -Branch $Branch -FileName $File.fileName -Url $url -Page $script:GampApachePage -Sha256 $sha
}

function Assert-GampLatestOnly {
    param([string] $Source, [string] $Spec, [string] $Version)
    if ($Spec -ne 'latest' -and -not (Test-GampVersionMatch $Version $Spec)) {
        throw (New-GampVersionNotFound $Source $Spec "Apache Lounge ne propose que la dernière version ($Version)")
    }
}

Register-GampSource -Name 'apache' -Summary 'Apache httpd 2.4 (Apache Lounge, Win64)' -Page $script:GampApachePage `
    -List {
        $p = Get-GampApacheLounge
        [ordered]@{ branch = ($p.httpd.version -replace '\.\d+$'); version = $p.httpd.version; status = "current ($($p.vs))" }
    } `
    -Resolve {
        param($Spec)
        $p = Get-GampApacheLounge
        Assert-GampLatestOnly 'apache' $Spec $p.httpd.version
        New-GampApacheLoungeRelease 'apache' $p.httpd ($p.httpd.version -replace '\.\d+$')
    }

Register-GampSource -Name 'mod_fcgid' -Summary 'Module mod_fcgid pour Apache (Apache Lounge, même compilateur qu''Apache)' -Page $script:GampApachePage `
    -List {
        $p = Get-GampApacheLounge
        if ($p.fcgid) { [ordered]@{ branch = ($p.fcgid.version -replace '\.\d+$'); version = $p.fcgid.version; status = "current ($($p.vs))" } }
    } `
    -Resolve {
        param($Spec)
        $p = Get-GampApacheLounge
        if (-not $p.fcgid) { throw (New-GampSourceChanged 'mod_fcgid' $script:GampApachePage $script:GampApachePage) }
        Assert-GampLatestOnly 'mod_fcgid' $Spec $p.fcgid.version
        New-GampApacheLoungeRelease 'mod_fcgid' $p.fcgid ($p.fcgid.version -replace '\.\d+$')
    }
