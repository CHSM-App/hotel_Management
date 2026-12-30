-- 201_ota_booking_details.sql
--
-- What an online platform sends with a booking that was being thrown away: the
-- meal plan the rate plan carries (breakfast or not), the guest's email and
-- address, when it was booked, and the tax figures the platform reported.
-- Kept as sent. Nothing here is used to price or bill the stay.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.bookings', 'meal_plan') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD meal_plan NVARCHAR(10) NULL, guest_email NVARCHAR(200) NULL, guest_address NVARCHAR(500) NULL, ota_booked_on NVARCHAR(30) NULL, ota_tax DECIMAL(10,2) NULL, ota_tcs DECIMAL(10,2) NULL, ota_tds DECIMAL(10,2) NULL');
GO
