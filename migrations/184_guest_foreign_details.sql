-- Form C: the extra particulars Indian law asks for when a foreign national stays
-- (Foreigners Act 1946 / Registration of Foreigners Rules 1992), reported to FRRO within
-- 24h. One row per foreign guest of a stay; booking_guest_id NULL = the booking's primary
-- guest. Also in schema.sql.
IF OBJECT_ID('dbo.guest_foreign_details', 'U') IS NULL
CREATE TABLE dbo.guest_foreign_details (
    id                    BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id              BIGINT NOT NULL REFERENCES dbo.lodges(id),
    booking_id            BIGINT NOT NULL REFERENCES dbo.bookings(id),
    booking_guest_id      BIGINT NULL REFERENCES dbo.booking_guests(id),
    nationality           NVARCHAR(80)  NOT NULL,
    date_of_birth         DATE          NULL,
    gender                NVARCHAR(10)  NULL,
    home_address          NVARCHAR(400) NULL,
    passport_no           NVARCHAR(30)  NOT NULL,
    passport_issue_place  NVARCHAR(80)  NULL,
    passport_issue_date   DATE          NULL,
    passport_expiry       DATE          NULL,
    visa_no               NVARCHAR(30)  NULL,
    visa_type             NVARCHAR(40)  NULL,
    visa_issue_place      NVARCHAR(80)  NULL,
    visa_issue_date       DATE          NULL,
    visa_expiry           DATE          NULL,
    arrived_from          NVARCHAR(120) NULL,
    arrival_date_india    DATE          NULL,
    arrival_port          NVARCHAR(80)  NULL,
    next_destination      NVARCHAR(120) NULL,
    purpose_of_visit      NVARCHAR(120) NULL,
    created_at            DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_guest_foreign_booking' AND object_id = OBJECT_ID('dbo.guest_foreign_details'))
CREATE INDEX ix_guest_foreign_booking ON dbo.guest_foreign_details(booking_id);
GO
