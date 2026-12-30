using System.Text.Json;
using Exchange.Cli;
using Exchange.Data;
using Microsoft.Data.SqlClient;

var connection = Environment.GetEnvironmentVariable("EXCHANGE_SQL");
if (string.IsNullOrWhiteSpace(connection))
{
    Console.Error.WriteLine("Set EXCHANGE_SQL to a SQL connection string.");
    return 2;
}

try
{
    switch (args)
    {
        case ["migrate", var directory]:
            await Migrations.RunAsync(connection, directory, rollback: false);
            return 0;
        case ["rollback", var directory]:
            await Migrations.RunAsync(connection, directory, rollback: true);
            return 0;
        case ["load", var path]:
            var result = await new ReferenceLoader(connection).LoadAsync(path, default);
            Console.WriteLine(JsonSerializer.Serialize(result));
            return result.Published ? 0 : 1;
        case ["replay", var id, ..] when args.Length is 2 or 3 && long.TryParse(id, out var number):
            var outcome = await new ExchangeStore(connection).ReplayAsync(number, args.ElementAtOrDefault(2), default);
            Console.WriteLine(outcome);
            return outcome == "Routed" ? 0 : 1;
        case ["sql", var path]:
            await using (var sql = new SqlConnection(connection))
            {
                await sql.OpenAsync();
                var statement = await File.ReadAllTextAsync(path);
                using var command = new SqlCommand(statement, sql) { CommandTimeout = 120 };
                await command.ExecuteNonQueryAsync();
            }
            return 0;
        default:
            Console.Error.WriteLine("Usage: migrate|rollback DB_DIRECTORY, load CSV, replay ID [JURISDICTION], or sql FILE");
            return 2;
    }
}
catch (SqlException error)
{
    Console.Error.WriteLine($"SQL command failed ({error.Number}). {error.Message}");
    return 1;
}
catch (Exception error) when (error is IOException or InvalidDataException or InvalidOperationException)
{
    Console.Error.WriteLine(error.Message);
    return 1;
}
