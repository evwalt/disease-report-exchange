using System.Data;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Data.SqlClient;
using Microsoft.VisualBasic.FileIO;

namespace Exchange.Data;

public sealed record LoadResult(Guid LoadId, int ValidRows, int QuarantinedRows, bool Published);

public sealed class ReferenceLoader(string connectionString)
{
    private const string Header = "DISEASE_NAME,YEAR,DATE_START,DATE_END,DATE_TYPE,RPT_AS_OF_DATE,LOCATION,LOCATION_LEVEL,METRIC_NAME,METRIC_VALUE,DATA_ANNOTATION,STRAT_ID,STRAT_VALUE";
    private static readonly string[] Fields =
        ["Disease", "ReportYear", "PeriodStart", "PeriodEnd", "DateType", "AsOfDate", "Location",
         "LocationLevel", "Metric", "MetricValue", "Annotation", "StratId", "StratValue"];

    public async Task<LoadResult> LoadAsync(string path, CancellationToken cancellationToken)
    {
        var bytes = await File.ReadAllBytesAsync(path, cancellationToken);
        var id = new Guid(SHA256.HashData(bytes).AsSpan(0, 16));
        using var stream = new MemoryStream(bytes);
        using var parser = new TextFieldParser(stream, new UTF8Encoding(false, true))
        {
            HasFieldsEnclosedInQuotes = true,
            TrimWhiteSpace = false
        };
        parser.SetDelimiters(",");
        if (!(parser.ReadFields() ?? []).SequenceEqual(Header.Split(',')))
            throw new InvalidDataException("The reference CSV headers do not match the expected layout.");

        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(cancellationToken);
        await using var transaction = (SqlTransaction)await connection.BeginTransactionAsync(cancellationToken);
        using var begin = Command("dbo.BeginReferenceLoad");
        begin.Parameters.Add("@Source", SqlDbType.NVarChar, 300).Value = Path.GetFileName(path);
        var stage = await begin.ExecuteScalarAsync(cancellationToken) is true;
        if (stage)
        {
            using var insert = Command("dbo.StageReferenceRow");
            var parameters = Fields.Select(name => insert.Parameters.Add("@" + name, SqlDbType.NVarChar, -1)).ToArray();
            var error = insert.Parameters.Add("@ParseError", SqlDbType.NVarChar, 150);
            while (!parser.EndOfData)
            {
                string[]? values = null;
                string? reason = null;
                try
                {
                    values = parser.ReadFields();
                    if (values?.Length != Fields.Length) reason = "Unexpected column count";
                }
                catch (MalformedLineException)
                {
                    reason = "Malformed CSV row";
                    values = [parser.ErrorLine];
                }

                for (var i = 0; i < parameters.Length; i++)
                    parameters[i].Value = ExchangeStore.Db(values?.ElementAtOrDefault(i));
                error.Value = ExchangeStore.Db(reason);
                await insert.ExecuteNonQueryAsync(cancellationToken);
            }
        }

        using var publish = Command("dbo.PublishReference");
        LoadResult result;
        await using (var reader = await publish.ExecuteReaderAsync(CommandBehavior.SingleRow, cancellationToken))
        {
            if (!await reader.ReadAsync(cancellationToken)) throw new InvalidOperationException("Reference load returned no result.");
            result = new(id, reader.GetInt32(0), reader.GetInt32(1), reader.GetBoolean(2));
        }
        await transaction.CommitAsync(cancellationToken);
        return result;

        SqlCommand Command(string procedure)
        {
            var command = new SqlCommand(procedure, connection, transaction) { CommandType = CommandType.StoredProcedure, CommandTimeout = 60 };
            command.Parameters.Add("@LoadId", SqlDbType.UniqueIdentifier).Value = id;
            return command;
        }
    }
}
