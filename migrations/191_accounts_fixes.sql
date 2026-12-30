-- Accounts fixes. Additive only: no existing value changes except the left_date backfill.
-- Remember: the same change must also land in src/config/schema.sql.

-- A manual sale left on credit is collected later: keep when and how the money came in,
-- so it counts on the day it was received and not on the day of the sale.
IF COL_LENGTH('dbo.acc_manual_vouchers', 'paid_date') IS NULL
    EXEC('ALTER TABLE dbo.acc_manual_vouchers ADD paid_date DATE NULL');
IF COL_LENGTH('dbo.acc_manual_vouchers', 'paid_method') IS NULL
    EXEC('ALTER TABLE dbo.acc_manual_vouchers ADD paid_method NVARCHAR(20) NULL');
IF COL_LENGTH('dbo.acc_manual_vouchers', 'paid_reference') IS NULL
    EXEC('ALTER TABLE dbo.acc_manual_vouchers ADD paid_reference NVARCHAR(80) NULL');

-- Earlier versions of an edited voucher, as a JSON array.
IF COL_LENGTH('dbo.acc_manual_vouchers', 'history') IS NULL
    EXEC('ALTER TABLE dbo.acc_manual_vouchers ADD history NVARCHAR(MAX) NULL');

-- When an employee left, so the months they worked keep showing them.
IF COL_LENGTH('dbo.acc_employees', 'left_date') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.acc_employees ADD left_date DATE NULL');
    EXEC('UPDATE dbo.acc_employees SET left_date = CAST(SWITCHOFFSET(updated_at, ''+05:30'') AS DATE) WHERE is_active = 0');
END
GO
