# HTTPS local : autorité de certification (CA) gamp et certificat des sites.
#
#   CA          magasin CurrentUser\My, clé non exportable (aucun fichier de clé) ; contrainte de noms :
#               valable seulement pour localhost, *.localhost, 127.0.0.0/8 et ::1 (inutilisable pour un vrai site)
#               certificat public ajouté à LocalMachine\Root (gamp https install, admin) et à bin/php/cacert.pem
#   certificat  bin/apache/conf/ssl/localhost.crt|key, signé par la CA ; SAN = localhost, IP locales et
#               <dossier>.localhost pour chaque dossier de www/ ; refait par Apache start/restart/run/config
#               quand la liste change (les navigateurs refusent *.localhost)
#
# HTTPS est actif dès que la CA existe.

$script:GampCaOrg = 'gamp'
$script:GampCaPemBegin = '# gamp : CA locale (début, ne pas modifier)'
$script:GampCaPemEnd = '# gamp : CA locale (fin)'

function Get-GampHttpsCaSubject {
    "CN=gamp local CA ($([Environment]::UserName)@$([Environment]::MachineName)), O=$script:GampCaOrg"
}

# CA de gamp de cet utilisateur (avec clé privée, valide), la plus récente ; $null sinon.
function Get-GampHttpsCa {
    $subject = Get-GampHttpsCaSubject
    $store = [Security.Cryptography.X509Certificates.X509Store]::new('My', 'CurrentUser')
    $store.Open('ReadOnly')
    try {
        @($store.Certificates | Where-Object { $_.Subject -eq $subject -and $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date) } |
                Sort-Object NotBefore) | Select-Object -Last 1
    } finally { $store.Close() }
}

function Test-GampHttpsActive { [bool] (Get-GampHttpsCa) }

# Extension Name Constraints (RFC 5280), critique : dNSName localhost (et ses sous-domaines), 127.0.0.0/8, ::1/128.
function New-GampNameConstraintExtension {
    $tag = { param([int] $n) [Formats.Asn1.Asn1Tag]::new([Formats.Asn1.TagClass]::ContextSpecific, $n) }
    $w = [Formats.Asn1.AsnWriter]::new([Formats.Asn1.AsnEncodingRules]::DER)
    [void] $w.PushSequence()
    $permitted = [Formats.Asn1.Asn1Tag]::new([Formats.Asn1.TagClass]::ContextSpecific, 0, $true)
    [void] $w.PushSequence($permitted)
    [void] $w.PushSequence(); $w.WriteCharacterString([Formats.Asn1.UniversalTagNumber]::IA5String, 'localhost', (& $tag 2)); $w.PopSequence()
    [void] $w.PushSequence(); $w.WriteOctetString([byte[]] (127, 0, 0, 0, 255, 0, 0, 0), (& $tag 7)); $w.PopSequence()
    $v6 = [byte[]]::new(32); $v6[15] = 1; for ($i = 16; $i -lt 32; $i++) { $v6[$i] = 255 }
    [void] $w.PushSequence(); $w.WriteOctetString($v6, (& $tag 7)); $w.PopSequence()
    $w.PopSequence($permitted)
    $w.PopSequence()
    [Security.Cryptography.X509Certificates.X509Extension]::new('2.5.29.30', $w.Encode(), $true)
}

# Crée la CA (10 ans) dans CurrentUser\My, clé RSA persistée non exportable. -Ephemeral : en mémoire (tests).
function New-GampHttpsCa {
    param([string] $Subject = (Get-GampHttpsCaSubject), [switch] $Ephemeral)
    $key = $null
    if ($Ephemeral) { $rsa = [Security.Cryptography.RSA]::Create(3072) }
    else {
        $p = [Security.Cryptography.CngKeyCreationParameters]::new()
        $p.ExportPolicy = [Security.Cryptography.CngExportPolicies]::None
        $p.Provider = [Security.Cryptography.CngProvider]::MicrosoftSoftwareKeyStorageProvider
        $p.Parameters.Add([Security.Cryptography.CngProperty]::new('Length', [BitConverter]::GetBytes(3072), [Security.Cryptography.CngPropertyOptions]::None))
        $key = [Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::Rsa, "gamp-ca-$([guid]::NewGuid().ToString('N'))", $p)
        $rsa = [Security.Cryptography.RSACng]::new($key)
    }
    try {
        $req = [Security.Cryptography.X509Certificates.CertificateRequest]::new($Subject, $rsa, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $true, 0, $true))
        $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new('KeyCertSign, CrlSign', $true))
        $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension]::new($req.PublicKey, $false))
        $req.CertificateExtensions.Add((New-GampNameConstraintExtension))
        $now = [DateTimeOffset]::UtcNow
        $ca = $req.CreateSelfSigned($now.AddDays(-1), $now.AddYears(10))
        if ($Ephemeral) { return $ca }
        $ca.FriendlyName = 'gamp : CA locale (localhost seulement)'
        $store = [Security.Cryptography.X509Certificates.X509Store]::new('My', 'CurrentUser')
        $store.Open('ReadWrite')
        try { $store.Add($ca) } finally { $store.Close() }
        $thumb = $ca.Thumbprint
        $ca.Dispose()
        Get-GampHttpsCa | Where-Object Thumbprint -eq $thumb
    } finally {
        if (-not $Ephemeral) { $rsa.Dispose(); $key.Dispose() }
    }
}

