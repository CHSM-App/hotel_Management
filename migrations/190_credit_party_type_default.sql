-- Some databases ran an earlier 181 that made credit_parties.party_type NOT NULL with no default.
-- The app never sets it, so adding a new credit customer failed there with a 500.
-- Databases without the column are left alone.
-- Remember: the same change must also land in src/config/schema.sql.

IF COL_LENGTH('dbo.credit_parties', 'party_type') IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM sys.default_constraints d
                   JOIN sys.columns c ON c.object_id = d.parent_object_id AND c.column_id = d.parent_column_id
                   WHERE d.parent_object_id = OBJECT_ID('dbo.credit_parties') AND c.name = 'party_type')
    EXEC('ALTER TABLE dbo.credit_parties ADD CONSTRAINT df_credit_parties_type DEFAULT ''PERSON'' FOR party_type');
GO
