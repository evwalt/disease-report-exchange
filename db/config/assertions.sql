SET NOCOUNT ON;
IF (SELECT COUNT(*) FROM dbo.Jurisdiction) <> 61 THROW 51105, 'Jurisdiction lookup is incomplete.', 1;
IF (SELECT COUNT(*) FROM dbo.CurrentReferenceCounts) <> (SELECT COUNT(*) FROM dbo.ReferenceStage s
    JOIN dbo.ReferenceCurrent c ON s.LoadId = c.LoadId)
    THROW 51106, 'Some public rows failed to publish.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.CurrentReferenceCounts WHERE Annotation = 1 AND MetricValue IS NULL)
    OR NOT EXISTS (SELECT 1 FROM dbo.CurrentReferenceCounts WHERE Annotation = 2 AND MetricValue IS NULL)
    OR NOT EXISTS (SELECT 1 FROM dbo.CurrentReferenceCounts WHERE MetricValue = 0)
    THROW 51107, 'Public nulls, zeroes or annotations were lost.', 1;
IF (SELECT COUNT(*) FROM dbo.SchemaChange WHERE VersionName = '004-partners.sql') <> 3
    OR (SELECT COUNT(*) FROM dbo.SchemaChange WHERE VersionName = '005-review.sql') <> 3
    OR (SELECT COUNT(*) FROM dbo.SchemaChange WHERE VersionName = '006-reference-bulk-copy.sql') <> 3
    THROW 51108, 'Expected apply, rollback and re-apply entries.', 1;
DECLARE @LoadId uniqueidentifier = NEWID(), @Published uniqueidentifier;
SELECT @Published = LoadId FROM dbo.ReferenceCurrent;
EXEC dbo.BeginReferenceLoad @LoadId, N'CI malformed fixture';
INSERT dbo.ReferenceStage(LoadId, Disease, ParseError) VALUES (@LoadId, 'BAD', 'Malformed fixture');
EXEC dbo.PublishReference @LoadId;
IF NOT EXISTS (SELECT 1 FROM dbo.ReferenceQuarantine q JOIN dbo.ReferenceStage s ON q.StageId = s.StageId
    WHERE s.LoadId = @LoadId AND q.Reason = 'Malformed fixture')
    OR NOT EXISTS (SELECT 1 FROM dbo.ReferenceCurrent WHERE LoadId = @Published)
    THROW 51109, 'Malformed load must quarantine rows and preserve the active snapshot.', 1;
CREATE USER exchange_role_test WITHOUT LOGIN;
ALTER ROLE exchange_intake ADD MEMBER exchange_role_test;
EXECUTE AS USER = 'exchange_role_test';
IF COALESCE(HAS_PERMS_BY_NAME('dbo.ReceiveReport','OBJECT','EXECUTE'), 0) <> 1
    OR COALESCE(HAS_PERMS_BY_NAME('dbo.Intake','OBJECT','SELECT'), 0) <> 0
    OR COALESCE(HAS_PERMS_BY_NAME('dbo.ReplayDeadLetter','OBJECT','EXECUTE'), 0) <> 0
    THROW 51110, 'Intake role permissions are incorrect.', 1;
REVERT;
ALTER ROLE exchange_intake DROP MEMBER exchange_role_test;
ALTER ROLE exchange_reference_stage ADD MEMBER exchange_role_test;
EXECUTE AS USER = 'exchange_role_test';
IF COALESCE(HAS_PERMS_BY_NAME('dbo.ReferenceStage','OBJECT','INSERT'), 0) <> 1
    OR COALESCE(HAS_PERMS_BY_NAME('dbo.ReferenceStage','OBJECT','SELECT'), 0) <> 1
    OR COALESCE(HAS_PERMS_BY_NAME('dbo.ReferenceStage','OBJECT','DELETE'), 0) <> 0
    THROW 51112, 'Reference stage role permissions are incorrect.', 1;
REVERT;
ALTER ROLE exchange_reference_stage DROP MEMBER exchange_role_test;
DROP USER exchange_role_test;
IF NOT EXISTS (SELECT 1 FROM dbo.AuditEvent WHERE ActionName = 'CREATE_USER')
    THROW 51111, 'Permission audit did not capture user creation.', 1;
SELECT COUNT_BIG(*) AS PublishedRows, COUNT_BIG(CASE WHEN MetricValue IS NULL THEN 1 END) AS BlankMetrics
FROM dbo.CurrentReferenceCounts;
SELECT COUNT_BIG(*) AS ComparisonGroups, COUNT_BIG(CASE WHEN Difference <> 0 THEN 1 END) AS NonzeroDifferences,
    COUNT_BIG(CASE WHEN Difference IS NULL THEN 1 END) AS IndeterminateDifferences
FROM dbo.StateCountDifferences;
SELECT TOP (10) Disease, DateType, PeriodStart, StateCount, KnownJurisdictionSum, MissingJurisdictionValues, Difference
FROM dbo.StateCountDifferences WHERE Difference <> 0 ORDER BY ABS(Difference) DESC, Disease, PeriodStart;
