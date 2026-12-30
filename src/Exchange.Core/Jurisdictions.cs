namespace Exchange.Core;

public static class Jurisdictions
{
    private static readonly Dictionary<string, (string County, string Jurisdiction)> Cities = new(StringComparer.OrdinalIgnoreCase)
    {
        ["Berkeley"] = ("Alameda", "Berkeley"),
        ["Long Beach"] = ("Los Angeles", "Long Beach"),
        ["Pasadena"] = ("Los Angeles", "Pasadena")
    };

    private static readonly string[] Counties = ("Alameda|Alpine|Amador|Butte|Calaveras|Colusa|Contra Costa|Del Norte|" +
        "El Dorado|Fresno|Glenn|Humboldt|Imperial|Inyo|Kern|Kings|Lake|Lassen|Los Angeles|Madera|Marin|" +
        "Mariposa|Mendocino|Merced|Modoc|Mono|Monterey|Napa|Nevada|Orange|Placer|Plumas|Riverside|" +
        "Sacramento|San Benito|San Bernardino|San Diego|San Francisco|San Joaquin|San Luis Obispo|" +
        "San Mateo|Santa Barbara|Santa Clara|Santa Cruz|Shasta|Sierra|Siskiyou|Solano|Sonoma|Stanislaus|" +
        "Sutter|Tehama|Trinity|Tulare|Tuolumne|Ventura|Yolo|Yuba").Split('|');

    public static IReadOnlyList<string> All { get; } = Array.AsReadOnly([.. Counties, .. Cities.Values.Select(city => city.Jurisdiction)]);

    public static string? Route(string city, string state, string county)
    {
        if (!string.IsNullOrWhiteSpace(state) &&
            !state.Trim().Equals("CA", StringComparison.OrdinalIgnoreCase) &&
            !state.Trim().Equals("California", StringComparison.OrdinalIgnoreCase)) return null;
        county = county.Trim();
        if (county.EndsWith(" County", StringComparison.OrdinalIgnoreCase)) county = county[..^7];
        if (Cities.TryGetValue(city.Trim(), out var local) && local.County.Equals(county, StringComparison.OrdinalIgnoreCase))
            return local.Jurisdiction;
        return Counties.FirstOrDefault(name => name.Equals(county, StringComparison.OrdinalIgnoreCase));
    }
}
