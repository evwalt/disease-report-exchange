using System.Net;
using System.Text;
using Exchange.Core;
using Exchange.Data;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Azure.Functions.Worker.Http;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Logging;

namespace Exchange.Functions;

public sealed class ExchangeEndpoints(ExchangeStore store, ReferenceLoader loader, ILogger<ExchangeEndpoints> log)
{
    private static readonly bool RequireCertificate =
        !string.Equals(Environment.GetEnvironmentVariable("EXCHANGE_REQUIRE_PARTNER_CERTIFICATE"), "false", StringComparison.OrdinalIgnoreCase);
    private const int MaxBytes = 256 * 1024;
    private static readonly UTF8Encoding Utf8 = new(false, true);

    [Function("ReceiveReport")]
    public async Task<HttpResponseData> Receive(
        [HttpTrigger(AuthorizationLevel.Function, "post", Route = "reports")] HttpRequestData request,
        CancellationToken cancellationToken)
    {
        using var body = new MemoryStream();
        var buffer = new byte[8192];
        int read;
        while ((read = await request.Body.ReadAsync(buffer, cancellationToken)) != 0)
        {
            if (body.Length + read > MaxBytes) return request.CreateResponse(HttpStatusCode.RequestEntityTooLarge);
            body.Write(buffer, 0, read);
        }

        string raw;
        try { raw = Utf8.GetString(body.GetBuffer(), 0, (int)body.Length); }
        catch (DecoderFallbackException) { return request.CreateResponse(HttpStatusCode.BadRequest); }

        var intake = Reports.Validate(raw);
        // Only log identifiers admitted to the synthetic interface's documented logging alphabet.
        var control = intake.ControlId is { } value && value.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_')
            ? value : "[unavailable]";
        Receipt receipt;
        try
        {
            if (RequireCertificate)
            {
                var thumbprint = request.Headers.TryGetValues(PartnerCertificates.Header, out var values)
                    ? string.Join(",", values) : null;
                var certificate = PartnerCertificates.ParseThumbprint(thumbprint) is { } hash
                    ? await store.FindPartnerCertificateAsync(hash, cancellationToken) : null;
                if (PartnerCertificates.Validate(thumbprint, certificate, intake.Facility, DateTimeOffset.UtcNow) is { } rejection)
                {
                    log.LogWarning("Partner intake rejected {Reason}", rejection);
                    var denied = request.CreateResponse(HttpStatusCode.Forbidden);
                    await denied.WriteAsJsonAsync(new { reason = rejection.ToString() }, cancellationToken);
                    return denied;
                }
            }
            receipt = await store.ReceiveAsync(raw, intake, cancellationToken);
        }
        catch (SqlException error)
        {
            log.LogWarning("Intake {ControlId} {Outcome}", control, error.Number == -2 ? "Timeout" : "Unavailable");
            var unavailable = request.CreateResponse(HttpStatusCode.ServiceUnavailable);
            unavailable.Headers.Add("Retry-After", "5");
            return unavailable;
        }

        var outcome = receipt.Outcome switch
        {
            "New" when receipt.Reason is "UnknownJurisdiction" => "ManualReview",
            "New" => receipt.AckCode,
            _ => receipt.Outcome
        };
        log.LogInformation("Intake {ControlId} {Outcome}", control, outcome);
        var status = (receipt.Reason, receipt.AckCode) switch
        {
            ("ControlIdConflict", _) => HttpStatusCode.Conflict,
            ("UnknownJurisdiction", _) => HttpStatusCode.Accepted,
            (_, "AA") => HttpStatusCode.OK,
            (_, "AE") => HttpStatusCode.UnprocessableEntity,
            _ => HttpStatusCode.BadRequest
        };
        var response = request.CreateResponse(status);
        response.Headers.Add("Content-Type", "application/hl7-v2; charset=utf-8");
        await response.Body.WriteAsync(Utf8.GetBytes(receipt.Ack), cancellationToken);
        return response;
    }

    [Function("Live")]
    public HttpResponseData Live([HttpTrigger(AuthorizationLevel.Anonymous, "get", Route = "health/live")] HttpRequestData request) =>
        request.CreateResponse(HttpStatusCode.OK);

    [Function("Ready")]
    public async Task<HttpResponseData> Ready(
        [HttpTrigger(AuthorizationLevel.Anonymous, "get", Route = "health/ready")] HttpRequestData request,
        CancellationToken cancellationToken)
    {
        try
        {
            return request.CreateResponse(await store.ReadyAsync(cancellationToken)
                ? HttpStatusCode.OK : HttpStatusCode.ServiceUnavailable);
        }
        catch (SqlException) { return request.CreateResponse(HttpStatusCode.ServiceUnavailable); }
    }

    [Function("LoadReference")]
    public async Task Load([TimerTrigger("0 0 3 * * *")] TimerInfo timer, CancellationToken cancellationToken)
    {
        var file = Environment.GetEnvironmentVariable("EXCHANGE_REFERENCE_FILE")
            ?? Path.Combine(AppContext.BaseDirectory, "data", "idbcounts.csv");
        try
        {
            var result = await loader.LoadAsync(file, cancellationToken);
            log.LogInformation("Reference load {Outcome}", result.Published ? "Published" : "Quarantined");
        }
        catch (Exception error) when (error is SqlException or IOException or InvalidDataException)
        {
            log.LogError("Reference load {Outcome}", "Failed");
            throw new InvalidOperationException("Reference load failed.");
        }
    }

    [Function("MeasureDeadLetters")]
    public async Task Measure([TimerTrigger("0 */5 * * * *")] TimerInfo timer, CancellationToken cancellationToken) =>
        log.LogInformation("Dead-letter backlog {OpenCount}", await store.OpenDeadLettersAsync(cancellationToken));
}
