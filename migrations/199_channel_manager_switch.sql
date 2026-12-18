-- 199_channel_manager_switch.sql
--
-- Online bookings (Aiosell) become an add-on that Vengurla Tech switches on per
-- property, like the AI ID scan: it lives in dbo.lodge_settings, OFF by default,
-- so no existing lodge gets it until someone turns it on. A property that has
-- it off is skipped by the webhook, the push and the catch-up. Turning it off
-- keeps the connection, the room map and the history.
-- schema.sql carries the same change.

IF COL_LENGTH('dbo.lodge_settings', 'channel_manager') IS NULL
    EXEC('ALTER TABLE dbo.lodge_settings ADD channel_manager BIT NOT NULL CONSTRAINT df_lodge_settings_channel_manager DEFAULT 0');
GO

-- A lodge that was already connected before this switch existed keeps working.
INSERT INTO dbo.lodge_settings (lodge_id)
SELECT c.lodge_id FROM dbo.channel_connections c
WHERE NOT EXISTS (SELECT 1 FROM dbo.lodge_settings s WHERE s.lodge_id = c.lodge_id);
GO
UPDATE s SET channel_manager = 1
FROM dbo.lodge_settings s JOIN dbo.channel_connections c ON c.lodge_id = s.lodge_id
WHERE c.is_enabled = 1 AND s.channel_manager = 0;
GO
