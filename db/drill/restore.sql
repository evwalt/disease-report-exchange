USE master;
GO
SET NOCOUNT ON;
DECLARE @Started datetime2(3) = SYSUTCDATETIME();
CREATE TABLE #DrillClock (Started datetime2(3) NOT NULL, RestoreStarted datetime2(3) NULL);
INSERT #DrillClock(Started) VALUES(@Started);
CREATE DATABASE ExchangeDrill
ON (NAME = ExchangeDrillData, FILENAME = '/var/opt/mssql/data/exchange-drill.mdf')
LOG ON (NAME = ExchangeDrillLog, FILENAME = '/var/opt/mssql/data/exchange-drill.ldf');
GO
ALTER DATABASE ExchangeDrill SET RECOVERY FULL;
GO
USE ExchangeDrill;
CREATE TABLE dbo.ReportFixture (Id int PRIMARY KEY, Label varchar(200) NOT NULL);
WITH d(n) AS (SELECT n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) v(n)),
numbers(n) AS (SELECT 1+a.n+10*b.n+100*c.n+1000*e.n+10000*f.n+100000*g.n FROM d a, d b, d c, d e, d f, d g)
INSERT dbo.ReportFixture SELECT n, CONCAT('Synthetic report ', n, REPLICATE('.', 160)) FROM numbers WHERE n BETWEEN 1 AND 400000;
BACKUP DATABASE ExchangeDrill TO DISK = '/var/opt/mssql/data/exchange-drill-full.bak' WITH INIT, CHECKSUM;
WITH d(n) AS (SELECT n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) v(n)),
numbers(n) AS (SELECT 1+a.n+10*b.n+100*c.n+1000*e.n+10000*f.n+100000*g.n FROM d a, d b, d c, d e, d f, d g)
INSERT dbo.ReportFixture SELECT n, CONCAT('Synthetic report ', n, REPLICATE('.', 160)) FROM numbers WHERE n BETWEEN 400001 AND 480000;
BACKUP DATABASE ExchangeDrill TO DISK = '/var/opt/mssql/data/exchange-drill-diff.bak' WITH INIT, DIFFERENTIAL, CHECKSUM;
WITH d(n) AS (SELECT n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) v(n)),
numbers(n) AS (SELECT 1+a.n+10*b.n+100*c.n+1000*e.n+10000*f.n+100000*g.n FROM d a, d b, d c, d e, d f, d g)
INSERT dbo.ReportFixture SELECT n, CONCAT('Synthetic report ', n, REPLICATE('.', 160)) FROM numbers WHERE n BETWEEN 480001 AND 500000;
SELECT COUNT_BIG(*) AS ExpectedRows,
    SUM(CONVERT(decimal(38,0), CONVERT(bigint, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(Id, ':', Label)), 1, 8)))) AS ExpectedHash
INTO #Expected FROM dbo.ReportFixture;
BEGIN TRANSACTION BadDelete WITH MARK 'Synthetic accidental delete';
DELETE FROM dbo.ReportFixture;
IF @@ROWCOUNT <> 500000 THROW 51101, 'Could not induce drill delete.', 1;
COMMIT TRANSACTION BadDelete;
BACKUP LOG ExchangeDrill TO DISK = '/var/opt/mssql/data/exchange-drill-log.trn' WITH INIT, CHECKSUM;
GO
USE master;
GO
UPDATE #DrillClock SET RestoreStarted = SYSUTCDATETIME();
RESTORE DATABASE ExchangeRecovered FROM DISK = '/var/opt/mssql/data/exchange-drill-full.bak'
WITH NORECOVERY, CHECKSUM, MOVE 'ExchangeDrillData' TO '/var/opt/mssql/data/exchange-recovered.mdf',
    MOVE 'ExchangeDrillLog' TO '/var/opt/mssql/data/exchange-recovered.ldf';
RESTORE DATABASE ExchangeRecovered FROM DISK = '/var/opt/mssql/data/exchange-drill-diff.bak'
WITH NORECOVERY, CHECKSUM;
RESTORE LOG ExchangeRecovered FROM DISK = '/var/opt/mssql/data/exchange-drill-log.trn'
WITH STOPBEFOREMARK = 'BadDelete', RECOVERY, CHECKSUM;
DECLARE @Rows bigint, @Hash decimal(38,0);
SELECT @Rows = COUNT_BIG(*),
    @Hash = SUM(CONVERT(decimal(38,0), CONVERT(bigint, SUBSTRING(HASHBYTES('SHA2_256', CONCAT(Id, ':', Label)), 1, 8))))
FROM ExchangeRecovered.dbo.ReportFixture;
IF NOT EXISTS (SELECT 1 FROM #Expected WHERE ExpectedRows = @Rows AND ExpectedHash = @Hash)
    THROW 51102, 'Point-in-time restore did not match the rows and checksum.', 1;
IF EXISTS (SELECT 1 FROM ExchangeDrill.dbo.ReportFixture)
    THROW 51103, 'Source database should contain the committed delete.', 1;
DBCC CHECKDB (ExchangeRecovered) WITH NO_INFOMSGS, ALL_ERRORMSGS;
SELECT @Rows AS RestoredRows, @Hash AS RestoredChecksum,
    DATEDIFF_BIG(millisecond, RestoreStarted, SYSUTCDATETIME()) AS RestoreElapsedMs,
    DATEDIFF_BIG(millisecond, Started, SYSUTCDATETIME()) AS DrillElapsedMs FROM #DrillClock;
