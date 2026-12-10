# Téléchargements hors ligne : versions, analyse des sources (extraits de pages réelles), cache, vérification, mode guidé.

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithComponents) { . $f.FullName }

    # Racine jetable : le cache tmp/downloads est créé dessous
    $script:root = New-GampTestRoot
    $script:GampHome = Join-Path $root 'bin\gamp'

    function New-TestRelease {
        param([string] $Content = 'contenu', [string] $Sha256, [switch] $NoChecksum)
        $sha = if ($NoChecksum) { $null } elseif ($Sha256) { $Sha256 } else {
            [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Content))).ToLowerInvariant()
        }
        New-GampRelease -Source 'test' -Version '1.0.0' -FileName "test-$([guid]::NewGuid().ToString('N')).zip" `
            -Url 'https://exemple.invalid/test.zip' -Page 'https://exemple.invalid/' -Sha256 $sha
    }
}

AfterAll {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Versions' {
    It 'trie numériquement' {
        $sorted = Sort-GampVersion @('8.2.10', '8.2.9', '8.10.0', '8.2.9')
        $sorted | Should -Be @('8.2.9', '8.2.10', '8.10.0')
    }
    It 'choisit la plus haute version de la branche demandée' {
        $v = @('8.2.9', '8.2.10', '8.3.1', '8.20.1')
        Select-GampVersion $v '8.2' | Should -Be '8.2.10'
        Select-GampVersion $v '8.2.9' | Should -Be '8.2.9'
        Select-GampVersion $v '8' | Should -Be '8.20.1'
        Select-GampVersion $v '' | Should -Be '8.20.1'
        Select-GampVersion $v '7' | Should -BeNullOrEmpty
    }
    It 'valide une demande' {
        Test-GampVersionSpec 'latest' | Should -BeTrue
        Test-GampVersionSpec '11.8.5' | Should -BeTrue
        Test-GampVersionSpec 'lts' | Should -BeFalse
        Test-GampVersionSpec 'lts' @('latest', 'lts') | Should -BeTrue
        Test-GampVersionSpec '8.x' | Should -BeFalse
    }
}

Describe 'Analyse des sources' {
    It 'lit les sommes SHA256 aux formats Apache Lounge et sha256sum' {
        $lounge = "SHA1-Checksum for: a.zip:`r`n3493F205D220F13651AD564C48F51F43C080C5FC`r`n`r`nSHA256-Checksum for: a.zip:`r`n44961A929DFF16B767B3ADBCEA55760A942A00239B2891DC55806BE34029E1FC`r`n"
        Get-GampChecksumFromText $lounge 'a.zip' | Should -Be '44961a929dff16b767b3adbcea55760a942a00239b2891dc55806be34029e1fc'
        $sum = "14ae3250d4447c8ccfc4c45a70d90adfbcd61e728d85f0be56a7ddf8f9c8aace *b.zip`n922f3338102601736c465b9815a254e0cadcd873d963c17671ace86b135b54b0 *c.zip"
        Get-GampChecksumFromText $sum 'c.zip' | Should -Be '922f3338102601736c465b9815a254e0cadcd873d963c17671ace86b135b54b0'
        Get-GampChecksumFromText '<html>introuvable</html>' 'a.zip' | Should -BeNullOrEmpty
    }

    It 'Apache Lounge : version, compilateur et mod_fcgid du même compilateur' {
        $html = @'
<a href="/download/VS18/binaries/httpd-2.4.71-261112-Win64-VS18.zip">httpd</a>
<a href="/download/VS18/binaries/httpd-2.4.71-261112-win32-vs18.zip">32</a>
<a href="/download/VS17/modules/mod_fcgid-2.3.9-win64-VS17.zip">ancien</a>
<a href="/download/VS18/modules/mod_fcgid-2.3.10-win64-VS18.zip">fcgid</a>
'@
        $p = ConvertFrom-GampApacheLoungePage $html
        $p.vs | Should -Be 'VS18'
        $p.httpd.version | Should -Be '2.4.71'
        $p.httpd.path | Should -Be '/download/VS18/binaries/httpd-2.4.71-261112-Win64-VS18.zip'
        $p.fcgid.version | Should -Be '2.3.10'
        ConvertFrom-GampApacheLoungePage '<html></html>' | Should -BeNullOrEmpty
    }

    It 'PHP : releases.json donne le zip NTS x64 de chaque branche' {
        $json = @'
{ "8.6": { "version": "8.6.0",
    "ts-vs18-x64": { "zip": { "path": "php-8.6.0-Win32-vs18-x64.zip", "sha256": "aa" } },
    "nts-vs18-x64": { "zip": { "path": "php-8.6.0-nts-Win32-vs18-x64.zip", "sha256": "bb" } },
    "nts-vs18-x86": { "zip": { "path": "php-8.6.0-nts-Win32-vs18-x86.zip", "sha256": "cc" } } },
  "7.4": { "version": "7.4.33",
    "nts-vc15-x64": { "zip": { "path": "php-7.4.33-nts-Win32-vc15-x64.zip", "sha256": "dd" } } } }
'@ | ConvertFrom-Json -AsHashtable
        $e = @(ConvertFrom-GampPhpReleaseIndex $json)
        $e.Count | Should -Be 2
        ($e | Where-Object branch -EQ '8.6').fileName | Should -Be 'php-8.6.0-nts-Win32-vs18-x64.zip'
        ($e | Where-Object branch -EQ '7.4').sha256 | Should -Be 'dd'
    }

    It 'PHP : index des archives (NTS x64 seulement, une entrée par version)' {
        $html = 'php-5.6.40-nts-Win32-VC11-x64.zip php-5.6.40-nts-Win32-VC11-x64.zip php-7.3.1-Win32-VC15-x64.zip php-7.3.1-nts-Win32-VC15-x86.zip php-8.2.30-nts-Win32-vs16-x64.zip'
        $e = @(ConvertFrom-GampPhpArchiveIndex $html)
        $e.version | Should -Be @('5.6.40', '8.2.30')
        $e[0].branch | Should -Be '5.6'
    }

    It 'MariaDB : zip winx64 d''une release, en HTTPS' {
        $release = @{ release_id = '11.8.5'; files = @(
                @{ file_name = 'mariadb-11.8.5-winx64.msi'; file_download_url = 'http://x/msi'; checksum = @{ sha256sum = '11' } }
                @{ file_name = 'mariadb-11.8.5-winx64.zip'; file_download_url = 'http://downloads.mariadb.org/z.zip'; checksum = @{ sha256sum = '22' } }
            ) }
        $r = ConvertFrom-GampMariaDbRelease $release
        $r.fileName | Should -Be 'mariadb-11.8.5-winx64.zip'
        $r.url | Should -Be 'https://downloads.mariadb.org/z.zip'
        $r.sha256 | Should -Be '22'
    }

    It 'GitHub : releases publiées et somme du champ digest' {
        $releases = @(
            @{ tag_name = 'v1.35.0'; draft = $false; prerelease = $true; assets = @(@{ name = 'm.zip'; browser_download_url = 'u0'; digest = $null }) }
            @{ tag_name = 'v1.34.1'; draft = $false; prerelease = $false; assets = @(@{ name = 'm.zip'; browser_download_url = 'u1'; digest = 'sha256:' + ('a' * 64) }) }
        )
        $r = @(ConvertFrom-GampGitHubRelease $releases 'm.zip')
        $r.Count | Should -Be 1
        $r[0].version | Should -Be '1.34.1'
        $r[0].sha256 | Should -Be ('a' * 64)
    }

    It 'refuse une demande invalide avant tout accès réseau' {
        { Resolve-GampRelease 'php' 'lts' } | Should -Throw -ExpectedMessage '*Version invalide*'
        { Resolve-GampRelease 'inconnu' } | Should -Throw -ExpectedMessage '*Composant inconnu*'
    }
}

