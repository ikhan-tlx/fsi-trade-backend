# =============================================================================
# DB CLEANUP — WAVE 5 STEP 1: migrate reachable legacy checklist attachments
# into the new document store (TmX_Document + TmX_Transaction_Document).
#
# Scope: TmX_Application_Checklist rows whose Attachment_URL points at the
# still-reachable finuat Azure Blob container. Dead-host rows (192.168.0.242)
# and garbage rows ('0') are exported for the record, not migrated.
# Conventions mirrored from live rows: provider lkp 131273 (LOCAL_DISK),
# tenant 245, path Transaction/<TxnNumber>/<guid><ext>.
# Idempotent: skips checklist rows already migrated (marker in Original_File_Name).
# =============================================================================
$ErrorActionPreference = 'Stop'
$S   = 'WAQASKHAN\SQLEXPRESS'
$D   = 'ICBC_DEMO'
$base = 'D:\ICBC - Latest\FSI.Trade.Compliance\Services\FSI.Trade.Compliance.API\ICBC_Data'
$out  = 'D:\ICBC - Latest\FSI.Trade.Compliance\database\cleanup'
$log  = @()

# ---- 1. full exports for the record (before any retirement) ----
sqlcmd -S $S -d $D -Q "SET NOCOUNT ON; SELECT * FROM dbo.TmX_Application_Checklist" -s "," -W -o "$out\archive_checklist_full.csv"
sqlcmd -S $S -d $D -Q "SET NOCOUNT ON; SELECT * FROM dbo.TmX_Application_Deviation" -s "," -W -o "$out\archive_deviation_full.csv"
sqlcmd -S $S -d $D -Q "SET NOCOUNT ON; SELECT * FROM dbo.TmX_Application_Deviation_Approval" -s "," -W -o "$out\archive_deviation_approval_full.csv"

# ---- 2. reachable rows to migrate ----
$q = @"
SET NOCOUNT ON;
SELECT c.Application_Checklist_ID, c.Transaction_ID, t.Transaction_Number, c.Attachment_URL
FROM dbo.TmX_Application_Checklist c
JOIN dbo.TmX_Transaction t ON t.Transaction_ID = c.Transaction_ID
WHERE c.Attachment_URL LIKE 'https://finuat%'
AND NOT EXISTS (SELECT 1 FROM dbo.TmX_Document d WHERE d.Original_File_Name LIKE 'legacy-checklist-' + CAST(c.Application_Checklist_ID AS VARCHAR(20)) + '%');
"@
$rows = sqlcmd -S $S -d $D -Q $q -W -s "`t" -h -1 | Where-Object { $_ -match "`t" }
Write-Output ("Rows to migrate: " + $rows.Count)

$sql = "SET NOCOUNT ON;`r`nSET XACT_ABORT ON;`r`nBEGIN TRANSACTION;`r`n"
foreach ($r in $rows) {
    $p = $r -split "`t"
    $clid = $p[0].Trim(); $txid = $p[1].Trim(); $txno = $p[2].Trim(); $url = $p[3].Trim()
    $ext  = [System.IO.Path]::GetExtension(([uri]$url).AbsolutePath)
    $guid = [guid]::NewGuid().ToString('N')
    $stored = "$guid$ext"
    $dir  = Join-Path $base "Transaction\$txno"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $file = Join-Path $dir $stored
    try {
        Invoke-WebRequest -Uri $url -OutFile $file -TimeoutSec 30 -UseBasicParsing
    } catch {
        $log += "FAILED download checklist $clid : $url : $($_.Exception.Message)"
        continue
    }
    $size = (Get-Item $file).Length
    $sha  = (Get-FileHash $file -Algorithm SHA256).Hash.ToLower()
    $mime = switch ($ext.ToLower()) {
        '.pdf' { 'application/pdf' }; '.png' { 'image/png' }
        '.jpg' { 'image/jpeg' }; '.jpeg' { 'image/jpeg' }
        default { 'application/octet-stream' } }
    $orig = "legacy-checklist-$clid$ext"
    $rel  = "Transaction/$txno/$stored"
    $sql += @"
INSERT INTO dbo.TmX_Document (Original_File_Name, Stored_File_Name, Mime_Type, File_Size_Bytes, Sha256_Hash, Storage_Provider_Lkp_ID, Storage_Relative_Path, Tenant_ID, Active_Flag, Uploaded_By, Uploaded_Date, Created_By, Created_Date)
VALUES ('$orig', '$stored', '$mime', $size, '$sha', 131273, '$rel', 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME(), 'legacy-checklist-migration', SYSUTCDATETIME());
INSERT INTO dbo.TmX_Transaction_Document (Transaction_ID, Document_ID, Tenant_ID, Active_Flag, Created_By, Created_Date)
VALUES ($txid, SCOPE_IDENTITY(), 245, 1, 'legacy-checklist-migration', SYSUTCDATETIME());

"@
    $log += "OK checklist $clid -> txn $txno ($rel, $size bytes)"
}
$sql += "COMMIT TRANSACTION;`r`nSELECT COUNT(*) AS migrated_docs FROM dbo.TmX_Document WHERE Uploaded_By='legacy-checklist-migration';"
Set-Content -Path "$out\05_generated_inserts.sql" -Value $sql -Encoding UTF8
sqlcmd -S $S -d $D -i "$out\05_generated_inserts.sql" -W -o "$out\05_migration_result.txt"
$log | Out-File "$out\05_migration_log.txt" -Encoding utf8
Write-Output "DONE - see 05_migration_result.txt / 05_migration_log.txt"
