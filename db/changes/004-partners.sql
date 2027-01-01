CREATE TABLE dbo.Partner (
    Facility nvarchar(150) COLLATE Latin1_General_100_BIN2 NOT NULL CONSTRAINT PK_Partner PRIMARY KEY
);
CREATE TABLE dbo.PartnerCertificate (
    CertificateId bigint IDENTITY CONSTRAINT PK_PartnerCertificate PRIMARY KEY,
    Facility nvarchar(150) COLLATE Latin1_General_100_BIN2 NOT NULL REFERENCES dbo.Partner(Facility),
    Thumbprint binary(32) NOT NULL CONSTRAINT UQ_PartnerCertificate_Thumbprint UNIQUE,
    NotBefore datetimeoffset(0) NOT NULL,
    NotAfter datetimeoffset(0) NOT NULL,
    Status varchar(8) NOT NULL CONSTRAINT DF_PartnerCertificate_Status DEFAULT 'Active',
    CONSTRAINT CK_PartnerCertificate_Status CHECK (Status IN ('Active', 'Revoked')),
    CONSTRAINT CK_PartnerCertificate_Dates CHECK (NotBefore < NotAfter)
);
GO
CREATE PROCEDURE dbo.FindPartnerCertificate @Thumbprint binary(32)
AS
    SELECT Facility, NotBefore, NotAfter, Status FROM dbo.PartnerCertificate WHERE Thumbprint = @Thumbprint;
GO
CREATE PROCEDURE dbo.RegisterPartnerCertificate
    @Facility nvarchar(150), @Thumbprint binary(32), @NotBefore datetimeoffset(0), @NotAfter datetimeoffset(0)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    IF NOT EXISTS (SELECT 1 FROM dbo.Partner WITH (UPDLOCK, HOLDLOCK) WHERE Facility = @Facility)
        INSERT dbo.Partner(Facility) VALUES (@Facility);
    INSERT dbo.PartnerCertificate(Facility, Thumbprint, NotBefore, NotAfter)
    VALUES (@Facility, @Thumbprint, @NotBefore, @NotAfter);
    INSERT dbo.AuditEvent(ActionName, EntityId) VALUES ('RegisterPartnerCertificate', SCOPE_IDENTITY());
    COMMIT;
END;
GO
CREATE PROCEDURE dbo.RevokePartnerCertificate @Thumbprint binary(32)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    DECLARE @Id bigint, @Status varchar(8);
    SELECT @Id = CertificateId, @Status = Status
    FROM dbo.PartnerCertificate WITH (UPDLOCK, HOLDLOCK) WHERE Thumbprint = @Thumbprint;
    IF @Id IS NULL THROW 51004, 'Certificate not registered.', 1;
    IF @Status = 'Active'
    BEGIN
        UPDATE dbo.PartnerCertificate SET Status = 'Revoked' WHERE CertificateId = @Id;
        INSERT dbo.AuditEvent(ActionName, EntityId) VALUES ('RevokePartnerCertificate', @Id);
    END;
    COMMIT;
END;
GO
CREATE PROCEDURE dbo.ExpiringPartnerCertificates @Days int
AS
BEGIN
    DECLARE @Now datetimeoffset(0) = SYSUTCDATETIME();
    SELECT CertificateId, Facility, NotAfter FROM dbo.PartnerCertificate
    WHERE Status = 'Active' AND NotAfter >= @Now AND NotAfter <= DATEADD(day, @Days, @Now)
    ORDER BY NotAfter, CertificateId;
END;
GO
GRANT EXECUTE ON dbo.FindPartnerCertificate TO exchange_intake;
GRANT EXECUTE ON dbo.RegisterPartnerCertificate TO exchange_operator;
GRANT EXECUTE ON dbo.RevokePartnerCertificate TO exchange_operator;
GRANT EXECUTE ON dbo.ExpiringPartnerCertificates TO exchange_operator;
