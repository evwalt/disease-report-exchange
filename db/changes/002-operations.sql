CREATE PROCEDURE dbo.ReceiveReport
    @Facility nvarchar(150), @ControlId nvarchar(150), @ContentHash binary(32),
    @RawMessage nvarchar(max), @AckCode char(2), @Ack nvarchar(max), @ConflictAck nvarchar(max),
    @Reason varchar(32), @CanonicalJson nvarchar(max), @CanonicalXml xml
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Id bigint, @ExistingHash binary(32), @ExistingCode char(2), @ExistingAck nvarchar(max), @ExistingReason varchar(32),
            @Lock int, @Outcome varchar(20) = 'New';
    BEGIN TRANSACTION;
    IF @Facility IS NOT NULL AND @ControlId IS NOT NULL
    BEGIN
        DECLARE @Resource nvarchar(255) = CONCAT('intake:', CONVERT(varchar(64), HASHBYTES('SHA2_256',
            CONCAT(DATALENGTH(RTRIM(@Facility)), ':', RTRIM(@Facility), ':', RTRIM(@ControlId))), 2));
        EXEC @Lock = sys.sp_getapplock @Resource = @Resource, @LockMode = 'Exclusive', @LockOwner = 'Transaction';
        IF @Lock < 0 THROW 51000, 'Could not acquire intake key lock.', 1;
        SELECT @Id = IntakeId, @ExistingHash = ContentHash, @ExistingCode = AckCode, @ExistingAck = Ack
        FROM dbo.Intake WHERE Facility = @Facility AND ControlId = @ControlId;
    END;

    IF @Id IS NOT NULL AND @ExistingHash = @ContentHash
    BEGIN
        SELECT @ExistingReason = Reason FROM dbo.DeadLetter WHERE IntakeId = @Id AND ConflictHash IS NULL;
        SELECT @Ack = @ExistingAck, @AckCode = @ExistingCode, @Reason = @ExistingReason, @Outcome = 'Duplicate';
    END
    ELSE IF @Id IS NOT NULL
    BEGIN
        DECLARE @SavedConflictAck nvarchar(max);
        SELECT @SavedConflictAck = ConflictAck FROM dbo.DeadLetter WHERE IntakeId = @Id AND ConflictHash = @ContentHash;
        IF @SavedConflictAck IS NULL
        BEGIN
            INSERT dbo.DeadLetter(IntakeId, Reason, ConflictHash, ConflictMessage, ConflictAck)
            VALUES(@Id, 'ControlIdConflict', @ContentHash, @RawMessage, @ConflictAck);
            INSERT dbo.AuditEvent(ActionName, EntityId) VALUES('ControlIdConflict', @Id);
        END;
        SELECT @Ack = COALESCE(@SavedConflictAck, @ConflictAck), @AckCode = 'AE', @Reason = 'ControlIdConflict', @Outcome = 'Conflict';
    END
    ELSE
    BEGIN
        INSERT dbo.Intake(Facility, ControlId, ContentHash, RawMessage, AckCode, Ack)
        VALUES (@Facility, @ControlId, @ContentHash, @RawMessage, @AckCode, @Ack);
        SET @Id = SCOPE_IDENTITY();
        IF @CanonicalJson IS NOT NULL
        BEGIN
            INSERT dbo.Report(IntakeId, County, City, Jurisdiction, CanonicalJson, CanonicalXml)
            SELECT @Id, County, City, Jurisdiction, @CanonicalJson, @CanonicalXml
            FROM OPENJSON(@CanonicalJson) WITH (County nvarchar(max), City nvarchar(max), Jurisdiction nvarchar(80));
            INSERT dbo.LabOrder(IntakeId, OrderNumber, Code, ReportedAt)
            SELECT @Id, CONVERT(int, o.[key]), d.Code, d.ReportedAt
            FROM OPENJSON(@CanonicalJson, '$.Orders') o
            CROSS APPLY OPENJSON(o.value) WITH (Code nvarchar(200), ReportedAt varchar(32)) d;
            INSERT dbo.Observation(IntakeId, OrderNumber, ObservationNumber, Code, Status, ObservedAt)
            SELECT @Id, CONVERT(int, o.[key]), CONVERT(int, x.[key]), d.Code, d.Status, d.ObservedAt
            FROM OPENJSON(@CanonicalJson, '$.Orders') o
            CROSS APPLY OPENJSON(o.value, '$.Observations') x
            CROSS APPLY OPENJSON(x.value) WITH (Code nvarchar(200), Status nvarchar(32), ObservedAt varchar(32)) d;
            INSERT dbo.ObservationValue(IntakeId, OrderNumber, ObservationNumber, ValueNumber, Result)
            SELECT @Id, CONVERT(int, o.[key]), CONVERT(int, x.[key]), CONVERT(int, v.[key]), v.value
            FROM OPENJSON(@CanonicalJson, '$.Orders') o
            CROSS APPLY OPENJSON(o.value, '$.Observations') x
            CROSS APPLY OPENJSON(x.value, '$.Values') v;
        END;
        IF @Reason IS NOT NULL INSERT dbo.DeadLetter(IntakeId, Reason) VALUES(@Id, @Reason);
        INSERT dbo.AuditEvent(ActionName, EntityId, Details) VALUES('ReceiveReport', @Id, COALESCE(@Reason, @AckCode));
    END;
    COMMIT;
    SELECT @Id AS IntakeId, @AckCode AS AckCode, @Ack AS Ack, @Outcome AS Outcome, @Reason AS Reason;
