-- 198_ota_followups.sql
--
-- Follow-ups to the Aiosell channel manager (197):
--   * bookings.ota_prepaid_amount: what the guest already paid the OTA, so the
--     bill does not ask for it again. Not an advance: no receipt, not cash the
--     lodge holds (the OTA pays the lodge later, less its commission).
--   * channel_connections.last_error / last_error_at / last_error_count: why the
--     last push to Aiosell failed, shown on the Online bookings tab.
--   * channel_events can be marked RESOLVED once the desk has dealt with it.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.bookings', 'ota_prepaid_amount') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD ota_prepaid_amount DECIMAL(10,2) NULL');
GO

IF COL_LENGTH('dbo.channel_connections', 'last_error') IS NULL
    EXEC('ALTER TABLE dbo.channel_connections ADD last_error NVARCHAR(500) NULL, last_error_at DATETIMEOFFSET NULL, error_count INT NOT NULL CONSTRAINT df_channel_connections_errors DEFAULT 0');
GO

IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_channel_events_status')
    EXEC('ALTER TABLE dbo.channel_events DROP CONSTRAINT ck_channel_events_status');
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_channel_events_status')
    EXEC('ALTER TABLE dbo.channel_events ADD CONSTRAINT ck_channel_events_status CHECK (status IN (''APPLIED'', ''IGNORED'', ''FAILED'', ''NEEDS_ATTENTION'', ''RESOLVED''))');
GO
