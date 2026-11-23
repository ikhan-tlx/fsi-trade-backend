# Database Cleanup Plan — Phase 1 (Identification & Staged Deletion)

**Status:** Phase 1 planning — awaiting live DB inventory run
**Scope:** SQL Server application database (DefaultConnection) only.
Oracle/OFSAA objects (`database/ofsaa-migrations`, `FCCM_Oracle_Atomic_DDL.sql`) are the FCCM side and are **out of scope** — they are retired with the Oracle provider at CMS cut-over, not by this cleanup.

---

## 1. Approach decision

Two options were considered:

| | A — In-place staged cleanup (RECOMMENDED for Phase 1) | B — Fresh database + migrate used objects |
|---|---|---|
| How | Quarantine unused objects into a `graveyard` schema, soak, then drop | Script used objects into a new DB, copy data, repoint app |
| Risk profile | Misses surface as a quarantined object being asked for → instant, reversible (`TRANSFER` back) | Misses surface as missing-object errors after cut-over → outage |
| Data movement | None | All ~60+ used tables incl. workflow runtime state (in-flight instances, timers), identities, FKs, sequence values |
| Prerequisite | None | Full schema scripting from live DB anyway (legacy objects are NOT in source control) |
| Validation | Soak period + existing smoke tests | Full regression + data reconciliation |
| End state | Same clean schema | Same clean schema |

**Decision:** Option A for Phase 1. Option B (pristine rebuild) is better done once at CMS go-live,
after Phase 1 has made the schema fully source-controlled.

---

## 2. Ground truth — what the application actually uses

Derived from full code analysis of `ApplicationDbContext` (61 DbSets, all mapped via
`IEntityTypeConfiguration<>`), raw SQL usage, and the workflow engine setup. Only schema `dbo` exists.

### 2.1 KEEP — tables mapped by EF (61)

```
TmX_User                          TmX_Role                        TmX_Privilege
TmX_Role_Privilege_Mapping        TmX_User_Role_Mapping           RefreshTokens
Password_Change_Audit_Trail       UserDevices                     TmX_User_Otp
TmX_Login_Audit                   TmX_User_Holiday                TmX_Lookup
TmX_Lookup_Type                   TmX_Configuration               TmX_Configuration_Category
TmX_Configuration_Definition      TmX_Configuration_Value         TmX_Configuration_History
KycCaseRequest                    Cstm_Brains                     TmX_Customer_Review_Schedule
TmX_Customer_Review_History       TmX_Customer_Insight_Daily      TmX_Product
TmX_Company                       TmX_Company_Branch              TmX_Company_Branch_Users_Mapping
TmX_Branch_Products_Mapping       TmX_Location                    TmX_Request
TmX_Notification                  TmX_Notification_Pref           TmX_Audit_Log
TmX_Transaction                   TmX_Transaction_Detail          TmX_Beneficiary_Detail
TmX_Transaction_Stakeholder       TmX_Customer_Master             TmX_Customer_Banking_Details
TmX_Application_Checklist         TmX_Application_Remark          TmX_Tab
TmX_Entity_Tab_Product_Mapping    TmX_Tenant_Field_Setup          TmX_Template
TmX_Document                      TmX_Transaction_Document        TmX_Flag_Catalogue
TmX_Flag_Catalogue_Locale         TmX_Flag_Scope                  TmX_Transaction_Flag
TmX_Transaction_Flag_History      TmX_Flag_Rule                   TmX_Reference_List   (see 2.6)
TmX_Reference_List_Value (2.6)    TmX_Reference_Type              TmX_Reference_Value
TmX_Reference_Value_Type_Map      TmX_AutoFlag_Job                REPO_SANCTIONED_COUNTRIES
REPO_SCREENING_GOODS (keyless — confirm table vs view on live DB)
```

### 2.2 KEEP — views (2)

```
TmX_Transaction_VW            (depends on WorkflowInbox — keep that dependency in mind)
TmX_Application_Deviation_VW
```

### 2.3 KEEP — workflow engine (OptimaJet 3.5) → moves to its own `workflow` schema

Rule: **keep every object whose name starts with `Workflow` or `spWorkflow`.**
The app maps 4 of them (ProcessScheme, ProcessInstance, Inbox, ProcessTransitionHistory); the
runtime needs the rest (ProcessInstanceStatus, ProcessInstancePersistence, ProcessTimer,
GlobalParameter, Scheme, Runtime, Sync, ApprovalHistory, `spWorkflowProcessResetRunningStatus`, …).

**Schema isolation (implemented):** the pinned v3.5.0 `MSSQLProvider` supports a schema argument
(`MSSQLProvider(connectionString, schema)` — verified against the DLL metadata), so the engine is
moved out of `dbo` into a dedicated `workflow` schema:

