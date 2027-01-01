-- Restore drill through Azure Blob Storage. Run with sqlcmd -b and a container URL in $(BackupUrl).
-- Create the shared access credential for that URL first. See docs/managed-instance.md.
USE master;
GO
SET NOCOUNT ON;
IF DB_ID(N'ExchangeUrlDrill') IS NOT NULL OR DB_ID(N'ExchangeFromUrl') IS NOT NULL
    THROW 51120, 'Drop the previous drill databases first.', 1;
CREATE DATABASE ExchangeUrlDrill;
GO
ALTER DATABASE ExchangeUrlDrill SET RECOVERY FULL;
GO
USE ExchangeUrlDrill;
CREATE TABLE dbo.ReportFixture (Id int PRIMARY KEY, Label varchar(200) NOT NULL);
WITH d(n) AS (SELECT n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) v(n)),
numbers(n) AS (SELECT 1+a.n+10*b.n+100*c.n+1000*e.n+10000*f.n+100000*g.n FROM d a, d b, d c, d e, d f, d g)
INSERT dbo.ReportFixture SELECT n, CONCAT('Synthetic report ', n, REPLICATE('.', 160)) FROM numbers WHERE n <= 500000;
GO
USE master;
GO
SET NOCOUNT ON;
DECLARE @Started datetime2(3) = SYSUTCDATETIME(), @Restoring datetime2(3), @Restored datetime2(3);
DECLARE @Data nvarchar(260) = CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath')) + N'ExchangeFromUrl.mdf';
DECLARE @Log nvarchar(260) = CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultLogPath')) + N'ExchangeFromUrl.ldf';
BACKUP DATABASE ExchangeUrlDrill TO URL = N'$(BackupUrl)/exchange-drill.bak' WITH FORMAT, CHECKSUM, COMPRESSION;
RESTORE VERIFYONLY FROM URL = N'$(BackupUrl)/exchange-drill.bak' WITH CHECKSUM;
SET @Restoring = SYSUTCDATETIME();
RESTORE DATABASE ExchangeFromUrl FROM URL = N'$(BackupUrl)/exchange-drill.bak'
WITH CHECKSUM, MOVE N'ExchangeUrlDrill' TO @Data, MOVE N'ExchangeUrlDrill_log' TO @Log;
SET @Restored = SYSUTCDATETIME();
DECLARE @Expected bigint, @ExpectedHash decimal(38,0), @Rows bigint, @Hash decimal(38,0);
SELECT @Expected = COUNT_BIG(*),
    @ExpectedHash = SUM(CONVERT(decimal(38,0), CONVERT(bigint, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(Id, ':', Label)), 1, 8))))
FROM ExchangeUrlDrill.dbo.ReportFixture;
SELECT @Rows = COUNT_BIG(*),
    @Hash = SUM(CONVERT(decimal(38,0), CONVERT(bigint, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(Id, ':', Label)), 1, 8))))
FROM ExchangeFromUrl.dbo.ReportFixture;
IF @Rows <> 500000 OR @Rows <> @Expected OR @Hash <> @ExpectedHash
    THROW 51121, 'The restored rows did not match the source.', 1;
DBCC CHECKDB (ExchangeFromUrl) WITH NO_INFOMSGS, ALL_ERRORMSGS;
SELECT @Rows AS RestoredRows, DATEDIFF_BIG(millisecond, @Started, @Restoring) AS BackupAndVerifyMs,
    DATEDIFF_BIG(millisecond, @Restoring, @Restored) AS RestoreMs;
