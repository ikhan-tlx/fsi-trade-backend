SET NOCOUNT ON;
SET XACT_ABORT ON;
BEGIN TRANSACTION;
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('legacy-checklist-4.pdf', '4d5f161884d84cb282f2cf8a16b188f5.pdf', 'application/pdf', 41348, '92ef61cb2143fd55ca5ead474beec5667eedf6edb349c25a57f6bd64456cb9eb', 131273, 'Transaction/TLX00200000515/4d5f161884d84cb282f2cf8a16b188f5.pdf', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES (4388, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('legacy-checklist-5.pdf', '486b86a1b2e2444a9a7b111847bd970e.pdf', 'application/pdf', 41348, '92ef61cb2143fd55ca5ead474beec5667eedf6edb349c25a57f6bd64456cb9eb', 131273, 'Transaction/TLX00200000515/486b86a1b2e2444a9a7b111847bd970e.pdf', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES (4388, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('legacy-checklist-28.pdf', '8217e7d9d0674c0ca751355126d2f952.pdf', 'application/pdf', 41348, '92ef61cb2143fd55ca5ead474beec5667eedf6edb349c25a57f6bd64456cb9eb', 131273, 'Transaction/TLX00200000517/8217e7d9d0674c0ca751355126d2f952.pdf', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES (4390, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('legacy-checklist-101.pdf', 'a94ad7b009fb4447b5abb75c5f33c9ec.pdf', 'application/pdf', 41348, '92ef61cb2143fd55ca5ead474beec5667eedf6edb349c25a57f6bd64456cb9eb', 131273, 'Transaction/TLX00200000523/a94ad7b009fb4447b5abb75c5f33c9ec.pdf', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES (4396, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('legacy-checklist-102.pdf', '6e8ebdbaa5634047a1f65fc0e0cdf6cd.pdf', 'application/pdf', 41348, '92ef61cb2143fd55ca5ead474beec5667eedf6edb349c25a57f6bd64456cb9eb', 131273, 'Transaction/TLX00200000523/6e8ebdbaa5634047a1f65fc0e0cdf6cd.pdf', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES (4396, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('legacy-checklist-103.pdf', '0bb5cc70ab284da28724dd4fd365652e.pdf', 'application/pdf', 41348, '92ef61cb2143fd55ca5ead474beec5667eedf6edb349c25a57f6bd64456cb9eb', 131273, 'Transaction/TLX00200000523/0bb5cc70ab284da28724dd4fd365652e.pdf', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES (4396, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('legacy-checklist-125.pdf', '7bacc1ac2aab418fa27d1acb67759fee.pdf', 'application/pdf', 41348, '92ef61cb2143fd55ca5ead474beec5667eedf6edb349c25a57f6bd64456cb9eb', 131273, 'Transaction/TLX00200000524/7bacc1ac2aab418fa27d1acb67759fee.pdf', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES (4397, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('legacy-checklist-188.png', '1359da2b04054ef3956ec5c58cc90506.png', 'image/png', 70080, '18ce34a906d47208a21982d4dde57faa7d3579f548ed1ba59a9f419931cfc7ff', 131273, 'Transaction/TLX00200000525/1359da2b04054ef3956ec5c58cc90506.png', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES (4398, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());
COMMIT TRANSACTION;
SELECT COUNT(*) AS migrated_docs FROM dbo.TmX_Document WHERE Uploaded_By='legacy-checklist-migration';