Describe 'Save-GampDownload' {
    BeforeEach { $script:GampWarnings.Clear() }

    It 'télécharge, vérifie et range dans le cache' {
        Mock Invoke-GampHttpDownload { [IO.File]::WriteAllText($OutFile, 'contenu') }
        $rel = New-TestRelease
        $r = Save-GampDownload $rel
        $r.origin | Should -Be 'download'
        $r.verification | Should -Be 'sha256'
        Test-Path -LiteralPath $r.path | Should -BeTrue
        Test-Path -LiteralPath "$($r.path).part" | Should -BeFalse
        (Save-GampDownload $rel).origin | Should -Be 'cache'
        Should -Invoke Invoke-GampHttpDownload -Times 1 -Exactly
    }

    It 'refuse un fichier dont la somme ne correspond pas et ne laisse rien' {
        Mock Invoke-GampHttpDownload { [IO.File]::WriteAllText($OutFile, 'autre chose') }
        $rel = New-TestRelease
        { Save-GampDownload $rel } | Should -Throw -ExpectedMessage '*refusé*'
        @(Get-ChildItem (Get-GampDownloadDir) -Filter "$($rel.fileName)*").Count | Should -Be 0
    }

    It 'retélécharge un fichier du cache corrompu, avec un avertissement' {
        Mock Invoke-GampHttpDownload { [IO.File]::WriteAllText($OutFile, 'contenu') }
        $rel = New-TestRelease
        [IO.File]::WriteAllText((Join-Path (Get-GampDownloadDir) $rel.fileName), 'abîmé')
        (Save-GampDownload $rel).origin | Should -Be 'download'
        $script:GampWarnings.Count | Should -Be 1
    }

    It 'sans somme publiée : accepté avec un avertissement' {
        Mock Invoke-GampHttpDownload { [IO.File]::WriteAllText($OutFile, 'x') }
        (Save-GampDownload (New-TestRelease -NoChecksum)).verification | Should -Be 'none'
        $script:GampWarnings[0] | Should -Match 'Aucune somme'
    }

    It 'échec hors console : erreur download_failed qui dit où déposer le fichier, puis reprise du fichier déposé' {
        Mock Invoke-GampHttpDownload { throw 'réseau coupé' }
        $rel = New-TestRelease
        $err = $null
        try { Save-GampDownload $rel } catch { $err = $_.Exception }
        $err.Code | Should -Be 'download_failed'
        $err.Details.cacheDir | Should -Be (Get-GampDownloadDir)
        $err.Details.fileName | Should -Be $rel.fileName
        $err.Message | Should -Match 'réseau coupé'

        [IO.File]::WriteAllText((Join-Path $err.Details.cacheDir $rel.fileName), 'contenu')
        (Save-GampDownload $rel).origin | Should -Be 'cache'
    }
}

