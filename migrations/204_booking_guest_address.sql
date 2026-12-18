-- An additional guest's postal address, same as the primary guest's
-- dbo.bookings.guest_address. Optional. Also in schema.sql.
IF OBJECT_ID('dbo.booking_guests', 'U') IS NOT NULL AND COL_LENGTH('dbo.booking_guests', 'address') IS NULL
    ALTER TABLE dbo.booking_guests ADD address NVARCHAR(500) NULL;
