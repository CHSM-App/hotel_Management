-- 196_menu_item_stock.sql
--
-- Optional piece counting for menu items (cold drink bottles, ice creams).
-- Off by default. Stock is keyed by size LABEL ('' for a dish with no sizes),
-- not portion id, because saving a dish's sizes replaces every portion id.
-- food_order_items.stock_id marks the lines that really took stock, so only
-- those are ever put back. It is deliberately not a foreign key.
-- schema.sql carries the same change.
IF COL_LENGTH('dbo.menu_items', 'track_stock') IS NULL
ALTER TABLE dbo.menu_items ADD track_stock BIT NOT NULL
    CONSTRAINT df_menu_items_track_stock DEFAULT 0;
GO

IF OBJECT_ID('dbo.menu_stock', 'U') IS NULL
CREATE TABLE dbo.menu_stock (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    item_id        BIGINT NOT NULL REFERENCES dbo.menu_items(id),
    portion_label  NVARCHAR(60) NOT NULL DEFAULT '',
    qty            INT NOT NULL DEFAULT 0
        CONSTRAINT ck_menu_stock_qty CHECK (qty >= 0),
    low_qty        INT NOT NULL DEFAULT 0,
    CONSTRAINT uq_menu_stock UNIQUE (item_id, portion_label)
);
GO

IF OBJECT_ID('dbo.menu_stock_movements', 'U') IS NULL
CREATE TABLE dbo.menu_stock_movements (
    id             BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id       BIGINT NOT NULL REFERENCES dbo.lodges(id),
    stock_id       BIGINT NOT NULL REFERENCES dbo.menu_stock(id),
    change_qty     INT NOT NULL,
    balance_after  INT NOT NULL,
    reason         NVARCHAR(12) NOT NULL
        CONSTRAINT ck_menu_stock_movements_reason CHECK (reason IN ('SALE', 'CANCEL', 'RETURN', 'PURCHASE', 'ADJUSTMENT')),
    order_id       BIGINT NULL,
    note           NVARCHAR(200) NULL,
    created_by     BIGINT NULL REFERENCES dbo.users(id),
    created_at     DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_menu_stock_movements_stock')
CREATE INDEX ix_menu_stock_movements_stock ON dbo.menu_stock_movements (stock_id, id DESC);
GO

IF COL_LENGTH('dbo.food_order_items', 'stock_id') IS NULL
ALTER TABLE dbo.food_order_items ADD stock_id BIGINT NULL;
GO
