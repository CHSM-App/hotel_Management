-- Staff salaries (186): employees, monthly salary sheet, advances.
--
-- acc_employees is everyone on payroll. user_id links a person who also logs in (dbo.users); staff
-- without a login (cooks, housekeeping) simply have it NULL.
-- acc_salary_entries is one row per employee per month: base + bonus - deductions - advance recovered = net.
-- acc_salary_advances is money handed over ahead of salary; recovered through a month's entry.
--
-- Nothing here is a second set of books. Paying a salary or giving an advance writes an ordinary
-- expense (category "Staff Salaries") with its payment, so Expenses, Money Out and Profit & Loss
-- count it once. expenses.salary_entry_id / salary_advance_id mark those rows (same idea as
-- expenses.laundry_order_id, migration 135) and the unique indexes stop one salary or advance being
-- booked twice.
-- Remember: the same change must also land in src/config/schema.sql.

IF OBJECT_ID('dbo.acc_employees', 'U') IS NULL
CREATE TABLE dbo.acc_employees (
    id             BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    user_id        BIGINT NULL REFERENCES dbo.users(id),
    name           NVARCHAR(150) NOT NULL,
    designation    NVARCHAR(80) NULL,
    phone          NVARCHAR(20) NULL,
    monthly_salary DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_employees_salary DEFAULT 0
        CONSTRAINT ck_acc_employees_salary CHECK (monthly_salary >= 0),
    joining_date   DATE NULL,
    is_active      BIT NOT NULL CONSTRAINT df_acc_employees_active DEFAULT 1,
    notes          NVARCHAR(300) NULL,
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_employees_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_employees_updated DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_acc_employees_user' AND object_id = OBJECT_ID('dbo.acc_employees'))
    EXEC('CREATE UNIQUE INDEX uq_acc_employees_user ON dbo.acc_employees(lodge_id, user_id) WHERE user_id IS NOT NULL');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_acc_employees_lodge' AND object_id = OBJECT_ID('dbo.acc_employees'))
    EXEC('CREATE INDEX ix_acc_employees_lodge ON dbo.acc_employees(lodge_id, is_active)');
GO

IF OBJECT_ID('dbo.acc_salary_entries', 'U') IS NULL
CREATE TABLE dbo.acc_salary_entries (
    id                BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id          BIGINT NOT NULL REFERENCES dbo.lodges(id),
    employee_id       BIGINT NOT NULL REFERENCES dbo.acc_employees(id),
    -- First day of the month this salary is for.
    period            DATE NOT NULL,
    base_salary       DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_salary_entries_base CHECK (base_salary >= 0),
    bonus             DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_salary_entries_bonus DEFAULT 0
        CONSTRAINT ck_acc_salary_entries_bonus CHECK (bonus >= 0),
    deductions        DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_salary_entries_ded DEFAULT 0
        CONSTRAINT ck_acc_salary_entries_ded CHECK (deductions >= 0),
    advance_recovered DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_salary_entries_rec DEFAULT 0
        CONSTRAINT ck_acc_salary_entries_rec CHECK (advance_recovered >= 0),
    net_amount        DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_salary_entries_net CHECK (net_amount >= 0),
    notes             NVARCHAR(300) NULL,
    created_at        DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_salary_entries_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at        DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_salary_entries_updated DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_acc_salary_entries_period' AND object_id = OBJECT_ID('dbo.acc_salary_entries'))
    EXEC('CREATE UNIQUE INDEX uq_acc_salary_entries_period ON dbo.acc_salary_entries(lodge_id, employee_id, period)');
GO

IF OBJECT_ID('dbo.acc_salary_advances', 'U') IS NULL
CREATE TABLE dbo.acc_salary_advances (
    id           BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    employee_id  BIGINT NOT NULL REFERENCES dbo.acc_employees(id),
    advance_date DATE NOT NULL,
    amount       DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_salary_advances_amount CHECK (amount > 0),
    reason       NVARCHAR(200) NULL,
    created_by   BIGINT NULL,
    created_at   DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_salary_advances_created DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_acc_salary_advances_employee' AND object_id = OBJECT_ID('dbo.acc_salary_advances'))
    EXEC('CREATE INDEX ix_acc_salary_advances_employee ON dbo.acc_salary_advances(lodge_id, employee_id)');
GO

-- The expense a salary or an advance was booked as.
IF COL_LENGTH('dbo.expenses', 'salary_entry_id') IS NULL
    EXEC('ALTER TABLE dbo.expenses ADD salary_entry_id BIGINT NULL REFERENCES dbo.acc_salary_entries(id)');
GO
IF COL_LENGTH('dbo.expenses', 'salary_advance_id') IS NULL
    EXEC('ALTER TABLE dbo.expenses ADD salary_advance_id BIGINT NULL REFERENCES dbo.acc_salary_advances(id)');
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_expenses_salary_entry' AND object_id = OBJECT_ID('dbo.expenses'))
    EXEC('CREATE UNIQUE INDEX uq_expenses_salary_entry ON dbo.expenses(salary_entry_id) WHERE salary_entry_id IS NOT NULL');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_expenses_salary_advance' AND object_id = OBJECT_ID('dbo.expenses'))
    EXEC('CREATE UNIQUE INDEX uq_expenses_salary_advance ON dbo.expenses(salary_advance_id) WHERE salary_advance_id IS NOT NULL');
GO
