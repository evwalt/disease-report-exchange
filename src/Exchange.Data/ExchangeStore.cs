using System.Data;
using System.Security.Cryptography;
using System.Text;
using Exchange.Core;
using Microsoft.Data.SqlClient;

namespace Exchange.Data;

public sealed record Receipt(long IntakeId, string AckCode, string Ack, string Outcome, string? Reason);

public sealed partial class ExchangeStore(string connectionString, int commandTimeout = 15)
{
    public async Task<Receipt> ReceiveAsync(string raw, Intake intake, CancellationToken cancellationToken)
    {
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = Procedure(connection, "dbo.ReceiveReport");
        command.Parameters.Add("@Facility", SqlDbType.NVarChar, 150).Value = Db(intake.Facility);
        command.Parameters.Add("@ControlId", SqlDbType.NVarChar, 150).Value = Db(intake.ControlId);
        command.Parameters.Add("@ContentHash", SqlDbType.Binary, 32).Value = SHA256.HashData(Encoding.UTF8.GetBytes(raw));
        command.Parameters.Add("@RawMessage", SqlDbType.NVarChar, -1).Value = raw;
        command.Parameters.Add("@AckCode", SqlDbType.Char, 2).Value = intake.Code;
        command.Parameters.Add("@Ack", SqlDbType.NVarChar, -1).Value = intake.Ack;
        command.Parameters.Add("@ConflictAck", SqlDbType.NVarChar, -1).Value = intake.ConflictAck;
        command.Parameters.Add("@Reason", SqlDbType.VarChar, 32).Value = Db(intake.Reason);
        command.Parameters.Add("@CanonicalJson", SqlDbType.NVarChar, -1).Value = Db(intake.Report?.ToJson());
        command.Parameters.Add("@CanonicalXml", SqlDbType.Xml).Value = Db(intake.Report?.ToXml());
        await using var reader = await command.ExecuteReaderAsync(CommandBehavior.SingleRow, cancellationToken);
        if (!await reader.ReadAsync(cancellationToken)) throw new InvalidOperationException("Intake returned no receipt.");
        return new(reader.GetInt64(0), reader.GetString(1), reader.GetString(2), reader.GetString(3),
            reader.IsDBNull(4) ? null : reader.GetString(4));
    }

    public async Task<bool> ReadyAsync(CancellationToken cancellationToken) =>
        await ScalarAsync("dbo.ExchangeReady", cancellationToken) is true;

    public async Task<long> OpenDeadLettersAsync(CancellationToken cancellationToken) =>
        (long)(await ScalarAsync("dbo.OpenDeadLetterCount", cancellationToken)
            ?? throw new InvalidOperationException("No dead-letter count returned."));

    public async Task<string> ReplayAsync(long id, string? jurisdiction, CancellationToken cancellationToken)
    {
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = Procedure(connection, "dbo.ReplayDeadLetter");
        command.Parameters.Add("@DeadLetterId", SqlDbType.BigInt).Value = id;
        command.Parameters.Add("@Jurisdiction", SqlDbType.NVarChar, 80).Value = Db(jurisdiction);
        return (string?)await command.ExecuteScalarAsync(cancellationToken) ?? "Unknown";
    }

    private async Task<object?> ScalarAsync(string procedure, CancellationToken cancellationToken)
    {
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var command = Procedure(connection, procedure);
        return await command.ExecuteScalarAsync(cancellationToken);
    }

    private SqlCommand Procedure(SqlConnection connection, string name) =>
        new(name, connection) { CommandType = CommandType.StoredProcedure, CommandTimeout = commandTimeout };

    internal static object Db(string? value) => value is null ? DBNull.Value : value;
}
