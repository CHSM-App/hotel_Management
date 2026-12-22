-- 205_cancel_log_and_floor_plan.sql
--
-- A record of every dish taken off a restaurant order: who, when, why, how far
-- it had got, and what became of the food (outcome NULL = still on hold).
-- Plus where each table stands on the floor plan (percent of the room).
-- schema.sql carries the same change.

IF OBJECT_ID('dbo.food_cancel_log', 'U') IS NULL
CREATE TABLE dbo.food_cancel_log (
    id              BIGINT IDENTITY(1,1) PRIMARY KEY,
    lodge_id        BIGINT NOT NULL REFERENCES dbo.lodges(id),
    order_id        BIGINT NOT NULL REFERENCES dbo.food_orders(id),
    order_number    INT NOT NULL,
    where_label     NVARCHAR(60) NOT NULL,
    menu_item_id    BIGINT NULL,
    portion_id      BIGINT NULL,
    item_name       NVARCHAR(150) NOT NULL,
    quantity        INT NOT NULL,
    amount          DECIMAL(10,2) NOT NULL,
    kind            NVARCHAR(10) NOT NULL,
    stage           NVARCHAR(10) NOT NULL,
    stock_used      BIT NOT NULL DEFAULT 0,
    reason          NVARCHAR(200) NULL,
    cancelled_by    BIGINT NULL REFERENCES dbo.users(id),
    cancelled_at    DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET(),
    outcome         NVARCHAR(20) NULL,
    outcome_note    NVARCHAR(200) NULL,
    outcome_order   INT NULL,
    settled_by      BIGINT NULL REFERENCES dbo.users(id),
    settled_at      DATETIMEOFFSET NULL
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_food_cancel_log_lodge' AND object_id = OBJECT_ID('dbo.food_cancel_log'))
CREATE INDEX ix_food_cancel_log_lodge ON dbo.food_cancel_log(lodge_id, cancelled_at);
GO

IF COL_LENGTH('dbo.dining_tables', 'pos_x') IS NULL
    EXEC('ALTER TABLE dbo.dining_tables ADD pos_x INT NULL, pos_y INT NULL');
GO
