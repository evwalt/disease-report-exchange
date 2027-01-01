using System.Data;
using Microsoft.Data.SqlClient;

namespace Exchange.Data;

public sealed partial class ExchangeStore
{
    public async Task<long?> NextReviewAsync(CancellationToken cancellationToken) =>
        (long?)await ScalarAsync("dbo.NextJurisdictionReview", cancellationToken);

    public async Task<string> ReplayReviewAsync(long id, string jurisdiction, CancellationToken cancellationToken)
    {
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = Procedure(connection, "dbo.ReplayJurisdictionReview");
        command.Parameters.Add("@DeadLetterId", SqlDbType.BigInt).Value = id;
        command.Parameters.Add("@Jurisdiction", SqlDbType.NVarChar, 80).Value = jurisdiction;
        return (string?)await command.ExecuteScalarAsync(cancellationToken)
            ?? throw new InvalidOperationException("Review replay returned no outcome.");
    }
}
