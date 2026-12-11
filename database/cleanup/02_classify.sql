/* =============================================================================
   DB CLEANUP — PHASE 1 — STEP 3: CLASSIFY EVERY OBJECT
   Read-only (uses temp tables). Produces:
     - a verdict per object: KEEP / DROP_CANDIDATE / REVIEW
     - generated quarantine statements for the DROP_CANDIDATEs
   KEEP list = ApplicationDbContext mappings + Workflow% rule + report-SP
   dependency closure, per docs/db-cleanup/DB_CLEANUP_PLAN.md §2.
   ============================================================================= */
SET NOCOUNT ON;

/* ---- A. Explicit KEEP list from code analysis ------------------------------ */
IF OBJECT_ID('tempdb..#Keep') IS NOT NULL DROP TABLE #Keep;
CREATE TABLE #Keep (name SYSNAME PRIMARY KEY, reason VARCHAR(100));

INSERT INTO #Keep (name, reason) VALUES
-- EF-mapped tables (DbSets / IEntityTypeConfiguration)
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
-- Views
('TmX_Transaction_VW','EF view'),('TmX_Application_Deviation_VW','EF view'),
-- Sequence
('TmX_Transaction_Sequence','raw SQL NEXT VALUE FOR'),
('TmX_Request_Type','FK anchor: TmX_Request.Request_Type_Code validates against it + seed migrations'),
('TmX_Tenant','FK referential anchor for live TenantId inserts (notifications/requests/documents)');

/* ---- B. Build inventory with initial verdict ------------------------------- */
IF OBJECT_ID('tempdb..#Inv') IS NOT NULL DROP TABLE #Inv;
SELECT
    o.object_id,
    s.name  AS schema_name,
    o.name  AS object_name,
    o.type_desc,
    CAST(NULL AS VARCHAR(20))  AS verdict,
    CAST(NULL AS VARCHAR(200)) AS reason
INTO #Inv
FROM sys.objects o
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE o.is_ms_shipped = 0
  AND o.type IN ('U','V','P','FN','IF','TF','SO','SN');

-- Explicit keep list
UPDATE i SET verdict='KEEP', reason='Code analysis: ' + k.reason
FROM #Inv i JOIN #Keep k ON k.name = i.object_name;

-- Workflow engine rule (OptimaJet owns these)
UPDATE #Inv SET verdict='KEEP', reason='OptimaJet workflow engine object'
WHERE verdict IS NULL AND (object_name LIKE 'Workflow%' OR object_name LIKE 'spWorkflow%');

-- Report SPs from the data-driven allowlist (TmX_Lookup REPORT_TYPE):
-- name may be in Hidden_Value, Lookup_Name, or first comma-part of Description
IF OBJECT_ID('tempdb..#ReportSp') IS NOT NULL DROP TABLE #ReportSp;
SELECT DISTINCT spname INTO #ReportSp FROM (
    SELECT LTRIM(RTRIM(Hidden_Value)) AS spname FROM dbo.TmX_Lookup WHERE Lookup_Type='REPORT_TYPE'
    UNION
    SELECT LTRIM(RTRIM(Lookup_Name))  FROM dbo.TmX_Lookup WHERE Lookup_Type='REPORT_TYPE'
    UNION
    SELECT LTRIM(RTRIM(LEFT([Description], CHARINDEX(',', [Description] + ',') - 1)))
    FROM dbo.TmX_Lookup WHERE Lookup_Type='REPORT_TYPE'
) x WHERE spname IS NOT NULL AND spname <> '' AND OBJECT_ID('dbo.' + QUOTENAME(spname)) IS NOT NULL;

UPDATE i SET verdict='KEEP', reason='Report allowlist SP (TmX_Lookup REPORT_TYPE)'
FROM #Inv i JOIN #ReportSp r ON r.spname = i.object_name
WHERE i.verdict IS NULL;

/* ---- C. Dependency closure: anything a KEEP object references is KEEP ------ */
DECLARE @added INT = 1;
WHILE @added > 0
BEGIN
    UPDATE tgt SET verdict='KEEP', reason='Referenced by KEEP object: ' + src.object_name
    FROM #Inv tgt
    JOIN sys.sql_expression_dependencies d
         ON d.referenced_entity_name = tgt.object_name
        AND ISNULL(d.referenced_schema_name, tgt.schema_name) = tgt.schema_name
    JOIN #Inv src ON src.object_id = d.referencing_id AND src.verdict = 'KEEP'
    WHERE tgt.verdict IS NULL;
    SET @added = @@ROWCOUNT;
END;

/* ---- D. Everything else: candidate, unless recently touched ---------------- */
UPDATE i SET verdict =
        CASE WHEN us.last_access >= DATEADD(DAY, -30, SYSUTCDATETIME()) THEN 'REVIEW' ELSE 'DROP_CANDIDATE' END,
    reason = CASE WHEN us.last_access >= DATEADD(DAY, -30, SYSUTCDATETIME())
                  THEN 'Not referenced by code, BUT accessed in last 30 days — investigate'
                  ELSE 'No code reference, no dependency from KEEP set' END
FROM #Inv i
LEFT JOIN (
    SELECT object_id,
           MAX(COALESCE(last_user_seek,last_user_scan,last_user_lookup,last_user_update)) AS last_access
    FROM sys.dm_db_index_usage_stats WHERE database_id = DB_ID() GROUP BY object_id
) us ON us.object_id = i.object_id
WHERE i.verdict IS NULL;

/* ---- E. Output -------------------------------------------------------------- */
SELECT verdict, type_desc, schema_name, object_name, reason
FROM #Inv
ORDER BY CASE verdict WHEN 'DROP_CANDIDATE' THEN 0 WHEN 'REVIEW' THEN 1 ELSE 2 END,
         type_desc, object_name;

SELECT verdict, COUNT(*) AS objects FROM #Inv GROUP BY verdict;

/* Generated quarantine statements for step 5 (copy into 03_stage_quarantine.sql
   after the review meeting — DO NOT run blindly): */
SELECT 'ALTER SCHEMA graveyard TRANSFER ' + QUOTENAME(schema_name) + '.' + QUOTENAME(object_name) + ';'
       AS quarantine_stmt
FROM #Inv
WHERE verdict = 'DROP_CANDIDATE' AND type_desc <> 'SEQUENCE_OBJECT'
ORDER BY CASE type_desc WHEN 'SQL_STORED_PROCEDURE' THEN 0 WHEN 'VIEW' THEN 1 ELSE 2 END, object_name;
