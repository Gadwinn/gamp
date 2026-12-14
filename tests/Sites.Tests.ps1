# Sites et HTTPS : détection des sites de www/, hôtes générés, CA à contrainte de noms, certificat, cacert.pem.
# Hors ligne ; la CA de test est en mémoire (aucun magasin de certificats touché).

BeforeAll {
    . "$PSScriptRoot\TestHelpers.ps1"
    foreach ($f in Get-GampLibFile -WithComponents) { . $f.FullName }
    $script:root = New-GampTestRoot -WithSpace
    $script:GampHome = Join-Path $root 'bin\gamp'
    $script:www = Join-Path $root 'www'

    function Set-TestIni { param([string] $Text) [IO.File]::WriteAllText((Join-Path $root 'gamp.ini'), $Text) }

    function New-FakePhp {
        param([string] $Branch)
        $p = Get-GampPhpPath $Branch
        New-Item -ItemType Directory -Path $p.Ext -Force | Out-Null
        Write-GampComponentMarker $p.Dir ([ordered]@{ component = 'php'; version = "$Branch.1"; branch = $Branch; file = "php-$Branch.1-nts-Win32-vs17-x64.zip" })
    }

    function Test-Chain {
        param($Ca, $Cert)
        $chain = [Security.Cryptography.X509Certificates.X509Chain]::new()
        $chain.ChainPolicy.TrustMode = 'CustomRootTrust'
        $chain.ChainPolicy.RevocationMode = 'NoCheck'
        [void] $chain.ChainPolicy.CustomTrustStore.Add($Ca)
        [pscustomobject]@{ Ok = $chain.Build($Cert); Status = @($chain.ChainStatus | ForEach-Object { $_.Status.ToString() }) }
    }

    foreach ($d in 'site1', 'App\public', 'old', 'equine-quest.com', 'avec espace', '.git') { New-Item -ItemType Directory -Path (Join-Path $www $d) -Force | Out-Null }
    New-FakePhp '7.4'
    New-FakePhp '8.6'
    $script:ca = New-GampHttpsCa -Subject 'CN=gamp test CA, O=gamp' -Ephemeral
}

