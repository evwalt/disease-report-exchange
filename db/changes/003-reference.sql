CREATE PROCEDURE dbo.BeginReferenceLoad @LoadId uniqueidentifier, @Source nvarchar(300)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Lock int, @New bit = 0, @Resource nvarchar(255) = CONCAT('reference:load:', @LoadId);
    BEGIN TRANSACTION;
    EXEC @Lock = sys.sp_getapplock @Resource = @Resource, @LockMode = 'Exclusive', @LockOwner = 'Transaction';
    IF @Lock < 0 THROW 51002, 'Could not acquire reference load lock.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.ReferenceLoad WHERE LoadId = @LoadId)
    BEGIN
        INSERT dbo.ReferenceLoad(LoadId, Source) VALUES(@LoadId, @Source);
        SET @New = 1;
    END;
    COMMIT;
    SELECT @New AS IsNew;
END;
GO
CREATE PROCEDURE dbo.PublishReference @LoadId uniqueidentifier, @RequireValid bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    DECLARE @Lock int, @Valid int, @Bad int;
    EXEC @Lock = sys.sp_getapplock @Resource = 'reference:publish', @LockMode = 'Exclusive', @LockOwner = 'Transaction';
    IF @Lock < 0 THROW 51002, 'Could not acquire reference publish lock.', 1;
    IF NOT EXISTS (SELECT 1 FROM dbo.ReferenceLoad WHERE LoadId = @LoadId)
        THROW 51003, 'Unknown reference load.', 1;
    IF EXISTS (SELECT 1 FROM dbo.ReferenceLoad WHERE LoadId = @LoadId AND PublishedAt IS NOT NULL)
    BEGIN
        COMMIT;
        SELECT ValidRows, QuarantinedRows, CONVERT(bit, 1) AS Published FROM dbo.ReferenceLoad WHERE LoadId = @LoadId;
        RETURN;
    END;
    SELECT s.StageId, CONVERT(nvarchar(100), TRIM(s.Disease)) AS Disease, p.ReportYear, p.PeriodStart, p.PeriodEnd,
           CONVERT(nvarchar(10), TRIM(s.DateType)) AS DateType, p.AsOfDate, CONVERT(nvarchar(100), TRIM(s.Location)) AS Location,
           CONVERT(nvarchar(10), TRIM(s.LocationLevel)) AS LocationLevel, CONVERT(nvarchar(40), TRIM(s.Metric)) AS Metric,
           p.MetricValue, p.Annotation, CONVERT(nvarchar(40), COALESCE(TRIM(s.StratId), '')) AS StratId,
           CONVERT(nvarchar(40), COALESCE(TRIM(s.StratValue), '')) AS StratValue,
           CAST(CASE
            WHEN s.ParseError IS NOT NULL THEN s.ParseError
            WHEN ISNULL(LEN(TRIM(s.Disease)), 0) NOT BETWEEN 1 AND 100 THEN 'Invalid disease'
            WHEN p.ReportYear IS NULL OR p.ReportYear NOT BETWEEN 1900 AND 2199 OR p.ReportYear <> YEAR(p.PeriodStart) THEN 'Invalid report year'
            WHEN p.PeriodStart IS NULL OR p.PeriodEnd IS NULL OR p.AsOfDate IS NULL OR p.PeriodEnd < p.PeriodStart
                OR p.AsOfDate < p.PeriodEnd THEN 'Invalid reporting dates'
            WHEN ISNULL(TRIM(s.DateType), '') NOT IN ('MONTH','YTD') THEN 'Invalid date type'
            WHEN ISNULL(LEN(TRIM(s.Location)), 0) NOT BETWEEN 1 AND 100 OR ISNULL(TRIM(s.LocationLevel), '') NOT IN ('STATE','LHJ')
                OR (TRIM(s.LocationLevel) = 'STATE' AND TRIM(s.Location) <> 'CALIFORNIA') THEN 'Invalid location'
            WHEN ISNULL(TRIM(s.Metric), '') <> 'N_CASES_PROVISIONAL' THEN 'Invalid metric'
            WHEN NULLIF(TRIM(s.MetricValue), '') IS NOT NULL AND (p.MetricValue IS NULL OR p.MetricValue < 0) THEN 'Invalid metric value'
            WHEN NULLIF(TRIM(s.Annotation), '') IS NOT NULL AND (p.Annotation IS NULL OR p.Annotation NOT IN (1,2))
                THEN 'Invalid annotation'
            WHEN LEN(TRIM(s.StratId)) > 40 OR LEN(TRIM(s.StratValue)) > 40 THEN 'Invalid stratification'
            END AS nvarchar(150)) AS Reason
    INTO #Typed
    FROM dbo.ReferenceStage s WITH (UPDLOCK, HOLDLOCK)
    CROSS APPLY (VALUES(TRY_CONVERT(smallint, NULLIF(TRIM(s.ReportYear), '')),
        TRY_CONVERT(date, NULLIF(TRIM(s.PeriodStart), ''), 101), TRY_CONVERT(date, NULLIF(TRIM(s.PeriodEnd), ''), 101),
        TRY_CONVERT(date, NULLIF(TRIM(s.AsOfDate), ''), 101), TRY_CONVERT(int, NULLIF(TRIM(s.MetricValue), '')),
        TRY_CONVERT(tinyint, NULLIF(TRIM(s.Annotation), ''))))
        p(ReportYear, PeriodStart, PeriodEnd, AsOfDate, MetricValue, Annotation)
    WHERE s.LoadId = @LoadId;

    ;WITH Duplicate AS (
        SELECT StageId, COUNT_BIG(*) OVER (PARTITION BY Disease, ReportYear, PeriodStart, PeriodEnd, DateType, AsOfDate,
            Location, LocationLevel, Metric, StratId, StratValue) AS Copies
        FROM #Typed WHERE Reason IS NULL
    )
    UPDATE t SET Reason = 'Duplicate reference key' FROM #Typed t JOIN Duplicate d ON t.StageId = d.StageId WHERE d.Copies > 1;
    INSERT dbo.ReferenceQuarantine(StageId, Reason)
    SELECT t.StageId, t.Reason FROM #Typed t WHERE t.Reason IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM dbo.ReferenceQuarantine q WHERE q.StageId = t.StageId);
    SELECT @Bad = COUNT(*) FROM #Typed WHERE Reason IS NOT NULL;
    INSERT dbo.ReferenceCount(LoadId, Disease, ReportYear, PeriodStart, PeriodEnd, DateType, AsOfDate, Location,
        LocationLevel, Metric, MetricValue, Annotation, StratId, StratValue)
    SELECT @LoadId, Disease, ReportYear, PeriodStart, PeriodEnd, DateType, AsOfDate, Location, LocationLevel,
        Metric, MetricValue, Annotation, StratId, StratValue FROM #Typed WHERE Reason IS NULL;
    SET @Valid = @@ROWCOUNT;
    IF @Valid > 0
    BEGIN
        UPDATE dbo.ReferenceCurrent SET LoadId = @LoadId WHERE Singleton = 1
            AND NOT EXISTS (SELECT 1 FROM dbo.ReferenceLoad prior CROSS JOIN dbo.ReferenceLoad incoming
                WHERE prior.LoadId = dbo.ReferenceCurrent.LoadId AND incoming.LoadId = @LoadId
                AND prior.StartedAt > incoming.StartedAt);
        IF NOT EXISTS (SELECT 1 FROM dbo.ReferenceCurrent) INSERT dbo.ReferenceCurrent VALUES(1, @LoadId);
    END;
    UPDATE dbo.ReferenceLoad SET ValidRows = @Valid, QuarantinedRows = @Bad,
        PublishedAt = CASE WHEN @Valid > 0 THEN SYSUTCDATETIME() END WHERE LoadId = @LoadId;
    INSERT dbo.AuditEvent(ActionName, Details) VALUES('PublishReference', CONVERT(nvarchar(36), @LoadId));
    COMMIT;
    IF @RequireValid = 1 AND @Valid = 0 THROW 51005, 'Reference batch had no publishable rows.', 1;
    SELECT @Valid AS ValidRows, @Bad AS QuarantinedRows, CONVERT(bit, CASE WHEN @Valid > 0 THEN 1 ELSE 0 END) AS Published;
