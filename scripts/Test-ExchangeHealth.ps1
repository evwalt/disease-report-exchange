param(
    [string]$BaseUrl = 'http://127.0.0.1:7071/api',
    [int]$MaxBacklog = 20,
    [int]$MaxBackupAgeMinutes = 1500,
    [int]$MaxLogBackupAgeMinutes = 30,
    [double]$MaxDiskPercent = 95,
    [double]$MaxLogPercent = 90
)

$ErrorActionPreference = 'Stop'
$problems = [System.Collections.Generic.List[string]]::new()
$endpoints = @{}
foreach ($name in 'live', 'ready') {
    try {
        $result = Invoke-WebRequest -Uri "$BaseUrl/health/$name" -TimeoutSec 15 -SkipHttpErrorCheck
        $endpoints[$name] = [int]$result.StatusCode
        if ($result.StatusCode -ne 200) { $problems.Add("$name endpoint returned $($result.StatusCode)") }
    } catch {
        $endpoints[$name] = $null
        $problems.Add("$name endpoint unreachable")
    }
}

$sql = $null
try {
    $root = Split-Path -Parent $PSScriptRoot
    $query = Get-Content (Join-Path $root 'db/config/health.sql') -Raw
    $output = $query | & bash (Join-Path $PSScriptRoot 'sqlcmd.sh') -d Exchange -y 0
    if ($LASTEXITCODE -ne 0) { throw 'sqlcmd failed' }
    $json = $output | Where-Object { $_.TrimStart().StartsWith('{') } | Select-Object -Last 1
    if (-not $json) { throw 'SQL health query returned no JSON' }
    $sql = $json | ConvertFrom-Json
    if ($null -eq $sql.backlog -or $sql.backlog -gt $MaxBacklog) { $problems.Add('Dead-letter backlog is above threshold or unknown') }
    if ($null -eq $sql.fullBackupAgeMinutes -or $sql.fullBackupAgeMinutes -gt $MaxBackupAgeMinutes) { $problems.Add('Full backup is stale or missing') }
    if ($null -eq $sql.logBackupAgeMinutes -or $sql.logBackupAgeMinutes -gt $MaxLogBackupAgeMinutes) { $problems.Add('Log backup is stale or missing') }
    if ($null -eq $sql.failedJobs -or $sql.failedJobs -gt 0) { $problems.Add('SQL Agent failures detected or history unavailable') }
    if ($null -eq $sql.diskUsedPercent -or $sql.diskUsedPercent -gt $MaxDiskPercent) { $problems.Add('Disk use is above threshold or unknown') }
    if ($null -eq $sql.logUsedPercent -or $sql.logUsedPercent -gt $MaxLogPercent) { $problems.Add('Log use is above threshold or unknown') }
} catch {
    $problems.Add("SQL health query failed ($($_.Exception.GetType().Name))")
}

@{ healthy = $problems.Count -eq 0; endpoints = $endpoints; sql = $sql; problems = $problems } |
    ConvertTo-Json -Depth 5 -Compress
if ($problems.Count -gt 0) { exit 1 }
