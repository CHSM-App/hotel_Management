-- 197_channel_manager.sql
--
-- Aiosell channel manager, inbound side: OTA bookings arrive on a webhook and
-- become ordinary bookings. A lodge's Aiosell hotel code maps to the lodge,
-- each Aiosell room type maps to one of the lodge's room categories, and every
-- delivery is logged (card data stripped) so a repeat is recognised.
-- schema.sql carries the same change.

IF OBJECT_ID('dbo.channel_connections', 'U') IS NULL
CREATE TABLE dbo.channel_connections (
    lodge_id      BIGINT NOT NULL PRIMARY KEY REFERENCES dbo.lodges(id),
    hotel_code    NVARCHAR(100) NOT NULL,
    is_enabled    BIT NOT NULL CONSTRAINT df_channel_connections_enabled DEFAULT 1,
    last_sync_at  DATETIMEOFFSET NULL,
    created_at    DATETIMEOFFSET NOT NULL CONSTRAINT df_channel_connections_created DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT uq_channel_connections_hotel_code UNIQUE (hotel_code)
);
GO

IF OBJECT_ID('dbo.channel_room_maps', 'U') IS NULL
CREATE TABLE dbo.channel_room_maps (
    id                 BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id           BIGINT NOT NULL REFERENCES dbo.lodges(id),
    aiosell_room_code  NVARCHAR(100) NOT NULL,
    category_id        BIGINT NOT NULL REFERENCES dbo.room_categories(id),
    -- Comma-separated Aiosell rate plan codes this room type is sold under; the rate is pushed to each.
    rateplan_codes     NVARCHAR(500) NULL,
    CONSTRAINT uq_channel_room_maps UNIQUE (lodge_id, aiosell_room_code)
);
GO

IF OBJECT_ID('dbo.channel_events', 'U') IS NULL
CREATE TABLE dbo.channel_events (
    id                   BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id             BIGINT NULL REFERENCES dbo.lodges(id),
    hotel_code           NVARCHAR(100) NULL,
    channel              NVARCHAR(50) NULL,
    external_booking_id  NVARCHAR(100) NULL,
    action               NVARCHAR(20) NULL,
    payload              NVARCHAR(MAX) NULL
        CONSTRAINT ck_channel_events_payload CHECK (payload IS NULL OR ISJSON(payload) = 1),
    status               NVARCHAR(20) NOT NULL
        CONSTRAINT ck_channel_events_status CHECK (status IN ('APPLIED', 'IGNORED', 'FAILED', 'NEEDS_ATTENTION')),
    message              NVARCHAR(500) NULL,
    booking_id           BIGINT NULL REFERENCES dbo.bookings(id),
    received_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_channel_events_received DEFAULT SYSDATETIMEOFFSET()
);
GO

-- Date ranges whose stock or price changed and still have to be pushed to Aiosell.
IF OBJECT_ID('dbo.channel_push_queue', 'U') IS NULL
CREATE TABLE dbo.channel_push_queue (
    id          BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
    date_from   DATE NOT NULL,
    date_to     DATE NOT NULL,
    created_at  DATETIMEOFFSET NOT NULL CONSTRAINT df_channel_push_queue_created DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_channel_events_lodge_status' AND object_id = OBJECT_ID('dbo.channel_events'))
CREATE INDEX ix_channel_events_lodge_status ON dbo.channel_events (lodge_id, status, id DESC);
GO

IF COL_LENGTH('dbo.bookings', 'source') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD source NVARCHAR(10) NOT NULL CONSTRAINT df_bookings_source DEFAULT ''DIRECT''');
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_bookings_source')
    EXEC('ALTER TABLE dbo.bookings ADD CONSTRAINT ck_bookings_source CHECK (source IN (''DIRECT'', ''OTA''))');
GO
IF COL_LENGTH('dbo.bookings', 'channel') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD channel NVARCHAR(50) NULL, external_booking_id NVARCHAR(100) NULL, cm_booking_id NVARCHAR(100) NULL, pah BIT NULL, ota_commission DECIMAL(10,2) NULL, special_requests NVARCHAR(MAX) NULL');
GO

-- One OTA booking id per channel per lodge: a duplicate delivery cannot make a second stay.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ux_bookings_external' AND object_id = OBJECT_ID('dbo.bookings'))
    EXEC('CREATE UNIQUE INDEX ux_bookings_external ON dbo.bookings (lodge_id, channel, external_booking_id) WHERE external_booking_id IS NOT NULL');
GO