END;
GO
CREATE PROCEDURE dbo.ReplayDeadLetter @DeadLetterId bigint, @Jurisdiction nvarchar(80) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @Id bigint, @Reason varchar(32), @Outcome varchar(32) = 'RequiresCorrectedMessage';
    BEGIN TRANSACTION;
    SELECT @Id = IntakeId, @Reason = Reason FROM dbo.DeadLetter WITH (UPDLOCK, HOLDLOCK)
    WHERE DeadLetterId = @DeadLetterId AND ResolvedAt IS NULL;
    IF @Id IS NULL THROW 51001, 'Open dead letter not found.', 1;
    UPDATE dbo.DeadLetter SET Attempts += 1, LastAttemptAt = SYSUTCDATETIME() WHERE DeadLetterId = @DeadLetterId;
    IF @Reason = 'UnknownJurisdiction'
    BEGIN
        SET @Outcome = 'RequiresJurisdiction';
        IF EXISTS (SELECT 1 FROM dbo.Jurisdiction WHERE Name = @Jurisdiction)
        BEGIN
            UPDATE dbo.Report SET Jurisdiction = @Jurisdiction,
                CanonicalJson = JSON_MODIFY(CanonicalJson, '$.Jurisdiction', @Jurisdiction)
                WHERE IntakeId = @Id;
            UPDATE dbo.Report SET CanonicalXml.modify(
                'insert text {sql:variable("@Jurisdiction")} into (/Report/Jurisdiction)[1]')
                WHERE IntakeId = @Id;
            UPDATE dbo.DeadLetter SET ResolvedAt = SYSUTCDATETIME() WHERE DeadLetterId = @DeadLetterId;
            SET @Outcome = 'Routed';
        END;
    END;
    INSERT dbo.AuditEvent(ActionName, EntityId, Details) VALUES('ReplayDeadLetter', @DeadLetterId, @Outcome);
    COMMIT;
    SELECT @Outcome AS Outcome;
END;
GO
CREATE PROCEDURE dbo.ExchangeReady
AS
    SELECT CONVERT(bit, CASE WHEN EXISTS (SELECT 1 FROM dbo.Jurisdiction) THEN 1 ELSE 0 END);
