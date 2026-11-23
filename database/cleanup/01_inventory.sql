/* =============================================================================
   DB CLEANUP — PHASE 1 — STEP 2: LIVE CATALOG INVENTORY
   Read-only. Run on the application database (DefaultConnection). Share all
   result sets for review. See docs/db-cleanup/DB_CLEANUP_PLAN.md
   ============================================================================= */
SET NOCOUNT ON;

/* ---- 1. All user objects with size + last access --------------------------- */
SELECT
    o.object_id,
    s.name                                   AS schema_name,
    o.name                                   AS object_name,
    o.type_desc,
    o.create_date,
    o.modify_date,
    ISNULL(ps.row_count, 0)                  AS row_count,
    CONVERT(DECIMAL(12,2), ISNULL(ps.reserved_kb,0) / 1024.0) AS reserved_mb,
    us.last_read,
    us.last_write
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
LEFT JOIN (
    SELECT p.object_id,
           SUM(CASE WHEN p.index_id IN (0,1) THEN p.row_count ELSE 0 END) AS row_count,
           SUM(p.reserved_page_count) * 8                                 AS reserved_kb
    FROM sys.dm_db_partition_stats p
    GROUP BY p.object_id
) ps ON ps.object_id = o.object_id
LEFT JOIN (
    SELECT object_id,
           MAX(COALESCE(last_user_seek, last_user_scan, last_user_lookup)) AS last_read,
           MAX(last_user_update)                                           AS last_write
    FROM sys.dm_db_index_usage_stats
    WHERE database_id = DB_ID()
    GROUP BY object_id
) us ON us.object_id = o.object_id
WHERE o.is_ms_shipped = 0
  AND o.type IN ('U','V','P','FN','IF','TF','TR','SO','SN')  -- tables, views, procs, functions, triggers, sequences, synonyms
ORDER BY o.type_desc, s.name, o.name;

/* ---- 2. Report allowlist (data-driven SP names) ---------------------------- */
SELECT Lookup_ID, Lookup_Name, Hidden_Value, [Description]
FROM dbo.TmX_Lookup
WHERE Lookup_Type = 'REPORT_TYPE';

/* ---- 3. Dependency edges (who references whom) ----------------------------- */
SELECT
    OBJECT_SCHEMA_NAME(d.referencing_id) AS referencing_schema,
    OBJECT_NAME(d.referencing_id)        AS referencing_object,
    o1.type_desc                         AS referencing_type,
    ISNULL(d.referenced_schema_name,'dbo') AS referenced_schema,
    d.referenced_entity_name             AS referenced_object
FROM sys.sql_expression_dependencies d
JOIN sys.objects o1 ON o1.object_id = d.referencing_id
WHERE d.referenced_database_name IS NULL      -- same-DB references only
ORDER BY referencing_object, referenced_object;

/* ---- 4. Object definitions headers (for procs/views/functions) -------------
   Used later to archive definitions before any drop. */
SELECT
    s.name + '.' + o.name AS object_name,
    o.type_desc,
    LEN(m.definition)     AS definition_length
FROM sys.sql_modules m
JOIN sys.objects o ON o.object_id = m.object_id
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE o.is_ms_shipped = 0
ORDER BY o.type_desc, o.name;

/* ---- 5. Foreign keys into/out of every table (drop-order planning) --------- */
SELECT
    fk.name AS fk_name,
    OBJECT_SCHEMA_NAME(fk.parent_object_id) + '.' + OBJECT_NAME(fk.parent_object_id)         AS from_table,
    OBJECT_SCHEMA_NAME(fk.referenced_object_id) + '.' + OBJECT_NAME(fk.referenced_object_id) AS to_table
FROM sys.foreign_keys fk
ORDER BY to_table, from_table;