function Test-GampHttpsCaTrusted {
    param([Parameter(Mandatory)] $Ca)
    $store = [Security.Cryptography.X509Certificates.X509Store]::new('Root', 'LocalMachine')
    $store.Open('ReadOnly')
    try { [bool] ($store.Certificates | Where-Object Thumbprint -eq $Ca.Thumbprint) } finally { $store.Close() }
}

# Noms DNS d'un hôte acceptés dans le certificat (minuscules, lettres, chiffres, tirets, soulignés, points)
function Test-GampHttpsHostName {
    param([string] $Name)
    $Name -match '^[a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9_])?(\.[a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9_])?)*$' -and $Name.Length -le 253
}

# Certificat d'Apache signé par la CA : SAN = localhost, 127.0.0.1, ::1 et les noms donnés ; 397 jours.
function New-GampHttpsCertificate {
    param([Parameter(Mandatory)] $Ca, [string[]] $DnsNames = @())
    $key = [Security.Cryptography.RSA]::Create(2048)
    $req = [Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=localhost', $key, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $san = [Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
    foreach ($n in @('localhost') + $DnsNames | Select-Object -Unique) { $san.AddDnsName($n) }
    $san.AddIpAddress([Net.IPAddress]::Loopback)
    $san.AddIpAddress([Net.IPAddress]::IPv6Loopback)
    $req.CertificateExtensions.Add($san.Build($false))
    $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($false, $false, 0, $true))
    $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new('DigitalSignature, KeyEncipherment', $true))
    $eku = [Security.Cryptography.OidCollection]::new()
    [void] $eku.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.1'))
    $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($eku, $false))
    $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509AuthorityKeyIdentifierExtension]::CreateFromCertificate($Ca, $true, $false))
    $serial = [byte[]]::new(16)
    [Security.Cryptography.RandomNumberGenerator]::Fill($serial)
    $serial[0] = $serial[0] -band 0x7F
    $now = [DateTimeOffset]::UtcNow
    $cert = $req.Create($Ca, $now.AddDays(-1), $now.AddDays(397), $serial)
    [pscustomobject]@{ CertPem = $cert.ExportCertificatePem(); KeyPem = $key.ExportPkcs8PrivateKeyPem(); Certificate = $cert }
}

