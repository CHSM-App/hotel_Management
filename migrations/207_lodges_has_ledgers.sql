-- Ledgers & accounts becomes its own add-on, separate from Expenses: a property flag
-- (lodges.has_ledgers) plus the ledgers.manage role permission.
--
-- Everything starts switched off: no property has it and no role holds the
-- permission until an admin turns it on and an owner grants it.
--
-- Remember: the same change must also land in src/config/schema.sql.

IF COL_LENGTH('dbo.lodges', 'has_ledgers') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.lodges ADD has_ledgers BIT NOT NULL CONSTRAINT df_lodges_has_ledgers DEFAULT 0');
END
GO
