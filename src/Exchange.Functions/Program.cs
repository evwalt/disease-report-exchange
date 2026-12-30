using Azure.Identity;
using Exchange.Data;
using Microsoft.ApplicationInsights.Extensibility;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

var host = new HostBuilder()
    .ConfigureFunctionsWorkerDefaults()
    .ConfigureServices(services =>
    {
        var connection = Environment.GetEnvironmentVariable("EXCHANGE_SQL")
            ?? throw new InvalidOperationException("EXCHANGE_SQL is required.");
        var timeout = int.TryParse(Environment.GetEnvironmentVariable("EXCHANGE_SQL_TIMEOUT"), out var seconds) && seconds > 0 ? seconds : 15;
        services.AddSingleton(new ExchangeStore(connection, timeout));
        services.AddSingleton(new ReferenceLoader(connection));
        services.AddApplicationInsightsTelemetryWorkerService();
        services.ConfigureFunctionsApplicationInsights();
        if (Environment.GetEnvironmentVariable("EXCHANGE_IDENTITY_CLIENT_ID") is { Length: > 0 } clientId)
        {
            services.Configure<TelemetryConfiguration>(telemetry =>
                telemetry.SetAzureTokenCredential(new ManagedIdentityCredential(ManagedIdentityId.FromUserAssignedClientId(clientId))));
        }
        services.Configure<LoggerFilterOptions>(options =>
        {
            var filter = options.Rules.FirstOrDefault(rule =>
                rule.ProviderName == "Microsoft.Extensions.Logging.ApplicationInsights.ApplicationInsightsLoggerProvider");
            if (filter is not null) options.Rules.Remove(filter);
        });
    })
    .Build();
await host.RunAsync();
