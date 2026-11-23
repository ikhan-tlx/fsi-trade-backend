/* =============================================================================
   DB CLEANUP — PHASE 1 — STEP 5: QUARANTINE (reversible, metadata-only)
   Run ONLY after the DROP_CANDIDATE list from 02_classify.sql has been reviewed
   and signed off. Nothing is deleted here: objects move to the `graveyard`
   schema, where the application (which only addresses dbo) can no longer see
   them, but data and definitions stay intact.

   ROLLBACK for any object:
     ALTER SCHEMA dbo TRANSFER graveyard.<object_name>;
   ============================================================================= */
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'graveyard')
    EXEC('CREATE SCHEMA graveyard AUTHORIZATION dbo;');

/* 0. Archive module definitions (procs/views/functions) before moving anything.
      Keep this output with the change record. */
SELECT s.name + '.' + o.name AS object_name, o.type_desc, m.definition
FROM sys.sql_modules m
JOIN sys.objects o ON o.object_id = m.object_id
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE o.is_ms_shipped = 0 AND s.name = 'dbo'
ORDER BY o.name;

/* 1. PASTE the generated quarantine statements from 02_classify.sql below,
      between the BEGIN/COMMIT. Review each line. Known-from-repo candidates
      are pre-listed (guarded — they no-op if the object does not exist).   */
BEGIN TRANSACTION;

IF OBJECT_ID('dbo.TmX_User_Reconciliation_Log','U') IS NOT NULL
    ALTER SCHEMA graveyard TRANSFER dbo.TmX_User_Reconciliation_Log;

IF OBJECT_ID('dbo.sp_GetNextTransactionSequenceNumber','P') IS NOT NULL
    ALTER SCHEMA graveyard TRANSFER dbo.sp_GetNextTransactionSequenceNumber;

IF OBJECT_ID('dbo.sp_GetLookupByCulture','P') IS NOT NULL
    ALTER SCHEMA graveyard TRANSFER dbo.sp_GetLookupByCulture;

IF OBJECT_ID('dbo.sp_GetTanantFieldsByCulture','P') IS NOT NULL
    ALTER SCHEMA graveyard TRANSFER dbo.sp_GetTanantFieldsByCulture;

IF OBJECT_ID('dbo.TmX_Product_Aggregate_Field_Map','U') IS NOT NULL   -- should already be dropped (2026_07_004)
    ALTER SCHEMA graveyard TRANSFER dbo.TmX_Product_Aggregate_Field_Map;

/* >>> PASTE reviewed statements from 02_classify.sql output here <<< */

COMMIT TRANSACTION;

/* 2. Verify: what is now quarantined */
SELECT o.name, o.type_desc, o.modify_date
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE s.name = 'graveyard'
ORDER BY o.type_desc, o.name;

/* NOTES
   - ALTER SCHEMA TRANSFER fails if another dbo object references the target
     with a schema-bound dependency; that failure is a FINDING (the object is
     used) — reclassify it as KEEP/REVIEW instead of forcing the move.
   - Foreign keys: a dbo table referencing a quarantined table keeps working
     (FKs survive transfers), but that too is a FINDING — a KEEP table should
     not reference a dead one. Investigate before final drop.
   - Soak period starts now: 2–4 weeks of normal operation + the SANITY
     checklist + every REPORT_TYPE report + workflow transitions + auto-flag
     jobs + periodic review scheduler. Log any missing-object error and
     TRANSFER the object back. */
