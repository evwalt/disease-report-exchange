CREATE TABLE dbo.Jurisdiction (
    Name nvarchar(80) NOT NULL CONSTRAINT PK_Jurisdiction PRIMARY KEY
);
INSERT dbo.Jurisdiction(Name) VALUES
(N'Alameda'),(N'Alpine'),(N'Amador'),(N'Butte'),(N'Calaveras'),(N'Colusa'),(N'Contra Costa'),(N'Del Norte'),
(N'El Dorado'),(N'Fresno'),(N'Glenn'),(N'Humboldt'),(N'Imperial'),(N'Inyo'),(N'Kern'),(N'Kings'),(N'Lake'),
(N'Lassen'),(N'Los Angeles'),(N'Madera'),(N'Marin'),(N'Mariposa'),(N'Mendocino'),(N'Merced'),(N'Modoc'),
(N'Mono'),(N'Monterey'),(N'Napa'),(N'Nevada'),(N'Orange'),(N'Placer'),(N'Plumas'),(N'Riverside'),
(N'Sacramento'),(N'San Benito'),(N'San Bernardino'),(N'San Diego'),(N'San Francisco'),(N'San Joaquin'),
(N'San Luis Obispo'),(N'San Mateo'),(N'Santa Barbara'),(N'Santa Clara'),(N'Santa Cruz'),(N'Shasta'),(N'Sierra'),
(N'Siskiyou'),(N'Solano'),(N'Sonoma'),(N'Stanislaus'),(N'Sutter'),(N'Tehama'),(N'Trinity'),(N'Tulare'),
(N'Tuolumne'),(N'Ventura'),(N'Yolo'),(N'Yuba'),(N'Berkeley'),(N'Long Beach'),(N'Pasadena');

CREATE TABLE dbo.Intake (
    IntakeId bigint IDENTITY CONSTRAINT PK_Intake PRIMARY KEY,
    Facility nvarchar(150) COLLATE Latin1_General_100_BIN2 NULL,
    ControlId nvarchar(150) COLLATE Latin1_General_100_BIN2 NULL,
    ContentHash binary(32) NOT NULL,
    ReceivedAt datetime2(3) NOT NULL CONSTRAINT DF_Intake_ReceivedAt DEFAULT SYSUTCDATETIME(),
    RawMessage nvarchar(max) NOT NULL,
    AckCode char(2) NOT NULL CONSTRAINT CK_Intake_Ack CHECK (AckCode IN ('AA','AE','AR')),
    Ack nvarchar(max) NOT NULL
);
CREATE UNIQUE INDEX UX_Intake_SenderControl ON dbo.Intake(Facility, ControlId)
    WHERE Facility IS NOT NULL AND ControlId IS NOT NULL;
CREATE TABLE dbo.Report (
    IntakeId bigint NOT NULL CONSTRAINT PK_Report PRIMARY KEY REFERENCES dbo.Intake(IntakeId),
    County nvarchar(max) NOT NULL,
    City nvarchar(max) NOT NULL,
    Jurisdiction nvarchar(80) NULL REFERENCES dbo.Jurisdiction(Name),
    CanonicalJson nvarchar(max) NOT NULL CHECK (ISJSON(CanonicalJson) = 1),
    CanonicalXml xml NOT NULL
);
CREATE TABLE dbo.LabOrder (
    IntakeId bigint NOT NULL REFERENCES dbo.Report(IntakeId),
    OrderNumber int NOT NULL,
    Code nvarchar(200) NOT NULL,
    ReportedAt varchar(32) NULL,
    CONSTRAINT PK_LabOrder PRIMARY KEY (IntakeId, OrderNumber)
);
CREATE TABLE dbo.Observation (
    IntakeId bigint NOT NULL,
    OrderNumber int NOT NULL,
    ObservationNumber int NOT NULL,
    Code nvarchar(200) NOT NULL,
    Status nvarchar(32) NOT NULL,
    ObservedAt varchar(32) NOT NULL,
    CONSTRAINT PK_Observation PRIMARY KEY (IntakeId, OrderNumber, ObservationNumber),
    CONSTRAINT FK_Observation_Order FOREIGN KEY (IntakeId, OrderNumber) REFERENCES dbo.LabOrder(IntakeId, OrderNumber)
);
CREATE TABLE dbo.ObservationValue (
    IntakeId bigint NOT NULL,
    OrderNumber int NOT NULL,
    ObservationNumber int NOT NULL,
    ValueNumber int NOT NULL,
    Result nvarchar(max) NOT NULL,
    CONSTRAINT PK_ObservationValue PRIMARY KEY (IntakeId, OrderNumber, ObservationNumber, ValueNumber),
    CONSTRAINT FK_ObservationValue_Observation FOREIGN KEY (IntakeId, OrderNumber, ObservationNumber)
        REFERENCES dbo.Observation(IntakeId, OrderNumber, ObservationNumber)
);
CREATE TABLE dbo.DeadLetter (
    DeadLetterId bigint IDENTITY CONSTRAINT PK_DeadLetter PRIMARY KEY,
    IntakeId bigint NOT NULL REFERENCES dbo.Intake(IntakeId),
    Reason varchar(32) NOT NULL,
    ConflictHash binary(32) NULL,
    ConflictMessage nvarchar(max) NULL,
    ConflictAck nvarchar(max) NULL,
    Attempts int NOT NULL CONSTRAINT DF_DeadLetter_Attempts DEFAULT 1,
    CreatedAt datetime2(3) NOT NULL CONSTRAINT DF_DeadLetter_CreatedAt DEFAULT SYSUTCDATETIME(),
    LastAttemptAt datetime2(3) NOT NULL CONSTRAINT DF_DeadLetter_LastAttemptAt DEFAULT SYSUTCDATETIME(),
    ResolvedAt datetime2(3) NULL
);
CREATE UNIQUE INDEX UX_DeadLetter_Intake ON dbo.DeadLetter(IntakeId) WHERE ConflictHash IS NULL;
CREATE UNIQUE INDEX UX_DeadLetter_Conflict ON dbo.DeadLetter(IntakeId, ConflictHash) WHERE ConflictHash IS NOT NULL;
CREATE TABLE dbo.AuditEvent (
    AuditId bigint IDENTITY CONSTRAINT PK_AuditEvent PRIMARY KEY,
    EventAt datetime2(3) NOT NULL CONSTRAINT DF_AuditEvent_EventAt DEFAULT SYSUTCDATETIME(),
    Actor sysname NOT NULL CONSTRAINT DF_AuditEvent_Actor DEFAULT ORIGINAL_LOGIN(),
    ActionName nvarchar(100) NOT NULL,
    EntityId bigint NULL,
    Details nvarchar(512) NULL
);

