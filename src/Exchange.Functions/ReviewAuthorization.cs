using System.Net.Http.Headers;
using Microsoft.IdentityModel.JsonWebTokens;
using Microsoft.IdentityModel.Protocols;
using Microsoft.IdentityModel.Protocols.OpenIdConnect;
using Microsoft.IdentityModel.Tokens;

namespace Exchange.Functions;

internal sealed class ReviewAuthorization(Guid tenant, Guid audience, Guid workflow)
{
    private readonly JsonWebTokenHandler handler = new() { MapInboundClaims = false };
    private readonly TokenValidationParameters parameters = CreateParameters(tenant, audience);

    public static ReviewAuthorization? FromEnvironment()
    {
        return Guid.TryParse(Environment.GetEnvironmentVariable("EXCHANGE_REVIEW_TENANT_ID"), out var tenant)
            && Guid.TryParse(Environment.GetEnvironmentVariable("EXCHANGE_REVIEW_APP_ID"), out var audience)
            && Guid.TryParse(Environment.GetEnvironmentVariable("EXCHANGE_REVIEW_PRINCIPAL_ID"), out var workflow)
            ? new(tenant, audience, workflow) : null;
    }

    public async Task<bool> AllowsAsync(IEnumerable<string> values)
    {
        var headers = values.ToArray();
        if (headers.Length != 1 || !AuthenticationHeaderValue.TryParse(headers[0], out var header)
            || !header.Scheme.Equals("Bearer", StringComparison.OrdinalIgnoreCase)
            || header.Parameter is not { Length: > 0 and <= 16384 } token)
            return false;

        var result = await handler.ValidateTokenAsync(token, parameters);
        return result.IsValid
            && !result.ClaimsIdentity.HasClaim(claim => claim.Type == "scp")
            && Guid.TryParse(result.ClaimsIdentity.FindFirst("oid")?.Value, out var caller)
            && caller == workflow;
    }

    private static TokenValidationParameters CreateParameters(Guid tenant, Guid audience)
    {
        var issuer = $"https://login.microsoftonline.com/{tenant:D}/v2.0";
        return new()
        {
            ConfigurationManager = new ConfigurationManager<OpenIdConnectConfiguration>(
                $"{issuer}/.well-known/openid-configuration", new OpenIdConnectConfigurationRetriever()),
            ValidIssuer = issuer,
            ValidAudience = audience.ToString("D"),
            ValidAlgorithms = [SecurityAlgorithms.RsaSha256],
            RequireSignedTokens = true,
            ValidateIssuerSigningKey = true,
            ValidateIssuer = true,
            ValidateAudience = true,
            IgnoreTrailingSlashWhenValidatingAudience = false,
            RequireExpirationTime = true,
            ValidateLifetime = true,
            ClockSkew = TimeSpan.FromMinutes(1)
        };
    }
}
