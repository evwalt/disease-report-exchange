using System.Globalization;

namespace Exchange.Core;

public static class LegacyParser
{
    public static string Parse(string line)
    {
        if (line.Length != 36) return "Error|Width";
        var id = line[..10].Trim();
        var county = line[10..22].Trim();
        var rawDate = line[22..30];
        var code = line[30..].Trim();
        if (id.Length == 0 || county.Length == 0 || code.Length == 0 || line.Contains('|'))
            return "Error|Field";
        if (!DateTime.TryParseExact(rawDate, "yyyyMMdd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var parsed))
            return "Error|Date";
        return string.Join('|', "OK", id, county, parsed.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture), code);
    }
}
