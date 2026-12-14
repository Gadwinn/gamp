# Source « gamp » : releases GitHub de gamp (asset gamp.zip), pour gamp self-update et download list.

$script:GampRepoApi = 'https://api.github.com/repos/Gadwinn/gamp/releases?per_page=100'
$script:GampRepoPage = 'https://github.com/Gadwinn/gamp/releases'

function Get-GampSelfRelease {
    $json = Invoke-GampWebJson $script:GampRepoApi
    @(ConvertFrom-GampGitHubRelease @($json) 'gamp.zip')
}

Register-GampSource -Name 'gamp' -Summary 'gamp lui-même (releases GitHub)' -Page $script:GampRepoPage `
    -List {
        foreach ($r in (Get-GampSelfRelease | Select-Object -First 10)) { [ordered]@{ branch = $r.version -replace '\.\d+$'; version = $r.version } }
    } `
    -Resolve {
        param($Spec)
        $all = @(Get-GampSelfRelease)
        if (-not $all.Count) { throw (New-GampError not_found "Aucune version de gamp publiée sur $script:GampRepoPage") }
        $v = Select-GampVersion @($all.version) $(if ($Spec -eq 'latest') { '' } else { $Spec })
        if (-not $v) { throw (New-GampVersionNotFound 'gamp' $Spec) }
        $r = $all | Where-Object version -EQ $v | Select-Object -First 1
        New-GampRelease -Source 'gamp' -Version $r.version -FileName "gamp-$($r.version).zip" -Url $r.url -Page $script:GampRepoPage -Sha256 $r.sha256
    }