# Le certificat en place est-il encore bon : signé par cette CA, valable au moins 30 jours, mêmes noms ?
function Test-GampHttpsCertificateCurrent {
    param([Parameter(Mandatory)] $Ca, [Parameter(Mandatory)][string] $CertFile, [string[]] $DnsNames = @())
    if (-not (Test-Path -LiteralPath $CertFile)) { return $false }
    try { $cert = [Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem([IO.File]::ReadAllText($CertFile)) }
    catch { return $false }
    if ($cert.NotAfter -lt (Get-Date).AddDays(30)) { return $false }
    $chain = [Security.Cryptography.X509Certificates.X509Chain]::new()
    $chain.ChainPolicy.TrustMode = 'CustomRootTrust'
    $chain.ChainPolicy.RevocationMode = 'NoCheck'
    [void] $chain.ChainPolicy.CustomTrustStore.Add($Ca)
    if (-not $chain.Build($cert)) { return $false }
    $ext = $cert.Extensions | Where-Object { $_ -is [Security.Cryptography.X509Certificates.X509SubjectAlternativeNameExtension] } | Select-Object -First 1
    if (-not $ext) { return $false }
    $have = @($ext.EnumerateDnsNames() | Sort-Object -Unique)
    $want = @(@('localhost') + $DnsNames | Sort-Object -Unique)
    -not (Compare-Object $have $want)
}

# Refait le certificat d'Apache si besoin (CA présente) ; renvoie created | unchanged | inactive.
function Update-GampHttpsCertificate {
    param([Parameter(Mandatory)] $Paths, [string[]] $DnsNames = @(), $Ca = (Get-GampHttpsCa))
    if (-not $Ca) { return 'inactive' }
    $crt = Join-Path $Paths.SslDir 'localhost.crt'
    $keyFile = Join-Path $Paths.SslDir 'localhost.key'
    if ((Test-Path -LiteralPath $keyFile) -and (Test-GampHttpsCertificateCurrent $Ca $crt $DnsNames)) { return 'unchanged' }
    if (-not (Test-Path -LiteralPath $Paths.SslDir)) { New-Item -ItemType Directory -Path $Paths.SslDir -Force | Out-Null }
    $new = New-GampHttpsCertificate $Ca $DnsNames
    [IO.File]::WriteAllText($keyFile, $new.KeyPem + "`n", [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($crt, $new.CertPem + "`n", [Text.UTF8Encoding]::new($false))
    'created'
}

function Get-GampHttpsCertificateInfo {
    param([Parameter(Mandatory)] $Paths)
    $crt = Join-Path $Paths.SslDir 'localhost.crt'
    if (-not (Test-Path -LiteralPath $crt)) { return $null }
    $cert = [Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem([IO.File]::ReadAllText($crt))
    $ext = $cert.Extensions | Where-Object { $_ -is [Security.Cryptography.X509Certificates.X509SubjectAlternativeNameExtension] } | Select-Object -First 1
    [ordered]@{ path = $crt; names = @(if ($ext) { $ext.EnumerateDnsNames() }); notAfter = $cert.NotAfter.ToString('s') }
}

# Installe la CA : créée si absente, ajoutée à LocalMachine\Root (admin) et au cacert.pem de PHP ; Apache suit.
function Install-GampHttps {
    $ca = Get-GampHttpsCa
    $created = -not $ca
    if ($created) { $ca = New-GampHttpsCa }
    $trustedBefore = Test-GampHttpsCaTrusted $ca
    if (-not $trustedBefore) {
        $store = [Security.Cryptography.X509Certificates.X509Store]::new('Root', 'LocalMachine')
        $store.Open('ReadWrite')
        try { $store.Add([Security.Cryptography.X509Certificates.X509Certificate2]::new($ca.RawData)) } finally { $store.Close() }
    }
    $php = Update-GampPhpCacertCa
    [ordered]@{
        ca       = [ordered]@{ subject = $ca.Subject; thumbprint = $ca.Thumbprint; notAfter = $ca.NotAfter.ToString('s') }
        created  = $created
        trusted  = Test-GampHttpsCaTrusted $ca
        phpCacert = $php
        apache   = Sync-GampApache
    }
}

# Retire la CA de cet utilisateur (magasins Root et My, clé comprise), le certificat d'Apache et le bloc du cacert.pem.
function Remove-GampHttps {
    $subject = Get-GampHttpsCaSubject
    $my = [Security.Cryptography.X509Certificates.X509Store]::new('My', 'CurrentUser')
    $my.Open('ReadWrite')
    $removed = @()
    try {
        foreach ($c in @($my.Certificates | Where-Object Subject -eq $subject)) {
            $root = [Security.Cryptography.X509Certificates.X509Store]::new('Root', 'LocalMachine')
            $root.Open('ReadWrite')
            try { foreach ($r in @($root.Certificates | Where-Object Thumbprint -eq $c.Thumbprint)) { $root.Remove($r) } } finally { $root.Close() }
            $key = if ($c.HasPrivateKey) { [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($c) }
            $my.Remove($c)
            if ($key -is [Security.Cryptography.RSACng]) { $key.Key.Delete() }
            $removed += $c.Thumbprint
        }
    } finally { $my.Close() }
    $i = Get-GampApacheInstalled
    $paths = if ($i) { $i.Paths } else { Get-GampApachePath }
    foreach ($f in 'localhost.crt', 'localhost.key') { Remove-Item -LiteralPath (Join-Path $paths.SslDir $f) -Force -ErrorAction SilentlyContinue }
    $php = Update-GampPhpCacertCa
    [ordered]@{ removed = $removed; phpCacert = $php; apache = Sync-GampApache }
}
