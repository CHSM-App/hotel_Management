-- Free-text extra room charges ("Extra 1 hour", "Extra bed") the desk adds at
-- billing. A JSON array of {label, amount} snapshotted on the invoice; the amount
-- is also carried inside room_subtotal (taxed as part of the room supply).
IF COL_LENGTH('dbo.invoices', 'extra_charges') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD extra_charges NVARCHAR(MAX) NULL');
