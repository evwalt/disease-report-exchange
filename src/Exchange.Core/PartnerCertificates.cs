namespace Exchange.Core;

public sealed record PartnerCertificate(string Facility, DateTimeOffset NotBefore, DateTimeOffset NotAfter, bool Revoked);

public enum CertificateRejection
{
    MissingCertificate,
    UnknownCertificate,
    RevokedCertificate,
    CertificateNotYetValid,
    ExpiredCertificate,
    WrongSender
}

public static class PartnerCertificates
{
    public const string Header = "x-exchange-certificate-sha256";

    public static byte[]? ParseThumbprint(string? thumbprint) =>
        thumbprint is { Length: 64 } && thumbprint.All(char.IsAsciiHexDigit)
            ? Convert.FromHexString(thumbprint) : null;

    public static CertificateRejection? Validate(string? thumbprint, PartnerCertificate? certificate,
        string? facility, DateTimeOffset now)
    {
        if (string.IsNullOrEmpty(thumbprint)) return CertificateRejection.MissingCertificate;
        if (certificate is null) return CertificateRejection.UnknownCertificate;
        if (certificate.Revoked) return CertificateRejection.RevokedCertificate;
        if (now < certificate.NotBefore) return CertificateRejection.CertificateNotYetValid;
        if (now >= certificate.NotAfter) return CertificateRejection.ExpiredCertificate;
        if (!string.Equals(facility, certificate.Facility, StringComparison.Ordinal)) return CertificateRejection.WrongSender;
        return null;
    }
}
