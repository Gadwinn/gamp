# Microsoft Visual C++ Redistributable (x64), requis par Apache, PHP et MariaDB.
# Lien permanent vers la dernière version ; pas de somme publiée : la signature Microsoft est vérifiée.

Register-GampSource -Name 'vcredist' -Summary 'Microsoft Visual C++ Redistributable x64 (requis par Apache, PHP, MariaDB)' `
    -Page 'https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist' `
    -List { [ordered]@{ branch = '14'; version = 'latest'; status = 'current' } } `
    -Resolve {
        param($Spec)
        if ($Spec -notin 'latest', '14') { throw (New-GampVersionNotFound 'vcredist' $Spec 'Seule la dernière version est proposée') }
        New-GampRelease -Source 'vcredist' -Version 'latest' -Branch '14' -FileName 'VC_redist.x64.exe' `
            -Url 'https://aka.ms/vc14/vc_redist.x64.exe' -Page 'https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist' `
            -Signer 'Microsoft Corporation' -Volatile
    }
