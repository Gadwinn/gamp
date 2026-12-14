# Erreurs de gamp : un code stable (pour les scripts et le MCP) et un code de sortie.

$script:GampExitCodes = [ordered]@{
    ok                  = 0
    error               = 1
    internal            = 1
    config_invalid      = 1
    network_error       = 1
    download_failed     = 1
    checksum_mismatch   = 1
    source_invalid      = 1
    vcredist_required   = 1
    port_in_use         = 1
    sql_error           = 1
    usage               = 2
    unknown_command     = 2
    unknown_option      = 2
    missing_argument    = 2
    invalid_argument    = 2
    admin_required      = 3
    elevation_cancelled = 3
    not_found           = 4
}

class GampError : System.Exception {
    [string] $Code
    [int] $ExitCode
    [object] $Details

    GampError([string] $code, [string] $message, [int] $exitCode, [object] $details) : base($message) {
        $this.Code = $code
        $this.ExitCode = $exitCode
        $this.Details = $details
    }
}

function New-GampError {
    param(
        [Parameter(Mandatory)][string] $Code,
        [Parameter(Mandatory)][string] $Message,
        [object] $Details
    )
    $exit = if ($script:GampExitCodes.Contains($Code)) { $script:GampExitCodes[$Code] } else { 1 }
    [GampError]::new($Code, $Message, $exit, $Details)
}
