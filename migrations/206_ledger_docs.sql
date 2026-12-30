-- 206_ledger_docs.sql
--
-- "Ledgers & accounts": a standalone double-entry voucher book. Only the raw
-- vouchers (kind 'voucher') and the cash/bank setup (kind 'config') are stored,
-- as JSON; every ledger is recomputed from them in the browser.
-- schema.sql carries the same change.

IF OBJECT_ID('dbo.ledger_docs', 'U') IS NULL
CREATE TABLE dbo.ledger_docs (
    lodge_id   BIGINT NOT NULL REFERENCES dbo.lodges(id),
    kind       NVARCHAR(10) NOT NULL,
    doc_id     NVARCHAR(40) NOT NULL,
    data       NVARCHAR(MAX) NOT NULL,
    updated_at DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    CONSTRAINT pk_ledger_docs PRIMARY KEY (lodge_id, kind, doc_id)
);
GO
