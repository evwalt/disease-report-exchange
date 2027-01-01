-- Remove role memberships before rolling back.
DROP ROLE exchange_review;
DROP PROCEDURE dbo.ReplayJurisdictionReview;
DROP PROCEDURE dbo.NextJurisdictionReview;
