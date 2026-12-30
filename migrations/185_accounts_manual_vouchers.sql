-- Accounts ledgers (185): manual vouchers.
--
-- The Accounts ledgers (sales, money in/out, expenses, GST) are read-only views over the tables the
-- app already writes. This table holds only what the app never saw: a sale made outside it, money
-- received or paid by hand. The ledger queries union ACTIVE rows in, flagged "Manual".
--
-- A voucher is never hard-deleted: cancelling sets status = CANCELLED with a reason, so the trail
-- stays. Numbered per lodge per type (MV-S-0001 / MV-R-0001 / MV-P-0001) from acc_voucher_counters.
-- Remember: the same change must also land in src/config/schema.sql.

IF OBJECT_ID('dbo.acc_voucher_counters', 'U') IS NULL
CREATE TABLE dbo.acc_voucher_counters (
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    voucher_type NVARCHAR(10) NOT NULL,
    next_number  INT NOT NULL CONSTRAINT df_acc_voucher_counters_next DEFAULT 1,
    CONSTRAINT pk_acc_voucher_counters PRIMARY KEY (lodge_id, voucher_type)
);
GO

IF OBJECT_ID('dbo.acc_manual_vouchers', 'U') IS NULL
CREATE TABLE dbo.acc_manual_vouchers (
    id             BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    voucher_type   NVARCHAR(10) NOT NULL
        CONSTRAINT ck_acc_manual_vouchers_type CHECK (voucher_type IN ('SALE', 'RECEIPT', 'PAYMENT')),
    voucher_no     NVARCHAR(20) NOT NULL,
    voucher_date   DATE NOT NULL,
    -- SALE: ROOM / EVENT / RESTAURANT / BAR / OTHER. RECEIPT / PAYMENT: a short label the user picks.
    category       NVARCHAR(40) NOT NULL,
    party_name     NVARCHAR(150) NULL,
    description    NVARCHAR(300) NULL,
    amount         DECIMAL(12,2) NOT NULL CONSTRAINT ck_acc_manual_vouchers_amount CHECK (amount > 0),
    -- GST (or other tax) inside amount, for a SALE. Informational; never feeds the GST summary report.
    tax_amount     DECIMAL(12,2) NULL,
    -- NULL only for a SALE left on credit (no money moved yet).
    payment_method NVARCHAR(20) NULL
        CONSTRAINT ck_acc_manual_vouchers_method
        CHECK (payment_method IS NULL OR payment_method IN ('CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER', 'WALLET', 'OTHER')),
    reference      NVARCHAR(80) NULL,
    status         NVARCHAR(10) NOT NULL CONSTRAINT df_acc_manual_vouchers_status DEFAULT 'ACTIVE'
        CONSTRAINT ck_acc_manual_vouchers_status CHECK (status IN ('ACTIVE', 'CANCELLED')),
    cancel_reason  NVARCHAR(200) NULL,
    cancelled_at   DATETIMEOFFSET NULL,
    created_by     BIGINT NULL,
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_manual_vouchers_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_acc_manual_vouchers_updated DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_acc_manual_vouchers_no' AND object_id = OBJECT_ID('dbo.acc_manual_vouchers'))
    EXEC('CREATE UNIQUE INDEX uq_acc_manual_vouchers_no ON dbo.acc_manual_vouchers(lodge_id, voucher_no)');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_acc_manual_vouchers_date' AND object_id = OBJECT_ID('dbo.acc_manual_vouchers'))
    EXEC('CREATE INDEX ix_acc_manual_vouchers_date ON dbo.acc_manual_vouchers(lodge_id, voucher_type, voucher_date)');
GO