AfterAll {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Sites de www/' {
    AfterEach { Remove-Item -LiteralPath (Join-Path $root 'gamp.ini') -ErrorAction SilentlyContinue }

    It 'liste les dossiers (sauf ceux en .), nom d''hôte en minuscules, aucun hôte dédié sans réglage' {
        $sites = Get-GampSite $www -Quiet
        $sites.Name | Should -Be @('App', 'avec espace', 'equine-quest.com', 'old', 'site1')
        ($sites | Where-Object Name -eq 'App').Host | Should -Be 'app.localhost'
        ($sites | Where-Object Name -eq 'avec espace').Host | Should -BeNullOrEmpty
        ($sites | Where-Object Name -eq 'equine-quest.com').Host | Should -Be 'equine-quest.com.localhost'
        @($sites | Where-Object Dedicated).Count | Should -Be 0
    }

    It 'une section [sites.<dossier>] donne un hôte dédié (root, php)' {
        Set-TestIni "[sites.App]`r`nroot = public`r`n[sites.old]`r`nphp = 7.4`r`n"
        $sites = Get-GampSite $www -Quiet
        $app = $sites | Where-Object Name -eq 'App'
        $app.Dedicated | Should -BeTrue
        $app.DocRoot | Should -Be (Join-Path $www 'App\public')
        $app.Php | Should -BeNullOrEmpty
        ($sites | Where-Object Name -eq 'old').Php | Should -Be '7.4'
    }

    It 'réglages invalides : avertissement, site laissé au catch-all' {
        Set-TestIni "[sites.App]`r`nroot = ../x`r`n[sites.old]`r`nphp = 5.6`r`n[sites.site1]`r`nroot = absent`r`n[sites.fantome]`r`nphp = 7.4`r`n"
        $script:GampWarnings = [System.Collections.Generic.List[string]]::new()
        $sites = Get-GampSite $www
        @($sites | Where-Object Dedicated).Count | Should -Be 0
        $script:GampWarnings.Count | Should -Be 4
        ($script:GampWarnings -join "`n") | Should -Match 'PHP 5.6 n''est pas installé'
        ($script:GampWarnings -join "`n") | Should -Match 'fantome'
    }

    It 'fragment Apache : localhost, hôtes dédiés puis catch-all, avec le php-cgi de la branche du site' {
        Set-TestIni "[sites.App]`r`nroot = public`r`n[sites.old]`r`nphp = 7.4`r`n"
        $paths = Get-GampApachePath
        $settings = [pscustomobject]@{ HttpPort = 80; HttpsPort = 443; Allow = @('local') }
        $text = New-GampSitesApacheFragment $paths $settings (Get-GampSite $www -Quiet)
        $names = [regex]::Matches($text, 'ServerName (\S+)') | ForEach-Object { $_.Groups[1].Value }
        $names | Should -Be @('localhost', 'app.localhost', 'old.localhost', 'any.localhost')
        $text | Should -Match ([regex]::Escape("FcgidWrapper `"\`"$(ConvertTo-GampSlashPath (Get-GampPhpPath '7.4').Cgi)\`"`" .php"))
        $text | Should -Match ([regex]::Escape("VirtualDocumentRoot `"$(ConvertTo-GampSlashPath $www)/%-2+`""))
        $text | Should -Not -Match 'SSLEngine'
        (New-GampSitesApacheFragment $paths $settings (@() | Where-Object { $_ })) | Should -Match 'any\.localhost' -Because 'www/ vide'
    }

    It 'fragment Apache avec HTTPS : Listen https et les mêmes hôtes sur le port HTTPS' {
        $paths = Get-GampApachePath
        $settings = [pscustomobject]@{ HttpPort = 8080; HttpsPort = 8443; Allow = @('local') }
        $text = New-GampSitesApacheFragment $paths $settings (Get-GampSite $www -Quiet) -Https
        $text | Should -Match 'Listen 127\.0\.0\.1:8443 https'
        $text | Should -Match 'Listen \[::1\]:8443 https'
        ([regex]::Matches($text, '<VirtualHost \*:8443>')).Count | Should -Be 2
        ([regex]::Matches($text, 'SSLEngine on')).Count | Should -Be 2
        $text | Should -Match ([regex]::Escape("SSLCertificateFile `"$(ConvertTo-GampSlashPath $paths.SslDir)/localhost.crt`""))
    }

    It 'page d''accueil : sur localhost seulement, tant que www/ n''a pas d''index ; alias, droits et données' {
        Set-TestIni "[sites.old]`r`nphp = 7.4`r`n"
        $paths = Get-GampApachePath
        $settings = [pscustomobject]@{ HttpPort = 8080; HttpsPort = 8443; Allow = @('local', '192.168.1.0/24') }
        $text = New-GampSitesApacheFragment $paths $settings (Get-GampSite $www -Quiet) -HomePage
        ([regex]::Matches($text, '<If ')).Count | Should -Be 1
        $text | Should -Match "(?s)ServerName localhost\s+<If `"%\{REQUEST_URI\} == '/' && !-f '[^']+/www/index\.html' && !-f '[^']+/www/index\.php'`">\s+DirectoryIndex /\.gamp/index\.php"
        (New-GampSitesApacheFragment $paths $settings @()) | Should -Not -Match '<If '

        $frag = New-GampHomeApacheFragment $paths $settings
        $dir = ConvertTo-GampSlashPath (Join-Path $GampHome 'www')
        $frag | Should -Match ([regex]::Escape("Alias /.gamp/ `"$dir/`""))
        $frag | Should -Match 'Require local'
        $frag | Should -Match 'Require ip 192\.168\.1\.0/24'
        $frag | Should -Match ([regex]::Escape("SetEnv GAMP_HOME_DATA `"$(ConvertTo-GampSlashPath $paths.GampConfDir)/home.json`""))

        $data = Get-GampHomeData $paths $settings
        $data.php.default | Should -Be '8.6'
        @($data.php.branches.branch) | Should -Be @('7.4', '8.6')
        ($data.sites | Where-Object { $_.name -eq 'old' }).php | Should -Be '7.4'
        @($data.sites.name) | Should -Not -Contain 'avec espace'
        $data.apache.httpsPort | Should -BeNullOrEmpty -Because 'HTTPS inactif'
    }

    It 'adresse d''un site : port omis s''il est standard' {
        $settings = [pscustomobject]@{ HttpPort = 80; HttpsPort = 8443 }
        Get-GampSiteUrl $settings 'a.localhost' | Should -Be 'http://a.localhost/'
        Get-GampSiteUrl $settings 'a.localhost' -Https | Should -Be 'https://a.localhost:8443/'
    }
}

Describe 'gamp.ini : retrait d''une option et d''une section' {
    It 'retire une option puis la section, sans toucher au reste' {
        $lines = [System.Collections.Generic.List[string]]::new([string[]] @('[php]', 'default = 8.2', '', '[sites.a]', 'php = 7.4', 'root = public', '', '[sites."b.com"]', 'php = 8.2'))
        Remove-GampIniValue $lines @('sites', 'a') 'php' | Should -BeTrue
        Remove-GampIniValue $lines @('sites', 'a') 'php' | Should -BeFalse
        $lines | Should -Not -Contain 'php = 7.4'
        Remove-GampIniSection $lines @('sites', 'a') | Should -BeTrue
        $lines.ToArray() | Should -Be @('[php]', 'default = 8.2', '', '[sites."b.com"]', 'php = 8.2')
        Remove-GampIniSection $lines @('sites', 'b.com') | Should -BeTrue
        $lines.ToArray() | Should -Be @('[php]', 'default = 8.2', '')
    }
}

Describe 'HTTPS : CA et certificat' {
    It 'CA : autorité racine avec contrainte de noms critique' {
        $ca.Extensions | Where-Object { $_ -is [Security.Cryptography.X509Certificates.X509BasicConstraintsExtension] } | ForEach-Object { $_.CertificateAuthority | Should -BeTrue }
        $nc = $ca.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.30' }
        $nc | Should -Not -BeNullOrEmpty
        $nc.Critical | Should -BeTrue
    }

    It 'certificat des sites : reconnu par la CA, avec localhost et les IP locales' {
        $c = New-GampHttpsCertificate $ca @('site1.localhost', 'gest_tickets.localhost')
        (Test-Chain $ca $c.Certificate).Ok | Should -BeTrue
        $san = $c.Certificate.Extensions | Where-Object { $_ -is [Security.Cryptography.X509Certificates.X509SubjectAlternativeNameExtension] }
        @($san.EnumerateDnsNames()) | Should -Be @('localhost', 'site1.localhost', 'gest_tickets.localhost')
        @($san.EnumerateIPAddresses() | ForEach-Object ToString) | Should -Be @('127.0.0.1', '::1')
        $c.KeyPem | Should -Match 'BEGIN PRIVATE KEY'
    }

    It 'contrainte de noms : un certificat pour un vrai domaine est refusé' {
        $c = New-GampHttpsCertificate $ca @('www.google.com')
        $r = Test-Chain $ca $c.Certificate
        $r.Ok | Should -BeFalse
        $r.Status | Should -Contain 'HasNotPermittedNameConstraint'
    }

    It 'noms d''hôte acceptés dans le certificat' {
        foreach ($n in 'site1', 'gest_tickets', 'equine-quest.com', 'a-b.c_d') { Test-GampHttpsHostName $n | Should -BeTrue -Because $n }
        foreach ($n in 'avec espace', 'é', '-a', 'a.', 'a..b', '') { Test-GampHttpsHostName $n | Should -BeFalse -Because $n }
    }

    It 'certificat refait seulement si la liste des sites change' {
        $paths = Get-GampApachePath
        Update-GampHttpsCertificate $paths @('a.localhost') -Ca $ca | Should -Be 'created'
        Update-GampHttpsCertificate $paths @('a.localhost') -Ca $ca | Should -Be 'unchanged'
        Update-GampHttpsCertificate $paths @('a.localhost', 'b.localhost') -Ca $ca | Should -Be 'created'
        $other = New-GampHttpsCa -Subject 'CN=gamp autre CA, O=gamp' -Ephemeral
        Update-GampHttpsCertificate $paths @('a.localhost', 'b.localhost') -Ca $other | Should -Be 'created' -Because 'signé par une autre CA'
        (Get-GampHttpsCertificateInfo $paths).names | Should -Be @('localhost', 'a.localhost', 'b.localhost')
    }

    It 'cacert.pem de PHP : bloc de la CA ajouté une seule fois, puis retiré' {
        $file = Join-Path (Get-GampPhpBase) 'cacert.pem'
        [IO.File]::WriteAllText($file, "## racines`n-----BEGIN CERTIFICATE-----`nAAAA`n-----END CERTIFICATE-----`n")
        Update-GampPhpCacertCa -Ca $ca | Should -Be 'added'
        Update-GampPhpCacertCa -Ca $ca | Should -Be 'added'
        $text = [IO.File]::ReadAllText($file)
        ([regex]::Matches($text, 'BEGIN CERTIFICATE')).Count | Should -Be 2
        $text | Should -Match ([regex]::Escape($script:GampCaPemBegin))
        Update-GampPhpCacertCa -Ca $null | Should -Be 'removed'
        [IO.File]::ReadAllText($file) | Should -Be "## racines`n-----BEGIN CERTIFICATE-----`nAAAA`n-----END CERTIFICATE-----`n"
    }
}
