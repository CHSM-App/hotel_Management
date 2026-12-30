-- 193_service_tokens.sql
--
-- A token is handed to the guest when a service is taken: 1, 2, 3 ... per
-- property, restarting each day. service_usages remembers the one it was
-- given (NULL for guest laundry and for uses from before tokens), and
-- service_token_counters allocates the next, the same way food order numbers
-- are allocated. schema.sql carries the same change.

IF COL_LENGTH('dbo.service_usages', 'token_number') IS NULL
    ALTER TABLE dbo.service_usages ADD token_number INT NULL, token_date DATE NULL;

IF OBJECT_ID('dbo.service_token_counters', 'U') IS NULL
CREATE TABLE dbo.service_token_counters (
    lodge_id     BIGINT NOT NULL REFERENCES dbo.lodges(id),
    token_date   DATE NOT NULL,
    next_number  INT NOT NULL DEFAULT 1,
    CONSTRAINT pk_service_token_counters PRIMARY KEY (lodge_id, token_date)
);
