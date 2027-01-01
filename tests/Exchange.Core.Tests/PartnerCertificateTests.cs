using Exchange.Core;
using Xunit;

namespace Exchange.Core.Tests;

public sealed class PartnerCertificateTests
{
    [Theory]
    [InlineData(null, false, 0, 1, false, "FAKE-LAB", CertificateRejection.MissingCertificate)]
    [InlineData("unknown", false, 0, 1, false, "FAKE-LAB", CertificateRejection.UnknownCertificate)]
    [InlineData("known", true, 1, 2, false, "FAKE-LAB", CertificateRejection.CertificateNotYetValid)]
    [InlineData("known", true, -1, 0, false, "FAKE-LAB", CertificateRejection.ExpiredCertificate)]
    [InlineData("known", true, 0, 1, true, "FAKE-LAB", CertificateRejection.RevokedCertificate)]
    [InlineData("known", true, 0, 1, false, "fake-lab", CertificateRejection.WrongSender)]
    [InlineData("known", true, 0, 1, false, "FAKE-LAB", null)]
    [InlineData("renewed", true, -1, 2, false, "FAKE-LAB", null)]
    public void ValidatesRegisteredCertificate(string? thumbprint, bool registered, int start, int end,
        bool revoked, string facility, CertificateRejection? expected)
    {
        var now = DateTimeOffset.UnixEpoch;
        var certificate = registered ? new PartnerCertificate("FAKE-LAB", now.AddDays(start), now.AddDays(end), revoked) : null;
        Assert.Equal(expected, PartnerCertificates.Validate(thumbprint, certificate, facility, now));
    }
}
