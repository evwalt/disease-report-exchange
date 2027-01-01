[CmdletBinding()]
param(
    [Parameter(Mandatory)] [uri] $Gateway,
    [Parameter(Mandatory)] [string] $Certificate,
    [Parameter(Mandatory)] [string] $PrivateKey,
    [string] $CaFile,
    [ValidatePattern('^[A-Fa-f0-9]{64}$')] [string] $RegisteredThumbprint
)

$ErrorActionPreference = 'Stop'
if ($Gateway.Scheme -ne 'https') { throw 'Use an HTTPS gateway URL.' }

$cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPemFile(
    (Resolve-Path $Certificate).Path, (Resolve-Path $PrivateKey).Path)
$thumbprint = $cert.GetCertHashString([System.Security.Cryptography.HashAlgorithmName]::SHA256)
$now = [DateTime]::UtcNow
$dates = if ($now -lt $cert.NotBefore.ToUniversalTime()) { 'Not yet valid' }
    elseif ($now -ge $cert.NotAfter.ToUniversalTime()) { 'Expired' }
    else { 'Current' }
"Certificate UTC window: $($cert.NotBefore.ToUniversalTime().ToString('o')) to $($cert.NotAfter.ToUniversalTime().ToString('o')) ($dates)"
"SHA-256: $thumbprint"
if ($RegisteredThumbprint) {
    if ($thumbprint -eq $RegisteredThumbprint) { 'Thumbprint matches the supplied registry value.' }
    else { 'Thumbprint mismatch. Register this leaf or select the registered client certificate.' }
}

$verify = @('verify', '-purpose', 'sslclient')
if ($CaFile) { $verify += @('-CAfile', (Resolve-Path $CaFile).Path) }
& openssl @verify (Resolve-Path $Certificate).Path
if ($LASTEXITCODE -ne 0) { 'Chain failed local validation. Review the issuer, missing intermediates, and leaf dates.' }

$client = [System.Net.Sockets.TcpClient]::new()
$timeout = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(15))
try {
    $client.ConnectAsync($Gateway.IdnHost, $Gateway.Port, $timeout.Token).AsTask().GetAwaiter().GetResult()
    $tls = [System.Net.Security.SslStream]::new($client.GetStream())
    try {
        $options = [System.Net.Security.SslClientAuthenticationOptions]::new()
        $options.TargetHost = $Gateway.IdnHost
        $options.ClientCertificates = [System.Security.Cryptography.X509Certificates.X509CertificateCollection]::new()
        [void] $options.ClientCertificates.Add($cert)
        $options.EnabledSslProtocols = [System.Security.Authentication.SslProtocols]::Tls12 -bor
            [System.Security.Authentication.SslProtocols]::Tls13
        $tls.AuthenticateAsClientAsync($options, $timeout.Token).GetAwaiter().GetResult()
        "Negotiated TLS: $($tls.SslProtocol)"
        "Client credential in handshake: $($null -ne $tls.LocalCertificate)"
    } finally { $tls.Dispose() }
} catch {
    "Handshake failed: $($_.Exception.GetBaseException().Message)"
    exit 1
} finally {
    $timeout.Dispose()
    $client.Dispose()
    $cert.Dispose()
}
