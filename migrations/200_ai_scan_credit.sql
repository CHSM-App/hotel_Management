-- 200_ai_scan_credit.sql
--
-- AI ID scan credit per property, counted in Claude tokens (input + output, as
-- the API reports them in `usage` and as ai_scan_log already stores them).
-- ai_scan_credits is the total ever granted; "add credit" = raise it. Used is
-- the lifetime SUM of ai_scan_log tokens, so a top-up never needs a reset.
-- 0 = no credit: a property with the AI scan switch on but no credit is blocked.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.lodge_settings', 'ai_scan_credits') IS NULL
    EXEC('ALTER TABLE dbo.lodge_settings ADD ai_scan_credits BIGINT NOT NULL CONSTRAINT df_lodge_settings_ai_scan_credits DEFAULT 0');
GO
