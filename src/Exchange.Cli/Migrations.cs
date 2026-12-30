using System.Security.Cryptography;
using System.Text.RegularExpressions;
using Microsoft.Data.SqlClient;

namespace Exchange.Cli;

internal static class Migrations
{
    public static async Task RunAsync(string connectionString, string directory, bool rollback)
    {
        var options = SearchOption.TopDirectoryOnly;
        var files = Directory.GetFiles(Path.Combine(directory, "changes"), "*.sql", options)
            .Order(StringComparer.Ordinal).Select(path =>
            {
                var name = Path.GetFileName(path);
                if (!Regex.IsMatch(name, @"^\d{3}-[a-z0-9-]+\.sql$"))
                    throw new InvalidDataException($"Invalid migration name {name}.");
                var reverse = Path.Combine(directory, "rollback", name);
                return (Name: name, Forward: File.ReadAllBytes(path), Reverse: File.ReadAllBytes(reverse));
            }).ToArray();
        if (files.Length == 0 || files.Select(file => file.Name[..3]).Distinct().Count() != files.Length)
            throw new InvalidDataException("Missing migrations or duplicate migration versions.");

        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync();
        await using var tx = (SqlTransaction)await connection.BeginTransactionAsync();
        await Execute("""
            SET XACT_ABORT ON;
            DECLARE @Lock int;
            EXEC @Lock = sys.sp_getapplock @Resource = 'exchange:migrations', @LockMode = 'Exclusive', @LockOwner = 'Transaction';
            IF @Lock < 0 THROW 51004, 'Could not acquire migration lock.', 1;
            IF OBJECT_ID('dbo.SchemaChange', 'U') IS NULL
                CREATE TABLE dbo.SchemaChange (
                    ChangeId bigint IDENTITY PRIMARY KEY, VersionName varchar(100) NOT NULL,
                    ApplyHash char(64) NOT NULL, RollbackHash char(64) NOT NULL, Applied bit NOT NULL,
                    Actor sysname NOT NULL DEFAULT ORIGINAL_LOGIN(), ExecutedAt datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
                );
            """);

        var history = new Dictionary<string, (string Forward, string Reverse, bool Applied)>(StringComparer.Ordinal);
        using (var query = new SqlCommand("""
                   SELECT VersionName, ApplyHash, RollbackHash, Applied
                   FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY VersionName ORDER BY ChangeId DESC) AS RowNumber
                         FROM dbo.SchemaChange) s WHERE RowNumber = 1;
                   """, connection, tx))
        await using (var reader = await query.ExecuteReaderAsync())
        {
            while (await reader.ReadAsync())
                history.Add(reader.GetString(0), (reader.GetString(1), reader.GetString(2), reader.GetBoolean(3)));
        }

        foreach (var (name, recorded) in history)
        {
            var file = files.FirstOrDefault(file => file.Name == name);
            if (file.Name is null || Hash(file.Forward) != recorded.Forward || Hash(file.Reverse) != recorded.Reverse)
                throw new InvalidDataException($"Migration or rollback file changed or disappeared: {name}");
        }
        var applied = files.Count(file => history.TryGetValue(file.Name, out var entry) && entry.Applied);
        if (files.Skip(applied).Any(file => history.TryGetValue(file.Name, out var entry) && entry.Applied))
            throw new InvalidDataException("Applied migrations must be a contiguous prefix.");
        if (rollback && applied == 0) throw new InvalidOperationException("No applied migration to roll back.");
        var execute = rollback ? files.Skip(applied - 1).Take(1) : files.Skip(applied);
        foreach (var (name, forward, reverse) in execute)
        {
            var script = System.Text.Encoding.UTF8.GetString(rollback ? reverse : forward).TrimStart('\uFEFF');
            foreach (var batch in Regex.Split(script, @"^\s*GO[ \t]*\r?$", RegexOptions.Multiline | RegexOptions.IgnoreCase))
                if (!string.IsNullOrWhiteSpace(batch)) await Execute(batch);
            using var insert = new SqlCommand("""
                INSERT dbo.SchemaChange(VersionName, ApplyHash, RollbackHash, Applied)
                VALUES (@Name, @ApplyHash, @RollbackHash, @Applied);
                """, connection, tx);
            insert.Parameters.AddWithValue("@Name", name);
            insert.Parameters.AddWithValue("@ApplyHash", Hash(forward));
            insert.Parameters.AddWithValue("@RollbackHash", Hash(reverse));
            insert.Parameters.AddWithValue("@Applied", !rollback);
            await insert.ExecuteNonQueryAsync();
            Console.WriteLine($"{(rollback ? "Rolled back" : "Applied")} {name}");
        }
        await tx.CommitAsync();

        async Task Execute(string sql)
        {
            using var command = new SqlCommand(sql, connection, tx) { CommandTimeout = 60 };
            await command.ExecuteNonQueryAsync();
        }
    }

    private static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes));
}
