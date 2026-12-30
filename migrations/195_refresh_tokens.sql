-- 195_refresh_tokens.sql
--
-- Keeps the Flutter app signed in. The 8-hour access token stays as it is; the
-- app also gets a long random refresh token, stored here only as its SHA-256,
-- that buys a new access token. Each use moves expires_at 90 days out. Logout
-- deletes the row, and a password reset or change deletes all of a user's rows.
-- The web never gets one.
-- schema.sql carries the same change.
IF OBJECT_ID('dbo.refresh_tokens', 'U') IS NULL
CREATE TABLE dbo.refresh_tokens (
    token_hash  CHAR(64) NOT NULL PRIMARY KEY,
    user_id     BIGINT NOT NULL REFERENCES dbo.users(id) ON DELETE CASCADE,
    expires_at  DATETIMEOFFSET NOT NULL,
    created_at  DATETIMEOFFSET NOT NULL DEFAULT SYSDATETIMEOFFSET()
);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_refresh_tokens_user_id')
CREATE INDEX ix_refresh_tokens_user_id ON dbo.refresh_tokens (user_id);
GO
