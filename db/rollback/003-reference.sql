REVOKE INSERT ON dbo.ReferenceStage FROM exchange_reference_stage;
DROP VIEW dbo.StateCountDifferences, dbo.CurrentReferenceCounts;
DROP PROCEDURE dbo.StageReferenceRow, dbo.PublishReference, dbo.BeginReferenceLoad;
