-- 203_ota_payouts.sql
--
-- When a platform pays the property for a stay the guest paid online: how much
-- arrived (net of commission and tax), when and how. One payout per booking; a
-- single bank transfer covering several is the same date and reference on each.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.bookings', 'ota_payout_amount') IS NULL
    EXEC('ALTER TABLE dbo.bookings ADD ota_payout_amount DECIMAL(10,2) NULL, ota_payout_date DATE NULL, ota_payout_method NVARCHAR(20) NULL, ota_payout_reference NVARCHAR(80) NULL');
GO
