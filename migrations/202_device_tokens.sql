-- 202_device_tokens.sql
--
-- FCM registration tokens, one row per installed app. A token belongs to the
-- device, so signing in as someone else on the same phone re-points the row
-- (unique on token) rather than adding a second one.
-- schema.sql carries the same change.

IF OBJECT_ID('dbo.device_tokens', 'U') IS NULL
    EXEC('CREATE TABLE dbo.device_tokens (
        id          BIGINT IDENTITY(1,1) PRIMARY KEY,
        lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
        user_id     BIGINT NOT NULL REFERENCES dbo.users(id),
        token       NVARCHAR(512) NOT NULL,
        platform    NVARCHAR(10) NOT NULL,
        updated_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
        CONSTRAINT uq_device_tokens_token UNIQUE (token)
    );
    CREATE INDEX ix_device_tokens_lodge ON dbo.device_tokens (lodge_id);');
GO
