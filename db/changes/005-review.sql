CREATE PROCEDURE dbo.NextJurisdictionReview
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (1) DeadLetterId
    FROM dbo.DeadLetter
    WHERE ResolvedAt IS NULL AND Reason = 'UnknownJurisdiction'
    ORDER BY DeadLetterId;
END;
GO
CREATE PROCEDURE dbo.ReplayJurisdictionReview @DeadLetterId bigint, @Jurisdiction nvarchar(80)
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (
        SELECT 1 FROM dbo.DeadLetter
        WHERE DeadLetterId = @DeadLetterId AND ResolvedAt IS NULL AND Reason = 'UnknownJurisdiction'
    ) THROW 51002, 'Open jurisdiction review not found.', 1;
    DECLARE @CanonicalJurisdiction nvarchar(80);
    SELECT @CanonicalJurisdiction = Name FROM dbo.Jurisdiction WHERE Name = @Jurisdiction;
    EXEC dbo.ReplayDeadLetter @DeadLetterId, @CanonicalJurisdiction;
END;
GO
CREATE ROLE exchange_review;
GRANT EXECUTE ON dbo.NextJurisdictionReview TO exchange_review;
GRANT EXECUTE ON dbo.ReplayJurisdictionReview TO exchange_review;
