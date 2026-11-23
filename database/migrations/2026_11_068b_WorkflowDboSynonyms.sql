/* =============================================================================
   2026_11_068b — dbo synonyms for the moved workflow-engine objects
   -----------------------------------------------------------------------------
   WHY: 2026_11_068 moved all Workflow%/spWorkflow% objects to the [workflow]
   schema. dbo modules written before the move (dbo.TmX_Transaction_VW — which
   references WorkflowProcessInstance at line 49 — and potentially report SPs /
   other views) still resolve those names in dbo and break with Msg 208/4413.

   FIX: create a dbo SYNONYM for every table/view/proc/function now living in
   [workflow]. Legacy references keep working unchanged; the engine (MSSQLProvider
   with schema) and EF (ToTable schema) address [workflow] directly.

   STATUS: compatibility shim. Phase 2 rewrites the remaining dbo modules to
   reference [workflow].* explicitly, then drops these synonyms.

   Idempotent: safe to re-run.
   ============================================================================= */
SET NOCOUNT ON;

DECLARE @stmt NVARCHAR(MAX) = N'';

SELECT @stmt = @stmt
    + N'CREATE SYNONYM [dbo].' + QUOTENAME(o.name)
    + N' FOR [workflow].' + QUOTENAME(o.name) + N';' + CHAR(10)
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE s.name = 'workflow'
  AND o.type IN ('U','V','P','FN','IF','TF')
  AND NOT EXISTS (                       -- skip if dbo already has the name
      SELECT 1 FROM sys.objects o2
      JOIN sys.schemas s2 ON s2.schema_id = o2.schema_id
      WHERE s2.name = 'dbo' AND o2.name = o.name);

IF LEN(@stmt) > 0
BEGIN
    PRINT @stmt;
    EXEC sp_executesql @stmt;
END
ELSE
    PRINT 'No synonyms needed (all names already resolvable in dbo).';
GO

/* Verify: the transaction list view must bind and run again */
SELECT TOP (1) 1 AS view_runs FROM dbo.TmX_Transaction_VW;
PRINT 'dbo.TmX_Transaction_VW binds and runs.';
GO

/* Inventory of what dbo now aliases */
SELECT name AS synonym_name, base_object_name
FROM sys.synonyms
WHERE schema_id = SCHEMA_ID('dbo')
ORDER BY name;
GO
