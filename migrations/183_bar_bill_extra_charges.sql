-- Free-text extras on bar bills (JSON [{label, amount}]): carried inside subtotal and
-- taxed as drinks. Also in schema.sql. Follows 182, which added the same to invoices.
IF COL_LENGTH('dbo.bar_bills', 'extra_charges') IS NULL
    EXEC('ALTER TABLE dbo.bar_bills ADD extra_charges NVARCHAR(MAX) NULL');
