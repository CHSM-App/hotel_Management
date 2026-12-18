-- Accounts controls: recorded money is never altered; corrections get their own
-- dated entry. Additive only.
-- Remember: the same change must also land in src/config/schema.sql.

-- track_balance = 1: this bill's money is reconciled against its total, and if
-- it is voided the money already taken stays in the books. Existing bills get 0
-- (older rules let a voided bill be raised again, so counting its money now
-- would count it twice); every bill from here on gets 1.
IF COL_LENGTH('dbo.invoices', 'track_balance') IS NULL
BEGIN
    EXEC('ALTER TABLE dbo.invoices ADD track_balance BIT NOT NULL CONSTRAINT df_invoices_track_old DEFAULT 0');
    EXEC('ALTER TABLE dbo.invoices DROP CONSTRAINT df_invoices_track_old');
    EXEC('ALTER TABLE dbo.invoices ADD CONSTRAINT df_invoices_track DEFAULT 1 FOR track_balance');
END

-- A voided bar bill stays on file; its payments stay in the money books.
IF COL_LENGTH('dbo.bar_bills', 'voided_at') IS NULL
    EXEC('ALTER TABLE dbo.bar_bills ADD voided_at DATETIMEOFFSET NULL, void_reason NVARCHAR(200) NULL');

-- Money paid back to (OUT) or collected from (IN) a guest after a bill was raised.
IF OBJECT_ID('dbo.acc_guest_payments', 'U') IS NULL
    EXEC('CREATE TABLE dbo.acc_guest_payments (
        id          BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        lodge_id    BIGINT NOT NULL REFERENCES dbo.lodges(id),
        invoice_id  BIGINT NULL REFERENCES dbo.invoices(id),
        bar_bill_id BIGINT NULL,
        direction   NVARCHAR(3) NOT NULL CONSTRAINT ck_acc_guest_payments_direction CHECK (direction IN (''IN'', ''OUT'')),
        amount      DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_guest_payments_amount CHECK (amount > 0),
        method      NVARCHAR(20) NOT NULL,
        reference   NVARCHAR(80) NULL,
        pay_date    DATE NOT NULL,
        note        NVARCHAR(200) NULL,
        created_by  BIGINT NULL,
        created_at  DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_guest_payments_created DEFAULT SYSDATETIMEOFFSET()
    )');

-- Month closing: nothing dated on or before this day can be changed.
IF COL_LENGTH('dbo.lodges', 'books_locked_until') IS NULL
    EXEC('ALTER TABLE dbo.lodges ADD books_locked_until DATE NULL');

-- What a deleted expense, income entry or payment said.
IF OBJECT_ID('dbo.acc_deleted_records', 'U') IS NULL
    EXEC('CREATE TABLE dbo.acc_deleted_records (
        id         BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        lodge_id   BIGINT NOT NULL REFERENCES dbo.lodges(id),
        kind       NVARCHAR(20) NOT NULL,
        record_id  BIGINT NOT NULL,
        snapshot   NVARCHAR(MAX) NOT NULL,
        deleted_at DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_deleted_records_at DEFAULT SYSDATETIMEOFFSET()
    )');

-- Payroll: rehire date, earlier salary rates, and settling an advance without salary.
IF COL_LENGTH('dbo.acc_employees', 'rejoined_date') IS NULL
    EXEC('ALTER TABLE dbo.acc_employees ADD rejoined_date DATE NULL, salary_history NVARCHAR(MAX) NULL');

IF COL_LENGTH('dbo.acc_salary_advances', 'settled_amount') IS NULL
    EXEC('ALTER TABLE dbo.acc_salary_advances ADD
        settled_amount DECIMAL(12,2) NOT NULL CONSTRAINT df_acc_salary_advances_settled DEFAULT 0,
        settled_kind NVARCHAR(10) NULL, settled_date DATE NULL, settled_method NVARCHAR(20) NULL');
GO