- Migration `database/migrations/2026_11_068_MoveWorkflowEngineToWorkflowSchema.sql` — creates the
  schema, transfers all `Workflow%`/`spWorkflow%` objects, re-points `dbo.TmX_Transaction_VW` at
  `workflow.WorkflowInbox`, and reports any other dbo module still referencing the old names.
- Code (deploy AFTER the migration, same maintenance window): `WorkflowSchema.cs` (constant
  `"workflow"`), both `MSSQLProvider` calls in `WorkflowRuntimeFactory`, and the four EF
  `ToTable(..., schema)` mappings.
- After the move, classification simplifies: everything in schema `workflow` is engine-owned and
  KEEP; any leftover `dbo.Workflow%` object would itself be a drop candidate.

### 2.4 KEEP — other object types

- Sequence `TmX_Transaction_Sequence` (raw `NEXT VALUE FOR` in TransactionNumberGenerator).
- Report stored procedures — **data-driven allowlist**: every SP named by a
  `TmX_Lookup` row with `Lookup_Type = 'REPORT_TYPE'` (today at least `sp_customer_report`,
  `sp_kyc_report`, `sp_tbml_report`) **plus the full dependency closure of each**
  (tables/views/functions they reference). Script 02 resolves this automatically.
- `sp_getapplock` / `sys.*` are system objects — never in scope.

### 2.5 Known DROP candidates (from repo evidence; confirm against live inventory)

| Object | Why |
|---|---|
| `TmX_User_Reconciliation_Log` | One-off log of the 2026_05 AspNetUsers merge |
| `sp_GetNextTransactionSequenceNumber` | Replaced by sequence; referenced only in comments |
| `sp_GetLookupByCulture` | Legacy, no callers |
| `sp_GetTanantFieldsByCulture` | Legacy, no callers |
| `TmX_Product_Aggregate_Field_Map` | Created 2026_07_002, dropped 2026_07_004 — should already be gone |
| `AspNetUsers` / `AspNet*` (in ICBC_DEMO_AUTH DB) | Merge completed; the announced drop script never existed |

### 2.6 Phase 2 queue (mapped by code, but suspect — need code change first)

| Object | Note |
|---|---|
| `TmX_Reference_List`, `TmX_Reference_List_Value` | Superseded by `TmX_Reference_Type/Value/Value_Type_Map` (2026_07_023 copied the rows). Still have DbSets — remove the code paths, then retire the tables. |
| `TmX_Configuration` (old single-table config) | Coexists with the new `TmX_Configuration_*` set. Verify remaining readers, migrate keys, then retire. |
| `Cstm_Brains` | Legacy shape but actively used by the FCCM poller — revisit at CMS cut-over, not before. |

Phase 2 proper (naming conventions, relations/FK audit, column-level hygiene on the surviving
entities) starts after Phase 1's drops are final.

---

## 3. Phase 1 execution steps

Scripts live in `database/cleanup/`. Run on **UAT first**, then production, same order.

| # | Step | Script | Output |
|---|---|---|---|
| 1 | Full backup + script out entire DB (Tasks → Generate Scripts, schema only) into source control | — | Baseline + rollback |
| 2 | Inventory the live catalog: all user objects, row counts, last read/write (index usage DMV), REPORT_TYPE rows, dependency edges | `01_inventory.sql` | Result sets to share/review |
| 3 | Classify: KEEP list (above) + `Workflow%` rule + report-SP dependency closure vs everything else → verdict per object | `02_classify.sql` | `KEEP / DROP_CANDIDATE / REVIEW` report + generated TRANSFER statements |
| 4 | Review DROP_CANDIDATEs together (anything with recent reads/writes in the DMV goes to REVIEW, not drop) | — | Signed-off candidate list |
| 5 | Quarantine: `CREATE SCHEMA graveyard` + `ALTER SCHEMA graveyard TRANSFER dbo.<obj>` for each candidate | `03_stage_quarantine.sql` | Objects invisible to app, data intact |
| 6 | Soak 2–4 weeks: run the app, smoke tests (SANITY checklist), reports, workflow transitions, auto-flag jobs, review schedules. Any miss → `TRANSFER` back and reclassify | — | Confidence |
| 7 | Final drop of the graveyard schema contents (after scripting definitions once more) | `04_drop_graveyard.sql` | Clean schema |

Notes
- `sys.dm_db_index_usage_stats` resets on restart — treat "no recorded access" as supporting
  evidence, not proof.
- EF unit tests run InMemory, so validation is runtime smoke testing, not the test suite.
- Nothing in Phase 1 touches data in KEEP tables; quarantine is metadata-only (schema transfer).

## 4. Open items

- Run `01_inventory.sql` on UAT and share the four result sets — the real candidate list is the
  diff between that inventory and section 2, and `02_classify.sql` produces it mechanically.
- Confirm whether `REPO_SCREENING_GOODS` is a table or view in the live DB.
- Decide the soak window length (recommended: one full monthly cycle if reports are monthly).
