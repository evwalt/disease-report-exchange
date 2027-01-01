# Lets Azure Run Command administer SQL Server on a disposable VM.
# Single-user startup grants local administrators temporary sysadmin access.
# https://learn.microsoft.com/sql/database-engine/configure-windows/connect-to-sql-server-when-system-administrators-are-locked-out
$ErrorActionPreference = 'Stop'
Stop-Service SQLSERVERAGENT -Force
Stop-Service MSSQLSERVER -Force
try {
    & net start MSSQLSERVER /mSQLCMD | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'SQL Server did not start in single-user mode.' }
    Start-Sleep -Seconds 5
    $output = & sqlcmd -C -E -b -Q "IF SUSER_ID(N'NT AUTHORITY\SYSTEM') IS NULL CREATE LOGIN [NT AUTHORITY\SYSTEM] FROM WINDOWS; ALTER SERVER ROLE sysadmin ADD MEMBER [NT AUTHORITY\SYSTEM];" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Grant failed: $($output -join "`n")" }
} finally {
    Stop-Service MSSQLSERVER -Force
    Start-Service MSSQLSERVER
}
Write-Output 'SYSTEM can administer this instance.'
