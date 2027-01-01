using System.Data;
using Exchange.Core;
using Microsoft.Data.SqlClient;

namespace Exchange.Data;

public sealed record ExpiringCertificate(long CertificateId, string Facility, DateTimeOffset NotAfter);

public sealed partial class ExchangeStore
{
    public async Task<PartnerCertificate?> FindPartnerCertificateAsync(byte[] thumbprint, CancellationToken cancellationToken)
    {
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = Procedure(connection, "dbo.FindPartnerCertificate");
        command.Parameters.Add("@Thumbprint", SqlDbType.Binary, 32).Value = thumbprint;
        await using var reader = await command.ExecuteReaderAsync(CommandBehavior.SingleRow, cancellationToken);
        if (!await reader.ReadAsync(cancellationToken)) return null;
        return new(reader.GetString(0), reader.GetDateTimeOffset(1), reader.GetDateTimeOffset(2), reader.GetString(3) == "Revoked");
    }

    public async Task RegisterPartnerCertificateAsync(byte[] thumbprint, string facility, DateTimeOffset notBefore,
        DateTimeOffset notAfter, CancellationToken cancellationToken)
    {
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = Procedure(connection, "dbo.RegisterPartnerCertificate");
        command.Parameters.Add("@Facility", SqlDbType.NVarChar, 150).Value = facility;
        command.Parameters.Add("@Thumbprint", SqlDbType.Binary, 32).Value = thumbprint;
        command.Parameters.Add("@NotBefore", SqlDbType.DateTimeOffset).Value = notBefore;
        command.Parameters.Add("@NotAfter", SqlDbType.DateTimeOffset).Value = notAfter;
        await command.ExecuteNonQueryAsync(cancellationToken);
    }

    public async Task RevokePartnerCertificateAsync(byte[] thumbprint, CancellationToken cancellationToken)
    {
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = Procedure(connection, "dbo.RevokePartnerCertificate");
        command.Parameters.Add("@Thumbprint", SqlDbType.Binary, 32).Value = thumbprint;
        await command.ExecuteNonQueryAsync(cancellationToken);
    }

    public async Task<IReadOnlyList<ExpiringCertificate>> ExpiringPartnerCertificatesAsync(int days, CancellationToken cancellationToken)
    {
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = Procedure(connection, "dbo.ExpiringPartnerCertificates");
        command.Parameters.Add("@Days", SqlDbType.Int).Value = days;
        await using var reader = await command.ExecuteReaderAsync(cancellationToken);
        var result = new List<ExpiringCertificate>();
        while (await reader.ReadAsync(cancellationToken))
            result.Add(new(reader.GetInt64(0), reader.GetString(1), reader.GetDateTimeOffset(2)));
        return result;
    }
}
