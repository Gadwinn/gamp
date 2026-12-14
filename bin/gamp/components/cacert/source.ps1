# Certificats racines au format PEM (extraits de Mozilla par curl.se), pour curl et openssl dans PHP.
# Toujours la dernière version, sous le même nom ; SHA256 publié à côté.

Register-GampSource -Name 'cacert' -Summary 'Certificats racines pour PHP (curl.se, extraits de Mozilla)' `
    -Page 'https://curl.se/docs/caextract.html' `
    -List { [ordered]@{ branch = 'latest'; version = 'latest'; status = 'current' } } `
    -Resolve {
        param($Spec)
        if ($Spec -ne 'latest') { throw (New-GampVersionNotFound 'cacert' $Spec 'Seule la dernière version est proposée') }
        $url = 'https://curl.se/ca/cacert.pem'
        $sha = Get-GampChecksumFromText (Invoke-GampWebRequest "$url.sha256") 'cacert.pem'
        if (-not $sha) { throw (New-GampSourceChanged 'cacert' "$url.sha256" 'https://curl.se/docs/caextract.html') }
        New-GampRelease -Source 'cacert' -Version 'latest' -Branch 'latest' -FileName 'cacert.pem' -Url $url `
            -Page 'https://curl.se/docs/caextract.html' -Sha256 $sha -Volatile
    }
