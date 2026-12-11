/* =============================================================================
   DB CLEANUP — PHASE 1 — WAVE 2 (REVIEW set resolved by code-scope analysis)
   -----------------------------------------------------------------------------
   The 47 tables held back as REVIEW (recent usage stats) were verified against
   the full application codebase on 24-Nov-2026:
     - 45 have ZERO references anywhere in Services/, database seeds, or the FE,
       and belong to out-of-scope product families (loan origination, account
       opening, PJP/field-force, eCIB, CRS/FATCA). Their "recent access" was
       local test-script pollution. They are quarantined below.
     - EXCLUDED (stay in dbo, reclassified KEEP):
         TmX_Request_Type — live FK from dbo.TmX_Request (maker-checker
           submissions validate against it) + referenced by 5 seed migrations.
         TmX_Tenant — referential anchor: live inserts (notifications,
           requests, documents) carry TenantId FKs checked against it.
   Reversible per object: ALTER SCHEMA dbo TRANSFER graveyard.<name>;
   Idempotent: already-moved/missing objects are logged as SKIPPED.
   ============================================================================= */
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'graveyard')
    EXEC('CREATE SCHEMA [graveyard] AUTHORIZATION dbo;');

IF OBJECT_ID('tempdb..#Wave2') IS NOT NULL DROP TABLE #Wave2;
CREATE TABLE #Wave2 (name SYSNAME PRIMARY KEY);
INSERT INTO #Wave2 (name) VALUES
('TmX_Account_Application'),('TmX_Account_Guardian'),('TmX_Account_Kin'),('TmX_Advance_Log'),
('TmX_Application_Verification'),('TmX_Audit_Trail'),('TmX_Credit_Enquiry_Detail'),
('TmX_Credit_Risk_Profile'),('TmX_Customer_CRS_IFTR'),('TmX_Customer_CRS_IFTR_Address_Mapping'),
('TmX_Customer_Detail'),('TmX_Customer_Existing_Loan'),('TmX_Customer_FATCA_Detail'),
('TmX_Customer_Financial_Profile'),('TmX_Customer_Geofence_PJP'),('TmX_Customer_Introducer'),
('TmX_Customer_Organization_Relation_Mapping'),('TmX_Customer_Other_Accounts'),
('TmX_Customer_PJP'),('TmX_Customer_Preference_Rating'),('TmX_Entity_Contact_Person'),
('TmX_Geo_Tracking'),('TmX_Guarantor_Checklist'),('TmX_Loan_Application'),
('TmX_Loan_Application_Checklist'),('TmX_Loan_Application_Deviation'),
('TmX_Loan_Application_Deviation_Approval'),('TmX_Loan_Application_Recommendation'),
('TmX_Loan_Application_Remark'),('TmX_Loan_Limit'),('TmX_Locale'),('TmX_Module'),
('TmX_PJP_Cluster'),('TmX_PJP_Cluster_Customer_Mapping'),('TmX_PJP_Master'),
('TmX_Request_Execution'),('TmX_Salaries'),('TmX_Session_History'),('TmX_Smart_Advance'),
('TmX_Status_Code'),('TmX_User_Active_Token'),('TmX_User_Device'),
('TmX_User_National_Identifier_Mapping'),('TmX_eCIB_Detail'),('eCIB_Report_Master');

IF OBJECT_ID('tempdb..#Result') IS NOT NULL DROP TABLE #Result;
CREATE TABLE #Result (object_name SYSNAME, outcome VARCHAR(12), detail NVARCHAR(400));

DECLARE @name SYSNAME, @sql NVARCHAR(500);
DECLARE cur CURSOR LOCAL FAST_FORWARD FOR SELECT name FROM #Wave2 ORDER BY name;
OPEN cur; FETCH NEXT FROM cur INTO @name;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF OBJECT_ID('dbo.' + QUOTENAME(@name), 'U') IS NULL
        INSERT #Result VALUES (@name, 'SKIPPED', 'not found in dbo (already moved?)');
    ELSE
    BEGIN
        SET @sql = N'ALTER SCHEMA [graveyard] TRANSFER [dbo].' + QUOTENAME(@name) + N';';
        BEGIN TRY
            EXEC sp_executesql @sql;
            INSERT #Result VALUES (@name, 'MOVED', NULL);
        END TRY
        BEGIN CATCH
            INSERT #Result VALUES (@name, 'SKIPPED', ERROR_MESSAGE());
        END CATCH;
    END
    FETCH NEXT FROM cur INTO @name;
END
CLOSE cur; DEALLOCATE cur;

SELECT outcome, COUNT(*) AS objects FROM #Result GROUP BY outcome;
SELECT object_name, detail FROM #Result WHERE outcome='SKIPPED';
SELECT object_name FROM #Result WHERE outcome='MOVED' ORDER BY object_name;

/* new cross-schema FK findings created by this wave */
SELECT fk.name AS fk_name,
       OBJECT_SCHEMA_NAME(fk.parent_object_id)+'.'+OBJECT_NAME(fk.parent_object_id) AS from_table,
       OBJECT_SCHEMA_NAME(fk.referenced_object_id)+'.'+OBJECT_NAME(fk.referenced_object_id) AS to_table
FROM sys.foreign_keys fk
WHERE (CASE WHEN OBJECT_SCHEMA_NAME(fk.parent_object_id) = 'graveyard' THEN 1 ELSE 0 END)
   <> (CASE WHEN OBJECT_SCHEMA_NAME(fk.referenced_object_id) = 'graveyard' THEN 1 ELSE 0 END);

SELECT s.name AS schema_name, COUNT(*) AS objects
FROM sys.objects o JOIN sys.schemas s ON s.schema_id=o.schema_id
WHERE o.is_ms_shipped=0 AND o.type IN ('U','V','P','FN','IF','TF','SO','SN')
GROUP BY s.name ORDER BY s.name;
