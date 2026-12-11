/* =============================================================================
   DB CLEANUP — PHASE 1 — OPTION A EXECUTION (automated quarantine)
   -----------------------------------------------------------------------------
   Re-runs the 02_classify.sql classification and TRANSFERS every
   DROP_CANDIDATE into the [graveyard] schema. REVIEW and KEEP objects are
   never touched. Each transfer is TRY/CATCH-wrapped: failures are logged and
   skipped, never fatal.

   Reversible per object:  ALTER SCHEMA dbo TRANSFER graveyard.<name>;
   Pre-requisites run separately: full DB backup + module-definition archive.
   Idempotent: objects already in graveyard are ignored.
   ============================================================================= */
SET NOCOUNT ON;

/* ---------- A. KEEP list (identical to 02_classify.sql) ---------- */
IF OBJECT_ID('tempdb..#Keep') IS NOT NULL DROP TABLE #Keep;
CREATE TABLE #Keep (name SYSNAME PRIMARY KEY, reason VARCHAR(100));
INSERT INTO #Keep (name, reason) VALUES
('TmX_User','EF'),('TmX_Role','EF'),('TmX_Privilege','EF'),('TmX_Role_Privilege_Mapping','EF'),
('TmX_User_Role_Mapping','EF'),('RefreshTokens','EF'),('Password_Change_Audit_Trail','EF'),
('UserDevices','EF'),('TmX_User_Otp','EF'),('TmX_Login_Audit','EF'),('TmX_User_Holiday','EF'),
('TmX_Lookup','EF'),('TmX_Lookup_Type','EF'),('TmX_Configuration','EF'),
('TmX_Configuration_Category','EF'),('TmX_Configuration_Definition','EF'),
('TmX_Configuration_Value','EF'),('TmX_Configuration_History','EF'),
('KycCaseRequest','EF'),('Cstm_Brains','EF'),('TmX_Customer_Review_Schedule','EF'),
('TmX_Customer_Review_History','EF'),('TmX_Customer_Insight_Daily','EF'),
('TmX_Product','EF'),('TmX_Company','EF'),('TmX_Company_Branch','EF'),
('TmX_Company_Branch_Users_Mapping','EF'),('TmX_Branch_Products_Mapping','EF'),
('TmX_Location','EF'),('TmX_Request','EF'),('TmX_Notification','EF'),('TmX_Notification_Pref','EF'),
('TmX_Audit_Log','EF'),('TmX_Transaction','EF'),('TmX_Transaction_Detail','EF'),
('TmX_Beneficiary_Detail','EF'),('TmX_Transaction_Stakeholder','EF'),('TmX_Customer_Master','EF'),
('TmX_Customer_Banking_Details','EF'),('TmX_Application_Checklist','EF'),('TmX_Application_Remark','EF'),
('TmX_Tab','EF'),('TmX_Entity_Tab_Product_Mapping','EF'),('TmX_Tenant_Field_Setup','EF'),
('TmX_Template','EF'),('TmX_Document','EF'),('TmX_Transaction_Document','EF'),
('TmX_Flag_Catalogue','EF'),('TmX_Flag_Catalogue_Locale','EF'),('TmX_Flag_Scope','EF'),
('TmX_Transaction_Flag','EF'),('TmX_Transaction_Flag_History','EF'),('TmX_Flag_Rule','EF'),
('TmX_Reference_List','EF-phase2'),('TmX_Reference_List_Value','EF-phase2'),
('TmX_Reference_Type','EF'),('TmX_Reference_Value','EF'),('TmX_Reference_Value_Type_Map','EF'),
('TmX_AutoFlag_Job','EF'),('REPO_SANCTIONED_COUNTRIES','EF'),('REPO_SCREENING_GOODS','EF-keyless'),
('TmX_Transaction_VW','EF view'),('TmX_Application_Deviation_VW','EF view'),
('TmX_Transaction_Sequence','raw SQL NEXT VALUE FOR'),
('TmX_Request_Type','FK anchor: TmX_Request.Request_Type_Code validates against it + seed migrations'),
('TmX_Tenant','FK referential anchor for live TenantId inserts (notifications/requests/documents)');

/* ---------- B. Inventory + verdicts (identical logic to 02) ---------- */
IF OBJECT_ID('tempdb..#Inv') IS NOT NULL DROP TABLE #Inv;
SELECT o.object_id, s.name AS schema_name, o.name AS object_name, o.type_desc, o.type,
       CAST(NULL AS VARCHAR(20)) AS verdict
INTO #Inv
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE o.is_ms_shipped = 0
  AND s.name NOT IN ('graveyard')                -- already quarantined: ignore
  AND o.type IN ('U','V','P','FN','IF','TF','SO','SN');

UPDATE i SET verdict='KEEP' FROM #Inv i JOIN #Keep k ON k.name = i.object_name;
UPDATE #Inv SET verdict='KEEP'
WHERE verdict IS NULL AND (object_name LIKE 'Workflow%' OR object_name LIKE 'spWorkflow%' OR schema_name='workflow');

