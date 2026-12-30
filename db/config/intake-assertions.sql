SET NOCOUNT ON;
IF (SELECT COUNT(*) FROM dbo.Intake WHERE ControlId LIKE 'CI-SMOKE-%') <> 4
    THROW 51112, 'Smoke test must store each primary control ID once.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.Report r JOIN dbo.Intake i ON i.IntakeId = r.IntakeId
    WHERE i.ControlId = 'CI-SMOKE-OK' AND r.Jurisdiction = 'Berkeley'
        AND r.CanonicalXml.exist('/Report/Orders/Order/Observation[2]') = 1
        AND JSON_VALUE(r.CanonicalJson, '$.Jurisdiction') = 'Berkeley')
    OR (SELECT COUNT(*) FROM dbo.ObservationValue v JOIN dbo.Intake i ON i.IntakeId = v.IntakeId
        WHERE i.ControlId = 'CI-SMOKE-OK') <> 3
    THROW 51113, 'Normalized or canonical data is incomplete.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.FeedLatency WHERE LatencySeconds IS NOT NULL)
    THROW 51118, 'Feed latency could not be calculated.', 1;
IF NOT EXISTS (SELECT 1 FROM dbo.DeadLetter d JOIN dbo.Intake i ON d.IntakeId = i.IntakeId
    WHERE i.ControlId = 'CI-SMOKE-MANUAL' AND d.Reason = 'UnknownJurisdiction' AND d.ResolvedAt IS NULL)
    THROW 51114, 'Unmapped reports must enter the backlog.', 1;
IF (SELECT COUNT(*) FROM dbo.DeadLetter WHERE Reason = 'ControlIdConflict') <> 1
    THROW 51115, 'A retried conflict must only create one dead letter.', 1;
DECLARE @Id bigint = (SELECT d.DeadLetterId FROM dbo.DeadLetter d JOIN dbo.Intake i ON d.IntakeId = i.IntakeId
    WHERE i.ControlId = 'CI-SMOKE-MANUAL' AND d.Reason = 'UnknownJurisdiction');
EXEC dbo.ReplayDeadLetter @Id, 'Alameda';
IF NOT EXISTS (SELECT 1 FROM dbo.DeadLetter d JOIN dbo.Report r ON r.IntakeId = d.IntakeId
    WHERE d.DeadLetterId = @Id AND Attempts = 2 AND ResolvedAt IS NOT NULL AND Jurisdiction = 'Alameda'
        AND r.CanonicalXml.value('(/Report/Jurisdiction/text())[1]', 'nvarchar(80)') = 'Alameda'
        AND JSON_VALUE(r.CanonicalJson, '$.Jurisdiction') = 'Alameda')
    THROW 51116, 'Manual replay did not route exactly once.', 1;
IF (SELECT COUNT(*) FROM dbo.AuditEvent a JOIN dbo.Intake i ON a.EntityId = i.IntakeId
    WHERE a.ActionName = 'IntakeInsert' AND i.ControlId LIKE 'CI-SMOKE-%') <> 4
    THROW 51119, 'Intake changes were not audited once per primary receipt.', 1;
