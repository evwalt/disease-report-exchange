using System.Globalization;
using System.Text.Json;
using System.Xml.Linq;

namespace Exchange.Core;

public sealed record Observation(string Code, string[] Values, string Status, string ObservedAt);
public sealed record Order(string Code, string? ReportedAt, Observation[] Observations);
public sealed record Report(string Facility, string ControlId, string[] PatientIds, string City, string State,
    string County, string? Jurisdiction, Order[] Orders)
{
    public string ToJson() => JsonSerializer.Serialize(this);

    public string ToXml() => new XElement("Report",
        new XElement("Facility", Facility), new XElement("ControlId", ControlId),
        new XElement("PatientIds", PatientIds.Select(id => new XElement("Id", id))),
        new XElement("City", City), new XElement("State", State), new XElement("County", County),
        new XElement("Jurisdiction", Jurisdiction),
        new XElement("Orders", Orders.Select(order => new XElement("Order",
            new XElement("Code", order.Code), new XElement("ReportedAt", order.ReportedAt),
            order.Observations.Select(observation => new XElement("Observation",
                new XElement("Code", observation.Code),
                observation.Values.Select(value => new XElement("Value", value)),
                new XElement("Status", observation.Status), new XElement("ObservedAt", observation.ObservedAt)))))))
        .ToString(SaveOptions.DisableFormatting);
}

public sealed record Intake(string? Facility, string? ControlId, string Code, string Ack,
    string? Reason, Report? Report, IReadOnlyList<Issue> Issues, string ConflictAck);

