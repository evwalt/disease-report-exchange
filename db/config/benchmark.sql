SET NOCOUNT ON;
CREATE TABLE dbo.BenchmarkReport (
    Id int IDENTITY PRIMARY KEY, DiseaseCode varchar(20) NOT NULL,
    Jurisdiction varchar(30) NOT NULL, ReceivedAt date NOT NULL, SyntheticPadding char(180) NOT NULL
);
WITH digits(n) AS (SELECT n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) d(n)),
numbers(n) AS (
    SELECT a.n+10*b.n+100*c.n+1000*d.n+10000*e.n+100000*f.n
    FROM digits a CROSS JOIN digits b CROSS JOIN digits c CROSS JOIN digits d CROSS JOIN digits e
    CROSS JOIN (VALUES (0),(1)) f(n)
)
INSERT dbo.BenchmarkReport(DiseaseCode, Jurisdiction, ReceivedAt, SyntheticPadding)
SELECT CONCAT('DEMO-', n % 97), CONCAT('TEST-', n % 59), DATEADD(day, n % 730, CONVERT(date,'20250101')), REPLICATE('X',180)
FROM numbers;
SELECT COUNT_BIG(*) AS BenchmarkRows FROM dbo.BenchmarkReport;
GO
CREATE PROCEDURE #ReportQuery AS
SELECT Jurisdiction, COUNT_BIG(*) AS ReportCount
FROM dbo.BenchmarkReport
WHERE DiseaseCode = 'DEMO-17' AND ReceivedAt >= '20260101' AND ReceivedAt < '20260401'
GROUP BY Jurisdiction OPTION (RECOMPILE);
GO
CREATE TABLE #Baseline (Jurisdiction varchar(30), ReportCount bigint);
CREATE TABLE #Tuned (Jurisdiction varchar(30), ReportCount bigint);
PRINT 'BENCHMARK_BASELINE';
SET STATISTICS IO ON;
INSERT #Baseline EXEC #ReportQuery;
SET STATISTICS IO OFF;
CREATE INDEX IX_BenchmarkReport_CodeDate ON dbo.BenchmarkReport(DiseaseCode, ReceivedAt) INCLUDE (Jurisdiction);
PRINT 'BENCHMARK_TUNED';
SET STATISTICS IO ON;
INSERT #Tuned EXEC #ReportQuery;
SET STATISTICS IO OFF;
IF NOT EXISTS (SELECT 1 FROM #Baseline)
    OR EXISTS (SELECT * FROM #Baseline EXCEPT SELECT * FROM #Tuned)
    OR EXISTS (SELECT * FROM #Tuned EXCEPT SELECT * FROM #Baseline)
    THROW 51104, 'Tuned report did not reproduce the baseline.', 1;
SELECT COUNT(*) AS ResultGroups, SUM(ReportCount) AS MatchingRows FROM #Tuned;
DROP TABLE dbo.BenchmarkReport;
