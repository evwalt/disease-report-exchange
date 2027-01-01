using System.Net;
using System.Text.Json;
using System.Text.Json.Serialization;
using Exchange.Data;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Azure.Functions.Worker.Http;
using Microsoft.Data.SqlClient;

namespace Exchange.Functions;

public sealed class ReviewEndpoints(ExchangeStore store)
{
    private static readonly ReviewAuthorization? Authorization = ReviewAuthorization.FromEnvironment();

    [Function("NextReview")]
    public async Task<HttpResponseData> Next(
        [HttpTrigger(AuthorizationLevel.Anonymous, "get", Route = "review/next")] HttpRequestData request,
        CancellationToken cancellationToken)
    {
        if (await DenialAsync(request) is { } denial) return denial;
        try
        {
            var item = await store.NextReviewAsync(cancellationToken);
            return await JsonAsync(request, new { id = item }, HttpStatusCode.OK, cancellationToken);
        }
        catch (SqlException) { return request.CreateResponse(HttpStatusCode.ServiceUnavailable); }
    }

    [Function("ReplayReview")]
    public async Task<HttpResponseData> Replay(
        [HttpTrigger(AuthorizationLevel.Anonymous, "post", Route = "review/{id:long}/replay")] HttpRequestData request,
        long id, CancellationToken cancellationToken)
    {
        if (await DenialAsync(request) is { } denial) return denial;
        var buffer = new byte[1024];
        var length = await request.Body.ReadAtLeastAsync(buffer, buffer.Length, false, cancellationToken);
        if (length == buffer.Length) return request.CreateResponse(HttpStatusCode.RequestEntityTooLarge);
        Decision? decision;
        try { decision = JsonSerializer.Deserialize<Decision>(buffer.AsSpan(0, length)); }
        catch (JsonException) { return request.CreateResponse(HttpStatusCode.BadRequest); }
        var jurisdiction = decision?.Jurisdiction;
        if (id <= 0 || string.IsNullOrWhiteSpace(jurisdiction) || jurisdiction.Length > 80)
            return request.CreateResponse(HttpStatusCode.BadRequest);

        try
        {
            var outcome = await store.ReplayReviewAsync(id, jurisdiction, cancellationToken);
            var status = outcome == "Routed" ? HttpStatusCode.OK : HttpStatusCode.UnprocessableEntity;
            return await JsonAsync(request, new { outcome }, status, cancellationToken);
        }
        catch (SqlException error) when (error.Number is 51001 or 51002)
        {
            return request.CreateResponse(HttpStatusCode.Conflict);
        }
        catch (SqlException) { return request.CreateResponse(HttpStatusCode.ServiceUnavailable); }
    }

    private static async Task<HttpResponseData?> DenialAsync(HttpRequestData request)
    {
        if (Authorization is null) return request.CreateResponse(HttpStatusCode.NotFound);
        var allowed = request.Headers.TryGetValues("Authorization", out var values)
            && await Authorization.AllowsAsync(values);
        return allowed ? null : request.CreateResponse(HttpStatusCode.Unauthorized);
    }

    private static async Task<HttpResponseData> JsonAsync(
        HttpRequestData request, object body, HttpStatusCode status, CancellationToken cancellationToken)
    {
        var response = request.CreateResponse(status);
        response.Headers.Add("Cache-Control", "no-store");
        await response.WriteAsJsonAsync(body, cancellationToken);
        return response;
    }

    private sealed record Decision([property: JsonPropertyName("jurisdiction")] string? Jurisdiction);
}
