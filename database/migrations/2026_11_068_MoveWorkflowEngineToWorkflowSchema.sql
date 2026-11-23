/* =============================================================================
   2026_11_068 — Move the OptimaJet workflow engine into its own schema
   -----------------------------------------------------------------------------
   WHAT: transfers every Workflow% / spWorkflow% object from dbo to a new
         [workflow] schema, and re-points dbo.TmX_Transaction_VW at
         workflow.WorkflowInbox.

   WHY:  DB cleanup Phase 1 — isolates the engine's ~11 tables + procs from
         application tables, so classification ("everything in [workflow] is
         engine-owned") and future extraction are trivial.

   PAIRED CODE CHANGE (deploy AFTER this script has run):
     - Infrastructure/Workflow/WorkflowSchema.cs            (Name = "workflow")
     - WorkflowRuntimeFactory: MSSQLProvider(connStr, WorkflowSchema.Name)  x2
     - 4 EF configs under Persistence/Configurations/Workflow: ToTable(..., workflow)
   The OLD build (schema-less provider = dbo) must NOT run against the moved
   tables, and the NEW build must not run before the move: schedule both in one
   maintenance window: stop app -> run this script -> deploy new build -> start.

   Idempotent: safe to re-run.
   ============================================================================= */
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'workflow')
    EXEC('CREATE SCHEMA [workflow] AUTHORIZATION dbo;');
GO

/* ---- 1. Transfer all engine objects (tables + procs) ------------------------ */
BEGIN TRANSACTION;

DECLARE @stmt NVARCHAR(MAX) = N'';
SELECT @stmt = @stmt
    + N'ALTER SCHEMA [workflow] TRANSFER [dbo].' + QUOTENAME(o.name) + N';' + CHAR(10)
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE s.name = 'dbo'
  AND o.is_ms_shipped = 0
  AND o.type IN ('U','P','V','FN','IF','TF','SO')
  AND (o.name LIKE 'Workflow%' OR o.name LIKE 'spWorkflow%');

IF LEN(@stmt) > 0
BEGIN
    PRINT @stmt;
    EXEC sp_executesql @stmt;
END
ELSE
    PRINT 'No dbo Workflow% objects found (already moved?).';

COMMIT TRANSACTION;
GO

/* ---- 2. Re-point dbo.TmX_Transaction_VW at workflow.WorkflowInbox -----------
   Same surgical pattern as 2026_07_012: patch the live definition. The view
   references the inbox either as dbo.WorkflowInbox, [dbo].[WorkflowInbox], or
   unqualified WorkflowInbox (resolves to dbo). Handle all three. */
DECLARE @def NVARCHAR(MAX) = OBJECT_DEFINITION(OBJECT_ID('dbo.TmX_Transaction_VW'));

IF @def IS NULL
    PRINT 'TmX_Transaction_VW not found; skipping.';
ELSE IF @def LIKE '%workflow.WorkflowInbox%' OR @def LIKE '%[[]workflow].[[]WorkflowInbox]%'
    PRINT 'TmX_Transaction_VW already references workflow.WorkflowInbox; no change.';
ELSE
BEGIN
    SET @def = REPLACE(@def, 'CREATE VIEW', 'ALTER VIEW');
    SET @def = REPLACE(@def, '[dbo].[WorkflowInbox]', '[workflow].[WorkflowInbox]');
    SET @def = REPLACE(@def, 'dbo.WorkflowInbox',     'workflow.WorkflowInbox');
    -- unqualified reference: "FROM/JOIN WorkflowInbox <alias>"
    SET @def = REPLACE(@def, ' WorkflowInbox ',  ' workflow.WorkflowInbox ');
    SET @def = REPLACE(@def, CHAR(10) + 'WorkflowInbox ', CHAR(10) + 'workflow.WorkflowInbox ');
    SET @def = REPLACE(@def, '[WorkflowInbox]', '[workflow].[WorkflowInbox]');
    -- undo accidental double-qualification if the dbo-form also matched
    SET @def = REPLACE(@def, 'workflow.workflow.', 'workflow.');
    SET @def = REPLACE(@def, '[workflow].[workflow].', '[workflow].');
    SET @def = REPLACE(@def, 'dbo.workflow.WorkflowInbox', 'workflow.WorkflowInbox');

    IF @def NOT LIKE '%workflow.WorkflowInbox%' AND @def NOT LIKE '%[[]workflow].[[]WorkflowInbox]%'
        PRINT 'TmX_Transaction_VW: no WorkflowInbox reference matched — review manually.';
    ELSE
    BEGIN
        EXEC sp_executesql @def;
        PRINT 'TmX_Transaction_VW: re-pointed at workflow.WorkflowInbox.';
    END
END
GO

/* ---- 3. Any OTHER dbo module still referencing the moved objects? -----------
   (Should be none — flag for manual review if found.) */
SELECT DISTINCT
    OBJECT_SCHEMA_NAME(d.referencing_id) + '.' + OBJECT_NAME(d.referencing_id) AS still_references_workflow_objects
FROM sys.sql_expression_dependencies d
WHERE d.referenced_entity_name LIKE 'Workflow%'
  AND ISNULL(d.referenced_schema_name, 'dbo') = 'dbo'
  AND OBJECT_SCHEMA_NAME(d.referencing_id) <> 'workflow'
  AND OBJECT_NAME(d.referencing_id) <> 'TmX_Transaction_VW';
GO

/* ---- 4. Permissions ----------------------------------------------------------
   If the application login is db_owner (current setup), nothing to do.
   Otherwise grant the app role rights on the new schema:
     GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON SCHEMA::[workflow] TO [<app_role>];
*/

/* ---- 5. Verify ---------------------------------------------------------------*/
SELECT s.name AS schema_name, o.name, o.type_desc
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE o.name LIKE 'Workflow%' OR o.name LIKE 'spWorkflow%'
ORDER BY s.name, o.type_desc, o.name;
GO
