namespace Exchange.Core;

public static class Hl7Batch
{
    public static IReadOnlyList<string> Parse(string raw)
    {
        var lines = raw.TrimStart('\uFEFF').Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries);
        var start = 0;
        var end = lines.Length;
        if (start < end && Segment(lines[start]) == "FHS")
        {
            if (Segment(lines[end - 1]) != "FTS") return [];
            start++;
            end--;
        }

        string? trailer = null;
        if (start < end && Segment(lines[start]) == "BHS")
        {
            if (Segment(lines[end - 1]) != "BTS") return [];
            trailer = lines[end - 1];
            start++;
            end--;
        }

        var messages = new List<string>();
        var messageStart = start;
        for (var i = start; i < end; i++)
        {
            switch (Segment(lines[i]))
            {
                case "FHS" or "BHS" or "BTS" or "FTS":
                    return [];
                case "MSH" when i > messageStart:
                    messages.Add(Join(messageStart, i));
                    messageStart = i;
                    break;
                case not "MSH" when i == start:
                    return [];
            }
            if (messages.Count >= 100) return [];
        }
        if (messageStart < end) messages.Add(Join(messageStart, end));
        if (trailer is { Length: > 4 })
        {
            var count = trailer[4..].Split(trailer[3], 2)[0];
            if (count.Length > 0 && (!int.TryParse(count, out var declared) || declared != messages.Count))
                return [];
        }
        return messages;

        string Join(int from, int to) => string.Join('\r', lines[from..to]) + '\r';
    }

    private static string Segment(string line) => line.Length >= 3 ? line[..3] : "";
}
