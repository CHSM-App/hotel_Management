-- 188 — account_deletion_requests: what the public /delete-account form stores.
IF OBJECT_ID('dbo.account_deletion_requests', 'U') IS NULL
CREATE TABLE dbo.account_deletion_requests (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    reference_code NVARCHAR(16) NOT NULL,
    name           NVARCHAR(120) NOT NULL,
    phone          NVARCHAR(20) NOT NULL,
    email          NVARCHAR(200) NULL,
    reason         NVARCHAR(1000) NULL,
    status         NVARCHAR(12) NOT NULL CONSTRAINT df_account_deletion_status DEFAULT 'PENDING'
                   CONSTRAINT ck_account_deletion_status CHECK (status IN ('PENDING', 'VERIFIED', 'COMPLETED', 'REJECTED')),
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_account_deletion_created DEFAULT SYSDATETIMEOFFSET(),
    handled_at     DATETIMEOFFSET NULL,
    handled_note   NVARCHAR(500) NULL
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_account_deletion_ref' AND object_id = OBJECT_ID('dbo.account_deletion_requests'))
    EXEC('CREATE UNIQUE INDEX uq_account_deletion_ref ON dbo.account_deletion_requests(reference_code)');
GO