GO
CREATE VIEW dbo.FeedLatency
AS
SELECT i.Facility, i.ReceivedAt, x.ObservedAt, DATEDIFF_BIG(second, t.ObservedUtc, i.ReceivedAt) AS LatencySeconds
FROM dbo.Intake i
JOIN dbo.Observation x ON x.IntakeId = i.IntakeId
CROSS APPLY (VALUES (CONCAT(SUBSTRING(x.ObservedAt,1,4),'-',SUBSTRING(x.ObservedAt,5,2),'-',
    SUBSTRING(x.ObservedAt,7,2),'T',
    LEFT(CONCAT(CASE WHEN SUBSTRING(x.ObservedAt,9,1) LIKE '[0-9]' THEN SUBSTRING(x.ObservedAt,9,2) END,'00'),2),':',
    LEFT(CONCAT(CASE WHEN SUBSTRING(x.ObservedAt,11,1) LIKE '[0-9]' THEN SUBSTRING(x.ObservedAt,11,2) END,'00'),2),':',
    LEFT(CONCAT(CASE WHEN SUBSTRING(x.ObservedAt,13,1) LIKE '[0-9]' THEN SUBSTRING(x.ObservedAt,13,2) END,'00'),2),
    CASE WHEN RIGHT(x.ObservedAt,5) LIKE '[+-][0-9][0-9][0-9][0-9]'
        THEN STUFF(RIGHT(x.ObservedAt,5),4,0,':') ELSE '+00:00' END))) s(IsoTime)
CROSS APPLY (VALUES (CONVERT(datetime2, SWITCHOFFSET(TRY_CONVERT(datetimeoffset, s.IsoTime), '+00:00')))) t(ObservedUtc);
GO
CREATE VIEW dbo.DeadLetterBacklog
AS SELECT Reason, COUNT_BIG(*) AS OpenCount, MIN(CreatedAt) AS OldestAt, MAX(Attempts) AS MaxAttempts
FROM dbo.DeadLetter WHERE ResolvedAt IS NULL GROUP BY Reason;
GO
CREATE VIEW dbo.CasesByDiseaseAndJurisdiction
AS
SELECT x.Code AS DiseaseCode, r.Jurisdiction, COUNT_BIG(DISTINCT r.IntakeId) AS Reports
FROM dbo.Report r JOIN dbo.Observation x ON x.IntakeId = r.IntakeId
WHERE r.Jurisdiction IS NOT NULL GROUP BY x.Code, r.Jurisdiction;
GO
CREATE TRIGGER dbo.AuditIntakeChanges ON dbo.Intake
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.AuditEvent(ActionName, EntityId)
    SELECT CASE WHEN d.IntakeId IS NULL THEN 'IntakeInsert'
                WHEN i.IntakeId IS NULL THEN 'IntakeDelete'
                ELSE 'IntakeUpdate' END, COALESCE(i.IntakeId, d.IntakeId)
    FROM inserted i FULL JOIN deleted d ON i.IntakeId = d.IntakeId;
END;
GO
CREATE OR ALTER TRIGGER ExchangePermissionAudit ON DATABASE
FOR DDL_DATABASE_SECURITY_EVENTS
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Event xml = EVENTDATA();
    INSERT dbo.AuditEvent(ActionName, Details)
    VALUES (@Event.value('(/EVENT_INSTANCE/EventType)[1]', 'nvarchar(100)'),
        CONCAT(@Event.value('(/EVENT_INSTANCE/ObjectName)[1]', 'nvarchar(256)'),
            ':', @Event.value('(/EVENT_INSTANCE/TargetUserName)[1]', 'nvarchar(255)')));
END;
GO
CREATE ROLE exchange_intake;
CREATE ROLE exchange_reporting;
CREATE ROLE exchange_operator;
CREATE ROLE exchange_reference;
CREATE ROLE exchange_reference_stage;
GRANT EXECUTE ON dbo.ReceiveReport TO exchange_intake;
GRANT EXECUTE ON dbo.ExchangeReady TO exchange_intake;
GRANT EXECUTE ON dbo.ReplayDeadLetter TO exchange_operator;
GRANT SELECT ON dbo.DeadLetterBacklog TO exchange_operator;
GRANT SELECT ON dbo.DeadLetterBacklog TO exchange_reporting;
GRANT SELECT ON dbo.FeedLatency TO exchange_reporting;
GRANT SELECT ON dbo.CasesByDiseaseAndJurisdiction TO exchange_reporting;
GO
CREATE PROCEDURE dbo.OpenDeadLetterCount
AS
    SELECT COUNT_BIG(*) FROM dbo.DeadLetter WHERE ResolvedAt IS NULL;
GO
GRANT EXECUTE ON dbo.OpenDeadLetterCount TO exchange_intake, exchange_operator;
