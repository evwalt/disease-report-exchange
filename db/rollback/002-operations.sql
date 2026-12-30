DROP TRIGGER ExchangePermissionAudit ON DATABASE;
DROP TRIGGER dbo.AuditIntakeChanges;
DROP VIEW dbo.CasesByDiseaseAndJurisdiction, dbo.FeedLatency, dbo.DeadLetterBacklog;
DROP PROCEDURE dbo.OpenDeadLetterCount, dbo.ExchangeReady, dbo.ReplayDeadLetter, dbo.ReceiveReport;
DROP ROLE exchange_reference_stage;
DROP ROLE exchange_reference;
DROP ROLE exchange_operator;
DROP ROLE exchange_reporting;
DROP ROLE exchange_intake;