CREATE TABLE dbo.ReferenceLoad (
    LoadId uniqueidentifier NOT NULL CONSTRAINT PK_ReferenceLoad PRIMARY KEY,
    Source nvarchar(300) NOT NULL,
    StartedAt datetime2(3) NOT NULL CONSTRAINT DF_ReferenceLoad_StartedAt DEFAULT SYSUTCDATETIME(),
    PublishedAt datetime2(3) NULL,
    ValidRows int NULL,
    QuarantinedRows int NULL
);
CREATE TABLE dbo.ReferenceStage (
    StageId bigint IDENTITY CONSTRAINT PK_ReferenceStage PRIMARY KEY,
    LoadId uniqueidentifier NOT NULL REFERENCES dbo.ReferenceLoad(LoadId),
    Disease nvarchar(max) NULL, ReportYear nvarchar(max) NULL, PeriodStart nvarchar(max) NULL,
    PeriodEnd nvarchar(max) NULL, DateType nvarchar(max) NULL, AsOfDate nvarchar(max) NULL,
    Location nvarchar(max) NULL, LocationLevel nvarchar(max) NULL, Metric nvarchar(max) NULL,
    MetricValue nvarchar(max) NULL, Annotation nvarchar(max) NULL, StratId nvarchar(max) NULL,
    StratValue nvarchar(max) NULL, ParseError nvarchar(150) NULL
);
CREATE INDEX IX_ReferenceStage_Load ON dbo.ReferenceStage(LoadId, StageId);
CREATE TABLE dbo.ReferenceQuarantine (
    StageId bigint NOT NULL CONSTRAINT PK_ReferenceQuarantine PRIMARY KEY REFERENCES dbo.ReferenceStage(StageId),
    Reason nvarchar(150) NOT NULL
);
CREATE TABLE dbo.ReferenceCount (
    ReferenceCountId bigint IDENTITY CONSTRAINT PK_ReferenceCount PRIMARY KEY,
    LoadId uniqueidentifier NOT NULL REFERENCES dbo.ReferenceLoad(LoadId),
    Disease nvarchar(100) NOT NULL, ReportYear smallint NOT NULL, PeriodStart date NOT NULL,
    PeriodEnd date NOT NULL, DateType varchar(10) NOT NULL, AsOfDate date NOT NULL,
    Location nvarchar(100) NOT NULL, LocationLevel varchar(10) NOT NULL, Metric varchar(40) NOT NULL,
    MetricValue int NULL, Annotation tinyint NULL, StratId nvarchar(40) NOT NULL, StratValue nvarchar(40) NOT NULL
);
CREATE TABLE dbo.ReferenceCurrent (
    Singleton bit NOT NULL CONSTRAINT PK_ReferenceCurrent PRIMARY KEY CHECK (Singleton = 1),
    LoadId uniqueidentifier NOT NULL REFERENCES dbo.ReferenceLoad(LoadId)
);