Describe 'Wait-GampManualDownload (mode guidé)' {
    BeforeAll {
        Mock Write-GampStderr { }
        $script:watch = Join-Path $root 'Telechargements'
        New-Item -ItemType Directory -Path $watch -Force | Out-Null
    }

    It 'copie le fichier trouvé dans le dossier surveillé, sans le retirer de là' {
        $rel = New-TestRelease
        $target = Join-Path (Get-GampDownloadDir) $rel.fileName
        [IO.File]::WriteAllText((Join-Path $watch $rel.fileName), 'contenu')
        $r = Wait-GampManualDownload $rel $target -WatchDirs @($watch) -TimeoutSeconds 5 -PollMilliseconds 50 -NoBrowser
        $r.check.ok | Should -BeTrue
        Test-Path -LiteralPath $target | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $watch $rel.fileName) | Should -BeTrue
    }

    It 'refuse un fichier déposé qui ne correspond pas' {
        $rel = New-TestRelease
        [IO.File]::WriteAllText((Join-Path $watch $rel.fileName), 'mauvais')
        { Wait-GampManualDownload $rel (Join-Path (Get-GampDownloadDir) $rel.fileName) -WatchDirs @($watch) -TimeoutSeconds 5 -PollMilliseconds 50 -NoBrowser } |
            Should -Throw -ExpectedMessage '*refusé*'
    }

    It 'abandonne après le délai' {
        $rel = New-TestRelease
        { Wait-GampManualDownload $rel (Join-Path (Get-GampDownloadDir) $rel.fileName) -WatchDirs @($watch) -TimeoutSeconds 1 -PollMilliseconds 50 -NoBrowser } |
            Should -Throw -ExpectedMessage '*non reçu*'
    }
}