END;
GO
CREATE VIEW dbo.CurrentReferenceCounts
AS SELECT r.* FROM dbo.ReferenceCount r JOIN dbo.ReferenceCurrent c ON r.LoadId = c.LoadId;
GO
CREATE VIEW dbo.StateCountDifferences
AS
WITH totals AS (
    SELECT Disease, ReportYear, PeriodStart, PeriodEnd, DateType, AsOfDate, Metric, StratId, StratValue,
        MAX(CASE WHEN LocationLevel = 'STATE' THEN MetricValue END) AS StateCount,
        SUM(CASE WHEN LocationLevel = 'LHJ' THEN CONVERT(bigint, MetricValue) END) AS KnownJurisdictionSum,
        COUNT(CASE WHEN LocationLevel = 'LHJ' AND MetricValue IS NULL THEN 1 END) AS MissingJurisdictionValues,
        COUNT(CASE WHEN LocationLevel = 'LHJ' AND MetricValue IS NOT NULL THEN 1 END) AS KnownJurisdictionValues
    FROM dbo.CurrentReferenceCounts
    GROUP BY Disease, ReportYear, PeriodStart, PeriodEnd, DateType, AsOfDate, Metric, StratId, StratValue
)
SELECT *, StateCount - KnownJurisdictionSum AS Difference FROM totals;
GO
CREATE PROCEDURE dbo.StageReferenceRow
    @LoadId uniqueidentifier, @Disease nvarchar(max), @ReportYear nvarchar(max), @PeriodStart nvarchar(max),
    @PeriodEnd nvarchar(max), @DateType nvarchar(max), @AsOfDate nvarchar(max), @Location nvarchar(max),
    @LocationLevel nvarchar(max), @Metric nvarchar(max), @MetricValue nvarchar(max), @Annotation nvarchar(max),
    @StratId nvarchar(max), @StratValue nvarchar(max), @ParseError nvarchar(150)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.ReferenceStage (LoadId,Disease,ReportYear,PeriodStart,PeriodEnd,DateType,AsOfDate,Location,
        LocationLevel,Metric,MetricValue,Annotation,StratId,StratValue,ParseError)
    VALUES (@LoadId,@Disease,@ReportYear,@PeriodStart,@PeriodEnd,@DateType,@AsOfDate,@Location,
        @LocationLevel,@Metric,@MetricValue,@Annotation,@StratId,@StratValue,@ParseError);
END;
GO
GRANT EXECUTE ON dbo.BeginReferenceLoad TO exchange_reference, exchange_reference_stage;
GRANT EXECUTE ON dbo.PublishReference TO exchange_reference, exchange_reference_stage;
GRANT EXECUTE ON dbo.StageReferenceRow TO exchange_reference;
GRANT INSERT ON dbo.ReferenceStage TO exchange_reference_stage;
GRANT SELECT ON dbo.CurrentReferenceCounts TO exchange_reporting;
GRANT SELECT ON dbo.StateCountDifferences TO exchange_reporting;
