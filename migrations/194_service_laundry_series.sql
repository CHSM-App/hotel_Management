-- 194_service_laundry_series.sql
--
-- Other-services bills and guest-laundry bills each get a number series of
-- their own, plain 1, 2, 3, apart from the room/stay/event run -- the same way
-- restaurant bills did in 169. invoices.number_series and the per-series
-- unique index already exist; only the counter's allowed types widen. A service
-- or laundry charge added to a room bill stays on that bill and its number.
-- Bills already issued keep the numbers they were printed with (MAIN).
-- schema.sql carries the same change.
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_invoice_series_type')
ALTER TABLE dbo.invoice_series DROP CONSTRAINT ck_invoice_series_type;
GO

IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_invoice_series_type')
ALTER TABLE dbo.invoice_series ADD CONSTRAINT ck_invoice_series_type
    CHECK (series_type IN ('GST', 'NON_GST', 'ADVANCE', 'FOOD', 'SERVICE', 'LAUNDRY'));
GO
