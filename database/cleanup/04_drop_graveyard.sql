/* =============================================================================
   DB CLEANUP — PHASE 1 — STEP 7: FINAL DROP (destructive — after soak sign-off)
   Prerequisites, in order:
     1. Soak period completed with zero graveyard hits.
     2. Fresh full backup taken.
     3. Definitions + data of graveyard objects archived (this script exports
        definitions; for tables with rows worth keeping, BCP/SELECT INTO an
        archive database first).
   ============================================================================= */
SET NOCOUNT ON;
SET XACT_ABORT ON;

/* 0. Last-chance archive of module definitions */
SELECT 'graveyard.' + o.name AS object_name, o.type_desc, m.definition
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
LEFT JOIN sys.sql_modules m ON m.object_id = o.object_id
WHERE s.name = 'graveyard'
ORDER BY o.type_desc, o.name;

/* 1. Row counts — anything non-zero: confirm the archive decision explicitly */
SELECT o.name, SUM(CASE WHEN p.index_id IN (0,1) THEN p.row_count ELSE 0 END) AS row_count
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
LEFT JOIN sys.dm_db_partition_stats p ON p.object_id = o.object_id
WHERE s.name = 'graveyard' AND o.type = 'U'
GROUP BY o.name
ORDER BY row_count DESC;

/* 2. Generate drop statements (FKs on graveyard tables first, then objects).
      Review the output, then execute it as a separate batch. */
-- 2a. Drop FKs that involve graveyard tables (either side)
SELECT 'ALTER TABLE ' + QUOTENAME(OBJECT_SCHEMA_NAME(fk.parent_object_id)) + '.'
       + QUOTENAME(OBJECT_NAME(fk.parent_object_id))
       + ' DROP CONSTRAINT ' + QUOTENAME(fk.name) + ';' AS drop_stmt
FROM sys.foreign_keys fk
WHERE OBJECT_SCHEMA_NAME(fk.parent_object_id) = 'graveyard'
   OR OBJECT_SCHEMA_NAME(fk.referenced_object_id) = 'graveyard';

-- 2b. Drop objects (procs/functions/views first, then tables, then synonyms)
SELECT 'DROP ' + CASE o.type
                    WHEN 'P'  THEN 'PROCEDURE'
                    WHEN 'V'  THEN 'VIEW'
                    WHEN 'FN' THEN 'FUNCTION'
                    WHEN 'IF' THEN 'FUNCTION'
                    WHEN 'TF' THEN 'FUNCTION'
                    WHEN 'U'  THEN 'TABLE'
                    WHEN 'SN' THEN 'SYNONYM'
                 END
       + ' graveyard.' + QUOTENAME(o.name) + ';' AS drop_stmt
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE s.name = 'graveyard'
  AND o.type IN ('P','V','FN','IF','TF','U','SN')
ORDER BY CASE o.type WHEN 'P' THEN 0 WHEN 'V' THEN 1 WHEN 'FN' THEN 2 WHEN 'IF' THEN 2
                     WHEN 'TF' THEN 2 WHEN 'U' THEN 3 ELSE 4 END, o.name;

/* 3. After all objects are dropped: */
-- DROP SCHEMA graveyard;
