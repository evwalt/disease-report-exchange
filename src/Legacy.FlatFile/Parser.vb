Imports System.Globalization

Public Module Parser
    Public Function Parse(line As String) As String
        If line.Length <> 36 Then Return "Error|Width"
        Dim id = line.Substring(0, 10).Trim()
        Dim county = line.Substring(10, 12).Trim()
        Dim rawDate = line.Substring(22, 8)
        Dim code = line.Substring(30, 6).Trim()
        If id.Length = 0 OrElse county.Length = 0 OrElse code.Length = 0 OrElse line.Contains("|"c) Then
            Return "Error|Field"
        End If
        Dim parsed As DateTime
        If Not DateTime.TryParseExact(rawDate, "yyyyMMdd", CultureInfo.InvariantCulture, DateTimeStyles.None, parsed) Then
            Return "Error|Date"
        End If
        Return String.Join("|", "OK", id, county, parsed.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture), code)
    End Function
End Module
