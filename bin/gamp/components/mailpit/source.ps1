# Mailpit : releases GitHub (axllent/mailpit), zip windows-amd64 avec sa somme SHA256 (champ digest de l'API).

$script:GampMailpitApi = 'https://api.github.com/repos/axllent/mailpit/releases?per_page=100'
$script:GampMailpitPage = 'https://github.com/axllent/mailpit/releases'

# Réponse de l'API -> @{ version; fileName; url; sha256 } par release publiée (ni brouillon ni préversion)
function ConvertFrom-GampGitHubRelease {
    param([object[]] $Releases, [Parameter(Mandatory)][string] $AssetName)
    foreach ($r in $Releases) {
        if ($r -isnot [System.Collections.IDictionary] -or $r['draft'] -or $r['prerelease']) { continue }
        $asset = @($r['assets']) | Where-Object { $_ -is [System.Collections.IDictionary] -and $_['name'] -eq $AssetName } | Select-Object -First 1
        if (-not $asset) { continue }
        $digest = [string] $asset['digest']
        [ordered]@{
            version  = ([string] $r['tag_name']) -replace '^v', ''
            fileName = $AssetName
            url      = [string] $asset['browser_download_url']
            sha256   = if ($digest -match '^sha256:([0-9a-fA-F]{64})$') { $Matches[1] } else { $null }
        }
    }
}

function Get-GampMailpitRelease {
    $json = Invoke-GampWebJson $script:GampMailpitApi
    $list = @(ConvertFrom-GampGitHubRelease @($json) 'mailpit-windows-amd64.zip')
    if (-not $list.Count) { throw (New-GampSourceChanged 'mailpit' $script:GampMailpitApi $script:GampMailpitPage) }
    $list
}

Register-GampSource -Name 'mailpit' -Summary 'Mailpit, capture des mails envoyés en développement (windows-amd64)' -Page $script:GampMailpitPage `
    -List {
        # Dernière version de chaque branche, les 10 branches les plus récentes
        $all = @(Get-GampMailpitRelease)
        $branches = @($all | Group-Object { $_.version -replace '\.\d+$' } | Sort-Object { ConvertTo-GampVersionKey $_.Name } -Descending | Select-Object -First 10)
        foreach ($g in $branches) { [ordered]@{ branch = $g.Name; version = (Select-GampVersion @($g.Group.version)) } }
    } `
    -Resolve {
        param($Spec)
        $all = @(Get-GampMailpitRelease)
        $v = Select-GampVersion @($all.version) $(if ($Spec -eq 'latest') { '' } else { $Spec })
        if (-not $v) { throw (New-GampVersionNotFound 'mailpit' $Spec) }
        $r = $all | Where-Object version -EQ $v | Select-Object -First 1
        # Même nom de zip pour toutes les versions : la version est ajoutée au nom dans le cache
        New-GampRelease -Source 'mailpit' -Version $r.version -Branch ($r.version -replace '\.\d+$') -FileName "mailpit-$($r.version)-windows-amd64.zip" `
            -Url $r.url -Page $script:GampMailpitPage -Sha256 $r.sha256
    }
