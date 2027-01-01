# Runs on the SQL Server VM through Azure Run Command, as SYSTEM. Inputs are container URLs and short-lived SAS tokens.
param(
    [Parameter(Mandatory)] [string] $BackupUrl,
    [Parameter(Mandatory)] [string] $BackupSas,
    [Parameter(Mandatory)] [string] $SourceUrl,
    [Parameter(Mandatory)] [string] $SourceSas
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Invoke-Sql {
    param([string[]] $Arguments)
    $output = & sqlcmd -C -E -b -W @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "sqlcmd failed: $($output -join "`n")" }
    $output
}

$role = (Invoke-Sql @('-h', '-1', '-Q', "SET NOCOUNT ON; SELECT IS_SRVROLEMEMBER('sysadmin')") | Select-Object -First 1).Trim()
if ($role -ne '1') { throw 'SYSTEM needs the sysadmin role for this drill.' }

$work = Join-Path $env:SystemRoot "Temp\exchange-drill-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $work | Out-Null
$credential = Join-Path $work 'credential.sql'
try {
    Invoke-WebRequest -UseBasicParsing -Uri "$SourceUrl/db.zip?$SourceSas" -OutFile "$work\db.zip"
    Expand-Archive "$work\db.zip" "$work\db"
    Invoke-Sql @('-Q', "SELECT CONVERT(varchar(60), SERVERPROPERTY('Edition')) AS Edition, CONVERT(varchar(30), SERVERPROPERTY('ProductVersion')) AS Version")

    Invoke-Sql @('-i', "$work\db\config\server.sql") | Out-Null
    Invoke-Sql @('-Q', "IF DB_ID('Exchange') IS NOT NULL DROP DATABASE Exchange;")
    Invoke-Sql @('-i', "$work\db\config\create.sql") | Out-Null
    foreach ($name in 'ExchangeUrlDrill', 'ExchangeFromUrl') {
        Invoke-Sql @('-Q', "IF DB_ID('$name') IS NOT NULL DROP DATABASE [$name];")
    }
    Get-ChildItem "$work\db\changes\*.sql" | Sort-Object Name | ForEach-Object {
        Invoke-Sql @('-d', 'Exchange', '-I', '-i', $_.FullName) | Out-Null
        Write-Output "Applied $($_.Name)"
    }

    "IF EXISTS (SELECT 1 FROM sys.credentials WHERE name = N'$BackupUrl') DROP CREDENTIAL [$BackupUrl];
CREATE CREDENTIAL [$BackupUrl] WITH IDENTITY = 'SHARED ACCESS SIGNATURE', SECRET = '$BackupSas';" | Set-Content $credential
    Invoke-Sql @('-i', $credential) | Out-Null
    Remove-Item $credential
    # sqlcmd reads scripting variables from the environment. Its -v option rejects an unquoted URL.
    $env:BackupUrl = $BackupUrl
    Invoke-Sql @('-I', '-i', "$work\db\drill\restore-url.sql")

    Set-Service SQLSERVERAGENT -StartupType Automatic
    Start-Service SQLSERVERAGENT
    # The service reports Running before Agent accepts job changes.
    for ($attempt = 1; ; $attempt++) {
        & sqlcmd -C -E -b -Q "EXEC msdb.dbo.sp_is_sqlagent_starting;" 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { break }
        if ($attempt -eq 30) { throw 'SQL Server Agent did not finish starting.' }
        Start-Sleep -Seconds 5
    }
    Invoke-Sql @('-I', '-i', "$work\db\config\agent.sql") | Out-Null
    Start-Sleep -Seconds 15
    foreach ($job in 'Exchange log backup', 'Exchange integrity check') {
        Invoke-Sql @('-Q', "EXEC msdb.dbo.sp_start_job @job_name = N'$job';") | Out-Null
        Start-Sleep -Seconds 10
    }
    $history = "SET NOCOUNT ON; SELECT j.name, h.run_status, h.run_duration FROM msdb.dbo.sysjobs j JOIN msdb.dbo.sysjobhistory h ON h.job_id = j.job_id WHERE h.step_id = 0 AND j.name LIKE 'Exchange %' ORDER BY h.instance_id;"
    Invoke-Sql @('-s', '|', '-Q', $history)
    $passed = (Invoke-Sql @('-h', '-1', '-Q', "SET NOCOUNT ON; SELECT COUNT(DISTINCT j.name) FROM msdb.dbo.sysjobs j JOIN msdb.dbo.sysjobhistory h ON h.job_id = j.job_id WHERE h.step_id = 0 AND h.run_status = 1 AND j.name IN ('Exchange nightly full', 'Exchange log backup', 'Exchange integrity check')") | Select-Object -First 1).Trim()
    if ($passed -ne '3') { throw "Expected three successful jobs, found $passed." }
    Write-Output 'RESTORE DRILL PASSED'
} finally {
    & sqlcmd -C -E -Q "IF EXISTS (SELECT 1 FROM sys.credentials WHERE name = N'$BackupUrl') DROP CREDENTIAL [$BackupUrl];" | Out-Null
    Remove-Item -Recurse -Force $work
}
