# Commandes HTTPS (CA locale).

Register-GampCommand -Name 'https status' -ReadOnly `
    -Summary 'État du HTTPS local : CA, confiance de Windows, certificat d''Apache' `
    -Handler {
        param($p, $ctx)
        $ca = Get-GampHttpsCa
        $settings = Get-GampApacheSetting
        [ordered]@{
            active      = [bool] $ca
            ca          = if ($ca) { [ordered]@{ subject = $ca.Subject; thumbprint = $ca.Thumbprint; notAfter = $ca.NotAfter.ToString('s') } } else { $null }
            trusted     = if ($ca) { Test-GampHttpsCaTrusted $ca } else { $false }
            certificate = Get-GampHttpsCertificateInfo (Get-GampApachePath)
            port        = $settings.HttpsPort
        }
    } `
    -Format {
        param($d)
        if (-not $d.active) { return 'HTTPS inactif : gamp https install (une fois, admin).' }
        "CA : $($d.ca.subject), valable jusqu'au $($d.ca.notAfter)"
        if (-not $d.trusted) { 'Attention : la CA n''est pas reconnue par Windows (gamp https install).' }
        if ($d.certificate) { "Certificat : $($d.certificate.names.Count) noms, valable jusqu'au $($d.certificate.notAfter)" }
        else { 'Certificat d''Apache pas encore créé : gamp apache restart' }
    }

Register-GampCommand -Name 'https install' -RequiresAdmin `
    -Summary 'Active le HTTPS local : CA gamp reconnue par Windows et les navigateurs' `
    -Description 'Crée la CA locale si besoin (clé non exportable dans le magasin de l''utilisateur, valable seulement pour localhost, *.localhost et les IP locales), l''ajoute aux autorités racines de Windows et au cacert.pem de PHP, puis régénère Apache avec le certificat des sites. Relancer les navigateurs ouverts.' `
    -Handler { param($p, $ctx) Install-GampHttps } `
    -Format {
        param($d)
        "CA locale $(if ($d.created) { 'créée' } else { 'déjà présente' }) et reconnue par Windows. Relancer les navigateurs ouverts."
        if ($d.apache -eq 'restarted') { 'Apache redémarré : https://<dossier>.localhost' }
    }

Register-GampCommand -Name 'https remove' -RequiresAdmin `
    -Summary 'Retire la CA locale de gamp (Windows, PHP) et le certificat d''Apache' `
    -Handler { param($p, $ctx) Remove-GampHttps } `
    -Format { param($d) if ($d.removed.Count) { 'CA locale retirée, HTTPS désactivé.' } else { 'Aucune CA de gamp pour cet utilisateur.' } }
