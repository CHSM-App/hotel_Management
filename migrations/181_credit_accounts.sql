-- Credit bills (181): any bill — room, restaurant, bar or event — can be settled fully or partly "on
-- credit" and collected later. Credit is NOT a payment method: payment_lines / bar_bill_payments keep
-- recording only real money, so the cash-collections reports stay correct. The unpaid part is a
-- receivable, tracked here against a customer (name and phone).
-- Invariant enforced by the services: money collected + credit_amount = amount owed on every bill.
-- Remember: the same change must also land in src/config/schema.sql.

IF OBJECT_ID('dbo.credit_parties', 'U') IS NULL
CREATE TABLE dbo.credit_parties (
    id                  BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id            BIGINT NOT NULL REFERENCES dbo.lodges(id),
    name                NVARCHAR(150) NOT NULL,
    phone               NVARCHAR(20) NOT NULL,
    default_credit_days INT NOT NULL CONSTRAINT df_credit_parties_days DEFAULT 0,
    notes               NVARCHAR(500) NULL,
    customer_id         BIGINT NULL REFERENCES dbo.customers(id),
    is_active           BIT NOT NULL CONSTRAINT df_credit_parties_active DEFAULT 1,
    created_by          BIGINT NULL,
    created_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_parties_created DEFAULT SYSDATETIMEOFFSET(),
    updated_at          DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_parties_updated DEFAULT SYSDATETIMEOFFSET()
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_credit_parties_phone' AND object_id = OBJECT_ID('dbo.credit_parties'))
    EXEC('CREATE UNIQUE INDEX uq_credit_parties_phone ON dbo.credit_parties(lodge_id, phone) WHERE phone IS NOT NULL');
GO

-- One row per credit portion of a bill: exactly one of invoice_id / bar_bill_id.
IF OBJECT_ID('dbo.credit_entries', 'U') IS NULL
CREATE TABLE dbo.credit_entries (
    id           BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    party_id     BIGINT NOT NULL REFERENCES dbo.credit_parties(id),
    source_type  NVARCHAR(10) NOT NULL CONSTRAINT ck_credit_entries_source CHECK (source_type IN ('ROOM', 'FOOD', 'EVENT', 'BAR', 'SERVICE')),
    invoice_id   BIGINT NULL REFERENCES dbo.invoices(id),
    bar_bill_id  BIGINT NULL REFERENCES dbo.bar_bills(id),
    amount       DECIMAL(10,2) NOT NULL CONSTRAINT ck_credit_entries_amount CHECK (amount > 0),
    paid_amount  DECIMAL(10,2) NOT NULL CONSTRAINT df_credit_entries_paid DEFAULT 0,
    due_date     DATE NULL,
    status       NVARCHAR(10) NOT NULL CONSTRAINT df_credit_entries_status DEFAULT 'OPEN'
                 CONSTRAINT ck_credit_entries_status CHECK (status IN ('OPEN', 'PARTIAL', 'SETTLED', 'VOID')),
    created_by   BIGINT NULL,
    created_at   DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_entries_created DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT ck_credit_entries_one_bill CHECK (
        (invoice_id IS NOT NULL AND bar_bill_id IS NULL) OR (invoice_id IS NULL AND bar_bill_id IS NOT NULL)),
    CONSTRAINT ck_credit_entries_paid CHECK (paid_amount >= 0 AND paid_amount <= amount)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_credit_entries_party' AND object_id = OBJECT_ID('dbo.credit_entries'))
    EXEC('CREATE INDEX ix_credit_entries_party ON dbo.credit_entries(lodge_id, party_id, status) INCLUDE (amount, paid_amount, due_date)');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_credit_entries_invoice' AND object_id = OBJECT_ID('dbo.credit_entries'))
    EXEC('CREATE UNIQUE INDEX uq_credit_entries_invoice ON dbo.credit_entries(invoice_id) WHERE invoice_id IS NOT NULL AND status <> ''VOID''');
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_credit_entries_bar_bill' AND object_id = OBJECT_ID('dbo.credit_entries'))
    EXEC('CREATE UNIQUE INDEX uq_credit_entries_bar_bill ON dbo.credit_entries(bar_bill_id) WHERE bar_bill_id IS NOT NULL AND status <> ''VOID''');
GO

-- Money received later against a party's credit.
IF OBJECT_ID('dbo.credit_receipts', 'U') IS NULL
CREATE TABLE dbo.credit_receipts (
    id             BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    party_id       BIGINT NOT NULL REFERENCES dbo.credit_parties(id),
    receipt_number NVARCHAR(30) NOT NULL,
    amount         DECIMAL(10,2) NOT NULL CONSTRAINT ck_credit_receipts_amount CHECK (amount > 0),
    method         NVARCHAR(20) NOT NULL CONSTRAINT ck_credit_receipts_method CHECK (method IN ('CASH', 'UPI', 'CARD', 'CHEQUE', 'BANK_TRANSFER')),
    reference      NVARCHAR(64) NULL,
    received_at    DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_receipts_received DEFAULT SYSDATETIMEOFFSET(),
    notes          NVARCHAR(300) NULL,
    status         NVARCHAR(10) NOT NULL CONSTRAINT df_credit_receipts_status DEFAULT 'ACTIVE'
                   CONSTRAINT ck_credit_receipts_status CHECK (status IN ('ACTIVE', 'VOID')),
    void_reason    NVARCHAR(200) NULL,
    voided_at      DATETIMEOFFSET NULL,
    created_by     BIGINT NULL,
    created_at     DATETIMEOFFSET NOT NULL CONSTRAINT df_credit_receipts_created DEFAULT SYSDATETIMEOFFSET()
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'uq_credit_receipts_number' AND object_id = OBJECT_ID('dbo.credit_receipts'))
    EXEC('CREATE UNIQUE INDEX uq_credit_receipts_number ON dbo.credit_receipts(lodge_id, receipt_number)');
GO

IF OBJECT_ID('dbo.credit_receipt_allocations', 'U') IS NULL
CREATE TABLE dbo.credit_receipt_allocations (
    id              BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    receipt_id      BIGINT NOT NULL REFERENCES dbo.credit_receipts(id),
    credit_entry_id BIGINT NOT NULL REFERENCES dbo.credit_entries(id),
    amount          DECIMAL(10,2) NOT NULL CONSTRAINT ck_credit_alloc_amount CHECK (amount > 0)
);
GO

-- What portion of each bill went on credit, and to whom.
IF COL_LENGTH('dbo.invoices', 'credit_amount') IS NULL
    EXEC('ALTER TABLE dbo.invoices ADD credit_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_invoices_credit_amount DEFAULT 0, credit_party_id BIGINT NULL');
GO
IF COL_LENGTH('dbo.bar_bills', 'credit_amount') IS NULL
    EXEC('ALTER TABLE dbo.bar_bills ADD credit_amount DECIMAL(10,2) NOT NULL CONSTRAINT df_bar_bills_credit_amount DEFAULT 0, credit_party_id BIGINT NULL');
GO

-- Credit permission: receive payments, manage parties, open the Credit page. Putting a bill on credit
-- needs only billing.manage. Applied to the untouched built-in roles; customised roles are left alone.
UPDATE dbo.roles
SET permissions = REPLACE(permissions, '"billing.manage"', '"billing.manage","credit.manage"')
WHERE lodge_id IS NULL AND role_key IN ('OWNER', 'ACCOUNTANT')
  AND permissions LIKE '%"billing.manage"%' AND permissions NOT LIKE '%"credit.manage"%';
GO
