using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Azure;
using Azure.Identity;
using Azure.Messaging.EventGrid;
using Azure.Storage.Blobs;
using Azure.Storage.Blobs.Models;
using Exchange.Core;
using Exchange.Data;
using Microsoft.Azure.Functions.Worker;
using Microsoft.Extensions.Logging;

namespace Exchange.Functions;

public sealed class PartnerBatch(ExchangeStore store, ILogger<PartnerBatch> log)
{
    private const int MaxBytes = 2 * 1024 * 1024;
    private const string SubjectPrefix = "/blobServices/default/containers/";
    private static readonly UTF8Encoding Utf8 = new(false, true);

    [Function("ReceivePartnerBatch")]
    public async Task Receive([EventGridTrigger] EventGridEvent notification, CancellationToken cancellationToken)
    {
        if (notification.EventType != "Microsoft.Storage.BlobCreated" ||
            !notification.Subject.StartsWith(SubjectPrefix, StringComparison.Ordinal)) return;
        var source = notification.Subject[SubjectPrefix.Length..].Split("/blobs/", 2);
        if (source.Length != 2 || !source[1].EndsWith(".hl7", StringComparison.Ordinal)) return;

        var partners = JsonSerializer.Deserialize<Dictionary<string, string>>(
            Environment.GetEnvironmentVariable("EXCHANGE_BATCH_PARTNERS") ?? "{}")!;
        if (!partners.TryGetValue(source[0], out var facility)) return;
        using var eventData = JsonDocument.Parse(notification.Data.ToMemory());
        var data = eventData.RootElement;
        if (!data.TryGetProperty("api", out var api) || api.GetString() != "SftpCommit"
            || !data.TryGetProperty("eTag", out var tag) || tag.GetString() is not { Length: > 0 } etag) return;

        var storage = Storage();
        var input = storage.GetBlobContainerClient(source[0]).GetBlobClient(source[1]);
        var results = storage.GetBlobContainerClient("batch-results");
        // The Event Grid subject and ETag identify this upload even when it is delivered again.
        var id = Convert.ToHexString(SHA256.HashData(Utf8.GetBytes($"{notification.Subject}\n{etag}")));
        var ack = results.GetBlobClient($"{source[0]}/{id}.ack");
        if (await ack.ExistsAsync(cancellationToken)) return;

        try
        {
            var condition = new BlobRequestConditions { IfMatch = new ETag($"\"{etag.Trim('"')}\"") };
            var properties = await input.GetPropertiesAsync(condition, cancellationToken);
            if (properties.Value.ContentLength > MaxBytes)
            {
                // Preserve the original upload and write a quarantine marker without downloading an oversized file.
                await PutOnce(results.GetBlobClient($"{source[0]}/{id}.quarantine.json"),
                    BinaryData.FromObjectAsJson(new { container = source[0], blob = source[1], reason = "TooLarge" }),
                    cancellationToken);
                await PutOnce(ack, BinaryData.FromString("AR|TooLarge\r"), cancellationToken);
                return;
            }

            var download = await input.DownloadContentAsync(new BlobDownloadOptions { Conditions = condition }, cancellationToken);
            var content = download.Value.Content;
            IReadOnlyList<string> messages;
            try { messages = Hl7Batch.Parse(Utf8.GetString(content.ToMemory().Span)); }
            catch (DecoderFallbackException) { messages = []; }
            var intakes = messages.Select(Reports.Validate).ToArray();
            if (intakes.Length == 0 || intakes.Any(intake => intake.Code != "AA" || intake.Facility != facility))
            {
                var rejected = intakes.Length == 0 ? "AR|InvalidBatch\r" : string.Concat(intakes.Select(intake =>
                    intake.Facility != facility ? "AR|WrongSender\r"
                    : intake.Code == "AA" ? "AR|BatchRejected\r" : intake.Ack));
                await PutOnce(results.GetBlobClient($"{source[0]}/{id}.quarantine.hl7"), content, cancellationToken);
                await PutOnce(ack, BinaryData.FromString(rejected), cancellationToken);
                log.LogWarning("Partner batch rejected {Reason}", "Validation");
                return;
            }

            var acks = new StringBuilder();
            var conflict = false;
            for (var i = 0; i < messages.Count; i++)
            {
                var receipt = await store.ReceiveAsync(messages[i], intakes[i], cancellationToken);
                acks.Append(receipt.Ack);
                conflict |= receipt.Outcome == "Conflict";
            }
            if (conflict)
                await PutOnce(results.GetBlobClient($"{source[0]}/{id}.quarantine.hl7"), content, cancellationToken);
            await PutOnce(ack, BinaryData.FromString(acks.ToString()), cancellationToken);
        }
        catch (RequestFailedException error) when (error.Status is 404 or 412 &&
            error.ErrorCode is "BlobNotFound" or "ConditionNotMet")
        {
            log.LogWarning("Partner batch skipped {Reason}", "UploadChangedOrRemoved");
        }
    }

    private static BlobServiceClient Storage()
    {
        if (Environment.GetEnvironmentVariable("EXCHANGE_BATCH_STORAGE") is { Length: > 0 } emulator)
            return new BlobServiceClient(emulator);
        var endpoint = new Uri(Environment.GetEnvironmentVariable("EXCHANGE_BATCH_BLOB_URI")
            ?? throw new InvalidOperationException("Batch storage endpoint is required."));
        var clientId = Environment.GetEnvironmentVariable("EXCHANGE_IDENTITY_CLIENT_ID")
            ?? throw new InvalidOperationException("Batch storage identity is required.");
        return new BlobServiceClient(endpoint, new ManagedIdentityCredential(ManagedIdentityId.FromUserAssignedClientId(clientId)));
    }

    private static async Task PutOnce(BlobClient blob, BinaryData content, CancellationToken cancellationToken)
    {
        try { await blob.UploadAsync(content, overwrite: false, cancellationToken); }
        catch (RequestFailedException error) when (error.ErrorCode is "BlobAlreadyExists" or "ConditionNotMet") { }
    }
}