IF OBJECT_ID('tempdb..#ReportSp') IS NOT NULL DROP TABLE #ReportSp;
SELECT DISTINCT spname INTO #ReportSp FROM (
    SELECT LTRIM(RTRIM(Hidden_Value)) AS spname FROM dbo.TmX_Lookup WHERE Lookup_Type='REPORT_TYPE'
    UNION SELECT LTRIM(RTRIM(Lookup_Name)) FROM dbo.TmX_Lookup WHERE Lookup_Type='REPORT_TYPE'
    UNION SELECT LTRIM(RTRIM(LEFT([Description], CHARINDEX(',', [Description] + ',') - 1)))
          FROM dbo.TmX_Lookup WHERE Lookup_Type='REPORT_TYPE'
) x WHERE spname IS NOT NULL AND spname <> '' AND OBJECT_ID('dbo.' + QUOTENAME(spname)) IS NOT NULL;
UPDATE i SET verdict='KEEP' FROM #Inv i JOIN #ReportSp r ON r.spname = i.object_name WHERE i.verdict IS NULL;

DECLARE @added INT = 1;
WHILE @added > 0
BEGIN
    UPDATE tgt SET verdict='KEEP'
    FROM #Inv tgt
    JOIN sys.sql_expression_dependencies d
         ON d.referenced_entity_name = tgt.object_name
        AND ISNULL(d.referenced_schema_name, tgt.schema_name) = tgt.schema_name
    JOIN #Inv src ON src.object_id = d.referencing_id AND src.verdict = 'KEEP'
    WHERE tgt.verdict IS NULL;
    SET @added = @@ROWCOUNT;
END;

UPDATE i SET verdict =
    CASE WHEN us.last_access >= DATEADD(DAY,-30,SYSUTCDATETIME()) THEN 'REVIEW' ELSE 'DROP_CANDIDATE' END
FROM #Inv i
LEFT JOIN (SELECT object_id, MAX(COALESCE(last_user_seek,last_user_scan,last_user_lookup,last_user_update)) AS last_access
           FROM sys.dm_db_index_usage_stats WHERE database_id = DB_ID() GROUP BY object_id) us
       ON us.object_id = i.object_id
WHERE i.verdict IS NULL;

/* ---------- C. Execute: transfer every DROP_CANDIDATE ---------- */
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'graveyard')
    EXEC('CREATE SCHEMA [graveyard] AUTHORIZATION dbo;');

IF OBJECT_ID('tempdb..#Result') IS NOT NULL DROP TABLE #Result;
CREATE TABLE #Result (object_name SYSNAME, type_desc NVARCHAR(60), outcome VARCHAR(12), detail NVARCHAR(400));

DECLARE @sch SYSNAME, @name SYSNAME, @td NVARCHAR(60), @sql NVARCHAR(500);
DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
    SELECT schema_name, object_name, type_desc FROM #Inv
    WHERE verdict='DROP_CANDIDATE'
    ORDER BY CASE type_desc WHEN 'SQL_STORED_PROCEDURE' THEN 0 WHEN 'VIEW' THEN 1
                            WHEN 'SQL_SCALAR_FUNCTION' THEN 2 WHEN 'SQL_INLINE_TABLE_VALUED_FUNCTION' THEN 2
                            WHEN 'SQL_TABLE_VALUED_FUNCTION' THEN 2 ELSE 3 END, object_name;
OPEN cur;
FETCH NEXT FROM cur INTO @sch, @name, @td;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'ALTER SCHEMA [graveyard] TRANSFER ' + QUOTENAME(@sch) + N'.' + QUOTENAME(@name) + N';';
    BEGIN TRY
        EXEC sp_executesql @sql;
        INSERT #Result VALUES (@name, @td, 'MOVED', NULL);
    END TRY
    BEGIN CATCH
        INSERT #Result VALUES (@name, @td, 'SKIPPED', ERROR_MESSAGE());
    END CATCH;
    FETCH NEXT FROM cur INTO @sch, @name, @td;
END
CLOSE cur; DEALLOCATE cur;

/* ---------- D. Results ---------- */
SELECT outcome, COUNT(*) AS objects FROM #Result GROUP BY outcome;
SELECT outcome, type_desc, COUNT(*) AS objects FROM #Result GROUP BY outcome, type_desc ORDER BY outcome, type_desc;
SELECT object_name, type_desc, detail FROM #Result WHERE outcome='SKIPPED' ORDER BY object_name;
SELECT object_name, type_desc FROM #Result WHERE outcome='MOVED' ORDER BY type_desc, object_name;

/* KEEP tables that hold a foreign key to a quarantined table = findings to review */
SELECT fk.name AS fk_name,
       OBJECT_SCHEMA_NAME(fk.parent_object_id)+'.'+OBJECT_NAME(fk.parent_object_id) AS from_table,
       OBJECT_SCHEMA_NAME(fk.referenced_object_id)+'.'+OBJECT_NAME(fk.referenced_object_id) AS to_table
FROM sys.foreign_keys fk
WHERE (CASE WHEN OBJECT_SCHEMA_NAME(fk.parent_object_id) = 'graveyard' THEN 1 ELSE 0 END)
   <> (CASE WHEN OBJECT_SCHEMA_NAME(fk.referenced_object_id) = 'graveyard' THEN 1 ELSE 0 END);

/* final object census */
SELECT s.name AS schema_name, COUNT(*) AS objects
FROM sys.objects o JOIN sys.schemas s ON s.schema_id=o.schema_id
WHERE o.is_ms_shipped=0 AND o.type IN ('U','V','P','FN','IF','TF','SO','SN')
GROUP BY s.name ORDER BY s.name;
