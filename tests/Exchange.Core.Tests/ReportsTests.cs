using System.Xml.Linq;
using Exchange.Core;
using Xunit;

namespace Exchange.Core.Tests;

public class ReportsTests
{
    private const string Header = @"MSH|^~\&|FAKE-LAB|SYNTHETIC-FACILITY|APP|FAC|20261230140000||ORU^R01^ORU_R01|TEST_001|P|2.5.1";
    private const string Patient = "PID|1||FAKE-PATIENT^^^FAKE-LAB^MR~FAKE-ALIAS||DEMO-NOBODY^EXAMPLE-ONLY||||||^^Berkeley^CA^^^^^Alameda";
    private static readonly string Order = "OBR|1|||DEMO-DISEASE" + new string('|', 18) + "20261230135900";
    private const string Observation = @"OBX|1|ST|DEMO-DISEASE||a\F\b~c\R\d~\X456C\||||||F|||20261230135500.04-0800";

    [Fact]
    public void ParsesAlternativeDelimitersEscapesRepetitionsAndMixedLineEnds()
    {
        var original = string.Join("\r\n", Header, Patient, Order, Observation) + "\r" + Observation + "\n";
        var input = string.Concat(original.Select(c => c switch
        {
            '|' => '!', '^' => '%', '~' => '+', '\\' => '?', '&' => '@', _ => c
        }));
        var intake = Reports.Validate(input);
        Assert.Equal("AA", intake.Code);
        Assert.Empty(intake.Issues);
        var report = Assert.IsType<Report>(intake.Report);
        Assert.Equal("Berkeley", report.Jurisdiction);
        Assert.Equal(["FAKE-PATIENT", "FAKE-ALIAS"], report.PatientIds);
        var order = Assert.Single(report.Orders);
        Assert.Equal(2, order.Observations.Length);
        Assert.Equal(["a!b", "c+d", "El"], order.Observations[0].Values);
        Assert.Contains("MSA!AA!TEST_001", intake.Ack);
        Assert.Equal("Berkeley", XElement.Parse(report.ToXml()).Element("Jurisdiction")?.Value);
        Assert.Contains("DEMO-DISEASE", report.ToJson());
    }

    [Fact]
    public void CollectsErrorsEvenWhenMessageIsRejected()
    {
        var intake = Reports.Validate(Header.Replace("2.5.1", "2.3") + "\rOBR||||\rOBX||||");
        Assert.Equal("AR", intake.Code);
        Assert.Contains(intake.Issues, error => error is { Code: "203", Location: "MSH[1]-12" });
        Assert.Contains(intake.Issues, error => error.Location == "PID");
        foreach (var field in new[] { "OBR[2]-4", "OBX[3]-3", "OBX[3]-5", "OBX[3]-11", "OBX[3]-14" })
            Assert.Contains(intake.Issues, error => error.Location == field);
        Assert.Equal(intake.Issues.Count, intake.Ack.Split('\r').Count(line => line.StartsWith("ERR|")));
        Assert.Null(intake.Report);
    }

    [Theory]
    [InlineData("Long Beach", "Los Angeles", "CA", "Long Beach")]
    [InlineData("Pasadena", "Los Angeles", "CA", "Pasadena")]
    [InlineData("Pasadena", "Harris", "TX", null)]
    [InlineData("Berkeley", "Unknown", "CA", null)]
    [InlineData("Anaheim", "orange county", "CA", "Orange")]
    public void RoutesUsingResidence(string city, string county, string state, string? expected) =>
        Assert.Equal(expected, Jurisdictions.Route(city, state, county));

    [Fact]
    public void IdentifiesControlIdForStorageDuplicateAndConflictChecks()
    {
        string Message(string result) => string.Join('\r', Header, Patient, Order, Observation.Replace("a\\F\\b", result));
        var first = Reports.Validate(Message("FIRST"));
        var same = Reports.Validate(Message("FIRST"));
        var changed = Reports.Validate(Message("CHANGED"));
        Assert.Equal((first.Facility, first.ControlId), (same.Facility, same.ControlId));
        Assert.Equal((first.Facility, first.ControlId), (changed.Facility, changed.ControlId));
        Assert.NotEqual(first.Report!.ToJson(), changed.Report!.ToJson());
        Assert.Contains("MSA|AE|TEST_001", changed.ConflictAck);
        Assert.Contains("205", changed.ConflictAck);
    }

    [Fact]
    public void UsesOrderTimestampWhenObservationTimestampIsAbsentAndErrorsOnInvalidProvidedDates()
    {
        var withoutDate = Observation.Split("|||2026")[0];
        var valid = Reports.Validate(string.Join('\n', Header, Patient, Order, withoutDate));
        Assert.Equal("20261230135900", Assert.Single(Assert.Single(valid.Report!.Orders).Observations).ObservedAt);
        var bad = Reports.Validate(string.Join('\n', Header, Patient, Order.Replace("1230", "0230"),
            Observation.Replace("-0800", "-1460")));
        Assert.Contains(bad.Issues, issue => issue.Location == "OBR[3]-22");
        Assert.Contains(bad.Issues, issue => issue.Location == "OBX[4]-14");
    }

    [Fact]
    public void RejectsUnserializableControlCharactersInObservationValues()
    {
        var intake = Reports.Validate(string.Join('\r', Header, Patient, Order,
            Observation.Replace("c\\R\\d", "invalid\0value")));
        Assert.Equal("AE", intake.Code);
        Assert.Contains(intake.Issues, issue => issue.Location == "OBX[4]-5" && issue.Code == "102");
    }

    [Fact]
    public void ProtectsAFormattingEscapeContainingTheFieldDelimiter()
    {
        var message = string.Join('\r', Header, Patient, Order, Observation).Replace('|', '.');
        message = message.Replace(@"a\F\b", @"before\.br\after").Replace("2.5.1", @"2\F\5\F\1")
            .Replace(".04-0800", "-0800");
        var intake = Reports.Validate(message);
        var report = Assert.IsType<Report>(intake.Report);
        Assert.Equal("before\nafter", Assert.Single(Assert.Single(report.Orders).Observations).Values[0]);
    }

    [Theory]
    [InlineData("DEMO-00001Alameda     20240229ABC123", "OK|DEMO-00001|Alameda|2024-02-29|ABC123")]
    [InlineData("DEMO-00002Los Angeles 20230229ABC123", "Error|Date")]
    [InlineData("DEMO-00003            20231130ABC123", "Error|Field")]
    [InlineData("DEMO-00004Yolo        20231130X     ", "OK|DEMO-00004|Yolo|2023-11-30|X")]
    [InlineData("too short", "Error|Width")]
    public void LegacyPortMatchesVisualBasic(string line, string expected)
    {
        Assert.Equal(expected, LegacyParser.Parse(line));
        Assert.Equal(expected, Legacy.FlatFile.Parser.Parse(line));
    }
}