public static class Reports
{
    public static Intake Validate(string raw)
    {
        var message = new Hl7Message(raw);
        var issues = message.Issues;
        var msh = Only("MSH");
        var pid = Only("PID");
        if (msh is not null && msh.Position != 1)
            issues.Add(new(msh.At(1), "100", "MSH must be first."));

        var facility = msh is null ? null : Required(msh, 4);
        var controlId = msh is null ? null : Required(msh, 10);
        ValidateKey(msh, 4, ref facility);
        ValidateKey(msh, 10, ref controlId);
        var rejected = false;
        if (msh is not null)
        {
            if (Required(msh, 9) is not null &&
                (message.Atom(msh, 9) != "ORU" || message.Atom(msh, 9, 2) != "R01"))
            {
                issues.Add(new(msh.At(9), "200", "Only ORU R01 is supported."));
                rejected = true;
            }
            var version = Required(msh, 12);
            if (version is not null && version != "2.5.1")
            {
                issues.Add(new(msh.At(12), "203", "Only version 2.5.1 is supported."));
                rejected = true;
            }
        }

        var patientIds = pid is null ? [] : message.Repetitions(pid, 3, firstComponent: true)
            .Where(id => !string.IsNullOrWhiteSpace(id)).ToArray();
        if (pid is not null && patientIds.Length == 0) Missing(pid, 3);
        var city = pid is null ? "" : message.Atom(pid, 11, 3);
        var state = pid is null ? "" : message.Atom(pid, 11, 4);
        var county = pid is null ? "" : message.Atom(pid, 11, 9);
        if (pid is not null && string.IsNullOrWhiteSpace(county)) Missing(pid, 11);

        var orders = new List<Order>();
        var observations = new List<Observation>();
        Segment? obr = null;
        string orderCode = "";
        string? reportedAt = null;
        foreach (var segment in message.Segments)
        {
            if (segment.Name == "OBR")
            {
                FinishOrder();
                if (pid is not null && segment.Position < pid.Position)
                    issues.Add(new(segment.At(1), "100", "OBR must follow PID."));
                obr = segment;
                orderCode = Required(segment, 4, 200) ?? "";
                reportedAt = Date(segment, 22, required: false);
            }
            if (segment.Name != "OBX") continue;
            if (obr is null) issues.Add(new(segment.At(1), "100", "OBX requires a preceding OBR."));
            var code = Required(segment, 3, 200) ?? "";
            var values = message.Repetitions(segment, 5);
            if (values.All(string.IsNullOrWhiteSpace)) Missing(segment, 5);
            var status = Required(segment, 11, 32) ?? "";
            var observedAt = Date(segment, 14, required: reportedAt is null) ?? reportedAt ?? "";
            observations.Add(new(code, values, status, observedAt));
        }
        FinishOrder();
        if (orders.Count == 0) issues.Add(new("OBR", "100", "Required segment is missing."));

        var ackCode = rejected ? "AR" : issues.Count > 0 ? "AE" : "AA";
        var jurisdiction = Jurisdictions.Route(city, state, county);
        var report = ackCode == "AA"
            ? new Report(facility!, controlId!, patientIds, city, state, county, jurisdiction, orders.ToArray())
            : null;
        var reason = ackCode == "AA" ? jurisdiction is null ? "UnknownJurisdiction" : null
            : rejected ? "UnsupportedMessage" : "ValidationError";
        return new(facility, controlId, ackCode, Ack(ackCode, issues), reason, report, issues,
            Ack("AE", [new("MSH-10", "205", "Control ID already exists with different content.")]));

        Segment? Only(string name)
        {
            var matches = message.Segments.Where(s => s.Name == name).ToArray();
            if (matches.Length != 1) issues.Add(new(name, "100", "Expected one segment."));
            return matches.FirstOrDefault();
        }

        string? Required(Segment segment, int field, int maxLength = int.MaxValue)
        {
            var value = message.Atom(segment, field);
            if (string.IsNullOrWhiteSpace(value) || value == "\"\"")
            {
                Missing(segment, field);
                return null;
            }
            if (value.Length > maxLength)
                issues.Add(new(segment.At(field), "102", "Field exceeds the permitted length."));
            return value;
        }

        void Missing(Segment segment, int field) => issues.Add(new(segment.At(field), "101", "Required field is empty."));

        void ValidateKey(Segment? segment, int field, ref string? value)
        {
            if (value is null || value.Length <= 150 && value == value.Trim() && value.All(c => !char.IsControl(c))) return;
            issues.Add(new(segment!.At(field), "102", "Identifier exceeds limits, has surrounding whitespace, or contains a control character."));
            value = null;
        }

        string? Date(Segment segment, int field, bool required)
        {
            var value = required ? Required(segment, field) : message.Atom(segment, field);
            if (string.IsNullOrEmpty(value)) return null;
            if (Hl7Timestamp.Valid(value)) return value;
            issues.Add(new(segment.At(field), "102", "Invalid HL7 timestamp."));
            return null;
        }

        void FinishOrder()
        {
            if (obr is null) return;
            if (observations.Count == 0) issues.Add(new(obr.At(1), "100", "OBR requires an OBX."));
            orders.Add(new(orderCode, reportedAt, observations.ToArray()));
            observations.Clear();
        }

        string Ack(string code, IEnumerable<Issue> errors)
        {
            var d = message.Field;
            var c = message.Component;
            var timestamp = DateTime.UtcNow.ToString("yyyyMMddHHmmss", CultureInfo.InvariantCulture);
            var header = $"MSH{d}{message.Encoding}{d}EXCHANGE{d}EXCHANGE{d}{message.Encode(msh is null ? "" : message.Atom(msh, 3))}{d}{message.Encode(facility ?? "")}{d}{timestamp}{d}{d}ACK{c}R01{c}ACK{d}{Guid.NewGuid():N}{d}P{d}2.5.1";
            var lines = new List<string> { header, $"MSA{d}{code}{d}{message.Encode(controlId ?? "")}" };
            lines.AddRange(errors.Select(error =>
            {
                var match = System.Text.RegularExpressions.Regex.Match(error.Location, @"^([A-Z0-9]+)(?:\[(\d+)\])?(?:-(\d+))?$");
                var location = match.Success ? string.Join(c, match.Groups[1].Value, match.Groups[2].Value, match.Groups[3].Value) : "";
                return $"ERR{d}{d}{location}{d}{error.Code}{c}{message.Encode(error.Description)}{c}HL70357{d}E";
            }));
            return string.Join('\r', lines) + '\r';
        }
    }
}

internal static class Hl7Timestamp
{
    private static readonly string[] Formats = ["yyyyMMdd", "yyyyMMddHH", "yyyyMMddHHmm", "yyyyMMddHHmmss"];

    public static bool Valid(string value)
    {
        var zone = value.IndexOfAny(['+', '-']);
        if (zone >= 0)
        {
            var offset = value[(zone + 1)..];
            if (offset.Length != 4 || !offset.All(char.IsAsciiDigit) ||
                int.Parse(offset[..2], CultureInfo.InvariantCulture) > 14 ||
                int.Parse(offset[2..], CultureInfo.InvariantCulture) >= 60 ||
                offset.StartsWith("14", StringComparison.Ordinal) && offset[2..] != "00")
                return false;
            value = value[..zone];
        }
        var fraction = value.IndexOf('.');
        if (fraction >= 0)
        {
            if (fraction != 14 || value.Length is < 16 or > 19 || !value[(fraction + 1)..].All(char.IsAsciiDigit))
                return false;
            value = value[..fraction];
        }
        return DateTime.TryParseExact(value, Formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out _);
    }
}
