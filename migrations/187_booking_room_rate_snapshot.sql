-- booking_rooms.rate_snapshot (187): the room's base nightly rate when it was booked, so editing a
-- category's base_price only reaches bookings made afterwards. Pricing reads base_price_override,
-- then this, then the live category/dormitory price.
-- Backfill (first run only): the live rate, for stays not yet closed.
-- Remember: the same change must also land in src/config/schema.sql.

IF COL_LENGTH('dbo.booking_rooms', 'rate_snapshot') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.booking_rooms ADD rate_snapshot DECIMAL(10,2) NULL');
    EXEC('UPDATE br SET br.rate_snapshot = COALESCE(r.dormitory_price, c.base_price)
          FROM dbo.booking_rooms br
          JOIN dbo.rooms r ON r.id = br.room_id
          JOIN dbo.room_categories c ON c.id = r.category_id
          WHERE br.status IN (''BOOKED'', ''CHECKED_IN'')');
END
