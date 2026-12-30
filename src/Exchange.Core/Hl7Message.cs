using System.Text;
using System.Xml;

namespace Exchange.Core;

public sealed record Issue(string Location, string Code, string Description);

internal sealed class Hl7Message
{
    public char Field { get; }
    public char Component { get; }
    public char Repeat { get; }
    public char Escape { get; }
    public char Subcomponent { get; }
    public string Encoding => new([Component, Repeat, Escape, Subcomponent]);
    public List<Segment> Segments { get; } = [];
    public List<Issue> Issues { get; } = [];

    public Hl7Message(string raw)
    {
        var lines = raw.TrimStart('\uFEFF').Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries);
        var header = lines.FirstOrDefault() ?? "";
        var valid = header.Length >= 9 && header.StartsWith("MSH", StringComparison.Ordinal)
            && header[8] == header[3] && header[3..8].Distinct().Count() == 5
            && header[3..8].All(c => c is >= '!' and <= '~' && !char.IsAsciiLetterOrDigit(c));
        var delimiters = valid ? header[3..8] : "|^~\\&";
        (Field, Component, Repeat, Escape, Subcomponent) =
            (delimiters[0], delimiters[1], delimiters[2], delimiters[3], delimiters[4]);
        if (!valid)
            Issues.Add(new("MSH-1", "102", "Expected an MSH header with five distinct delimiters."));
        for (var i = 0; i < lines.Length; i++)
        {
            var line = lines[i];
            var name = line.Length >= 3 ? line[..3] : "";
            if (name.Length != 3 || !name.All(char.IsAsciiLetterOrDigit) || line.Length > 3 && line[3] != Field)
            {
                Issues.Add(new($"SEG[{i + 1}]", "102", "Invalid segment identifier."));
                continue;
            }
            var fields = name == "MSH" && line.Length >= 9 && line[8] == Field
                ? new[] { Field.ToString(), line[4..8] }.Concat(Split(line[9..], Field)).ToArray()
                : line.Length > 3 ? Split(line[4..], Field) : [];
            Segments.Add(new(name, i + 1, fields));
        }
        foreach (var segment in Segments)
        for (var i = segment.Name == "MSH" ? 3 : 1; i <= segment.Fields.Length; i++)
        {
            var decoded = Decode(segment[i], segment.At(i));
            if (!ValidXmlText(decoded))
                Issues.Add(new(segment.At(i), "102", "Unsupported character in field."));
        }
    }

    public string Atom(Segment segment, int field, int component = 1)
    {
        var parts = Split(Split(segment[field], Repeat)[0], Component);
        return parts.Length >= component ? Decode(Split(parts[component - 1], Subcomponent)[0]) : "";
    }

    public string[] Repetitions(Segment segment, int field, bool firstComponent = false) =>
        Split(segment[field], Repeat)
            .Select(value => Decode(firstComponent ? Split(Split(value, Component)[0], Subcomponent)[0] : value))
            .ToArray();

    private string[] Split(string input, char delimiter)
    {
        var parts = new List<string>();
        var start = 0;
        for (var i = 0; i < input.Length; i++)
        {
            if (input[i] == Escape)
            {
                var end = input.IndexOf(Escape, i + 1);
                if (end >= 0)
                {
                    i = end;
                    continue;
                }
            }
            if (input[i] != delimiter) continue;
            parts.Add(input[start..i]);
            start = i + 1;
        }
        parts.Add(input[start..]);
        return parts.ToArray();
    }

    private static bool ValidXmlText(string input)
    {
        try { XmlConvert.VerifyXmlChars(input); return true; }
        catch (XmlException) { return false; }
    }

    private string Decode(string input, string? location = null)
    {
        if (!input.Contains(Escape)) return input;
        var output = new StringBuilder();
        for (var i = 0; i < input.Length; i++)
        {
            if (input[i] != Escape)
            {
                output.Append(input[i]);
                continue;
            }
            var end = input.IndexOf(Escape, i + 1);
            if (end < 0)
            {
                if (location is not null) Issues.Add(new(location, "102", "Unclosed escape sequence."));
                output.Append(input.AsSpan(i));
                break;
            }
            var token = input[(i + 1)..end];
            string? decoded = token switch
            {
                "F" => Field.ToString(), "S" => Component.ToString(), "R" => Repeat.ToString(),
                "E" => Escape.ToString(), "T" => Subcomponent.ToString(),
                "H" or "N" => "", ".br" => "\n", _ => null
            };
            if (decoded is null && token.StartsWith('X') && token.Length > 1 && token.Length % 2 == 1)
            {
                try
                {
                    var value = new UTF8Encoding(false, true).GetString(Convert.FromHexString(token[1..]));
                    decoded = value.Any(c => char.IsControl(c) && c is not ('\t' or '\n' or '\r')) ? null : value;
                }
                catch (Exception ex) when (ex is FormatException or DecoderFallbackException) { }
            }
            if (decoded is null && location is not null)
                Issues.Add(new(location, "102", "Unsupported or malformed escape sequence."));
            output.Append(decoded ?? input[i..(end + 1)]);
            i = end;
        }
        return output.ToString();
    }

    public string Encode(string input)
    {
        var output = new StringBuilder();
        foreach (var c in input)
        {
            var token = c == Field ? "F" : c == Component ? "S" : c == Repeat ? "R"
                : c == Escape ? "E" : c == Subcomponent ? "T"
                : c == '\r' ? "X0D" : c == '\n' ? "X0A" : null;
            if (token is null) output.Append(c);
            else output.Append(Escape).Append(token).Append(Escape);
        }
        return output.ToString();
    }
}

internal sealed record Segment(string Name, int Position, string[] Fields)
{
    public string this[int field] => field <= Fields.Length ? Fields[field - 1] : "";
    public string At(int field) => $"{Name}[{Position}]-{field}";
}
