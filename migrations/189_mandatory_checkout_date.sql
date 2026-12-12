-- Mandatory check-out date (189). Reverses the open-ended stays of migration 177: every booking and every
-- room has a real check-out date again (check_out_date NOT NULL), as before 177.
-- Backfill (first run only), for any stay still open when this runs:
--   a guest still in the room -> tomorrow (IST), or check-in + 1 if that is later
--   anything else             -> check-in + 1
-- These rows keep their stored total (open stays carried 0 until check-out), so price them by hand.
-- Remember: the same change must also land in src/config/schema.sql.
IF EXISTS (SELECT 1 FROM dbo.booking_rooms WHERE check_out_date IS NULL)
BEGIN
    DECLARE @tomorrow DATE = DATEADD(DAY, 1, CAST(SYSDATETIMEOFFSET() AT TIME ZONE 'India Standard Time' AS DATE));
    UPDATE dbo.booking_rooms
    SET check_out_date = CASE WHEN @tomorrow > DATEADD(DAY, 1, check_in_date) THEN @tomorrow ELSE DATEADD(DAY, 1, check_in_date) END
    WHERE check_out_date IS NULL AND status = 'CHECKED_IN';

    UPDATE dbo.booking_rooms SET check_out_date = DATEADD(DAY, 1, check_in_date) WHERE check_out_date IS NULL;
END
GO

IF EXISTS (SELECT 1 FROM dbo.bookings WHERE check_out_date IS NULL)
    UPDATE b
    SET check_out_date = COALESCE((SELECT MAX(br.check_out_date) FROM dbo.booking_rooms br WHERE br.booking_id = b.id AND br.status <> 'CANCELLED'),
                                  DATEADD(DAY, 1, b.check_in_date))
    FROM dbo.bookings b
    WHERE b.check_out_date IS NULL;
GO

-- SQL Server refuses to change a column's nullability while an index or CHECK constraint uses it
-- ("one or more objects access this column"), so those are dropped first and put back unchanged.
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.bookings') AND name = 'check_out_date' AND is_nullable = 1)
BEGIN
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bookings_room_dates' AND object_id = OBJECT_ID('dbo.bookings'))
        DROP INDEX ix_bookings_room_dates ON dbo.bookings;
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_bookings_bed_dates' AND object_id = OBJECT_ID('dbo.bookings'))
        DROP INDEX ix_bookings_bed_dates ON dbo.bookings;
    IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_bookings_dates' AND parent_object_id = OBJECT_ID('dbo.bookings'))
        ALTER TABLE dbo.bookings DROP CONSTRAINT ck_bookings_dates;

    ALTER TABLE dbo.bookings ALTER COLUMN check_out_date DATE NOT NULL;

    CREATE INDEX ix_bookings_room_dates ON dbo.bookings(room_id, check_in_date, check_out_date);
    CREATE INDEX ix_bookings_bed_dates ON dbo.bookings(bed_id, check_in_date, check_out_date) WHERE bed_id IS NOT NULL;
    ALTER TABLE dbo.bookings ADD CONSTRAINT ck_bookings_dates CHECK (check_out_date > check_in_date);
END
GO

IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.booking_rooms') AND name = 'check_out_date' AND is_nullable = 1)
BEGIN
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_booking_rooms_room_dates' AND object_id = OBJECT_ID('dbo.booking_rooms'))
        DROP INDEX ix_booking_rooms_room_dates ON dbo.booking_rooms;
    IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_booking_rooms_dates' AND parent_object_id = OBJECT_ID('dbo.booking_rooms'))
        ALTER TABLE dbo.booking_rooms DROP CONSTRAINT ck_booking_rooms_dates;

    ALTER TABLE dbo.booking_rooms ALTER COLUMN check_out_date DATE NOT NULL;

    CREATE INDEX ix_booking_rooms_room_dates ON dbo.booking_rooms(room_id, check_in_date, check_out_date);
    ALTER TABLE dbo.booking_rooms ADD CONSTRAINT ck_booking_rooms_dates CHECK (check_out_date > check_in_date);
END
GO
