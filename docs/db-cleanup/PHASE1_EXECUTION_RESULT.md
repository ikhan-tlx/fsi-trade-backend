# Phase 1 — Option A Quarantine: Execution Result

**Executed:** 24-Nov-2026, live `WAQASKHAN\SQLEXPRESS / ICBC_DEMO`, via `database/cleanup/03a_execute_quarantine.sql`
**Result:** 258 / 258 objects quarantined, **0 failures, 0 skips**.

---

## 1. What was done

| Step | Artefact |
|---|---|
| Full DB backup (pre-change) | `D:\ICBC - Latest\backups\ICBC_DEMO_pre_phase1_quarantine.bak` (20,114 pages) |
| All view/SP/function definitions archived | `database/cleanup/module_definitions_archive_2026-11-24.sql` (255 KB) |
| Re-classified live catalog + transferred every DROP_CANDIDATE to schema `graveyard` | `database/cleanup/03a_execute_quarantine.sql` |
| Full execution log (per-object) | `database/cleanup/quarantine_execution_log.txt` |

Nothing was deleted. A quarantined object is invisible to the application (which addresses `dbo`)
but fully intact — definition, data, indexes, permissions.

## 2. Numbers

| | Before | After |
|---|---|---|
| dbo objects | 394 | **136** (105 KEEP + 47 REVIEW held back, less workflow members) |
| workflow schema | 16 | 16 |
| graveyard | 0 | **258** |
| **Total user objects** | **410** | 410 (unchanged — quarantine, not deletion) |

Moved, by type: 163 tables, 52 stored procedures, 33 views, 4 scalar + 3 inline + 2 table-valued
functions, 1 sequence (`TmX_Loan_Application_Sequence`).

Notable families now in graveyard: Hangfire job storage (legacy scheduler), the eCIB / loan-era
tables, `sp_dashboard_*` report procs, the 4 superseded `TmX_Workflow*_VW` views, SSMS diagram
procs, `DropWorkflowInbox`/`DropWorkflowProcess`, `REPO_SCREENING_GOODS_bkp`.

## 3. Findings to carry into the drop phase

- **Cross-schema FKs remain** (expected; FKs survive schema transfer). Mostly the harmless
  direction — graveyard tables referencing live `dbo.TmX_Tenant` / `TmX_Lookup` etc. Two in the
  reverse direction, both FROM tables that are themselves REVIEW-class (`dbo.TmX_User_Device →
  graveyard.TmX_Device`, `dbo.TmX_eCIB_Detail → graveyard.TmX_eCIB_Detail_History_Map`). All
  listed in the execution log; `04_drop_graveyard.sql` drops these constraints first.
- **REVIEW set (47 tables) stays in dbo** — mostly loan-era `TmX_Account_*` / `TmX_Customer_*`
  showing recent access, suspected pollution from local e2e scripts. Re-check
  `sys.dm_db_index_usage_stats` after a quiet day; two clean checks → they join the graveyard.

## 4. Rollback

- Any single object: `ALTER SCHEMA dbo TRANSFER graveyard.<object_name>;` (instant, lossless).
- Catastrophic: restore the `.bak` above.
- During the soak, ANY application error naming a missing object = transfer that object back and
  reclassify it KEEP in `02_classify.sql`/`03a` before re-running anything.

## 5. Final drop (NOT yet — after soak)

Soak 2 weeks of normal use + the QA regression below. Then `04_drop_graveyard.sql`
(archives definitions again, drops cross-schema FKs, generates ordered DROPs, then
`DROP SCHEMA graveyard`).

---

## 6. QA HANDOFF — full-application regression (this section is the QA brief)

**Objective:** prove every page and feature of the web application remains intact after the
quarantine. The 258 moved objects were classified as unused by code analysis + dependency
closure + 30-day usage stats; QA's job is to catch anything that analysis missed.

**Environment**
- FE: http://localhost:5190 (Vite dev; port may hop — check). API: http://localhost:5080
  (`dotnet run --project "Services\FSI.Trade.Compliance.API"` from `D:\ICBC - Latest\FSI.Trade.Compliance`
  in a NEW code-server terminal if not running). Known pre-existing, NOT a regression:
  `/swagger/v1/swagger.json` returns 500 (SwaggerGeneratorException on ConfigurationController.ValidateFile).
- Session user: admin@icbc.com (saved credentials in browser).

**What a quarantine regression looks like:** an API 500 whose server log says
`Invalid object name 'dbo.<something>'` or `Could not use view or function ... binding errors`,
where `<something>` now lives in `graveyard`. Anything else (validation messages, privilege
denials, empty states) is NOT a quarantine regression.

**Coverage required — every menu entry, every page, at minimum:**
1. Login/logout, 2FA/OTP path if enabled.
2. Dashboard(s) and all widgets.
3. Trade Repository: transaction list (filters, paging, search), transaction detail — every tab
   (details, documents, checklist, remarks, flags, audit trail, workflow history).
4. Create transaction end-to-end (mark it "QA phase1 regression"), execute available workflow
   commands, verify inbox and audit trail.
5. KYC: customer list, customer insight/triage, review schedules, customer detail/360 views.
6. Flags: manual flag config screens, flag catalogue, auto-flag behaviour on the new transaction.
7. Reports: run EVERY report in the Reports menu (these are SPs — the classification kept only
   allowlisted ones; any report 500 is a likely regression).
8. Setup/Admin: companies, branches (incl. edit/save), products, locations, users, roles &
   privileges, lookups, reference lists, templates, notifications prefs, configuration screens.
9. Notifications panel, document upload/download on a transaction.
10. Watch API logs + browser console/network after every section; record any 500 with the
    failing URL and server exception.

**Reporting:** per-section PASS/FAIL/BLOCKED with one-line evidence; for any FAIL, the missing
object name, the URL, and the log excerpt. Results are appended to §7 below.

---

## 7. QA Regression Results (24-Nov-2026, admin@icbc.com, FE :5190 / API :5081)

| # | Section | Result | Evidence |
|---|---|---|---|
| 1 | Login / logout | PASS | Auth/Login 200, module picker loads. (`POST /User/Logout` returns 400 but UI logout completes — pre-existing.) |
| 2 | Dashboard & widgets | PASS | Dashboard/Summary 200; all widgets render; KPIs updated after QA run (508 instruments). |
| 3 | Trade Repository list + detail tabs | PASS | 501 rows, filters/paging 200; all detail tabs + WorkflowHistory/AuditTrail/Commands 200. |
| 4 | Create transaction E2E + workflow + inbox | PASS | TLX00200001101 created (201) → commands executed → Sent To Authorizer; inbox + 4 audit entries. |
| 5 | KYC / Customer Insight / 360 | PASS | 317-customer triage, InsightSummary/Detail 200, all 360 tabs render. |
| 6 | Flags (manual catalogue, auto-flag, dry-run) | PASS | Catalogue (65) + editors 200; AutoFlag dry-run correct; existing auto flag renders. |
| 7 | Reports (all 5) | FAIL — **not a quarantine regression** | All 5 → ReportHTML 500 = `FileNotFoundException: DotLiquid 2.2.692` assembly missing in the running (stale Debug) build — fails BEFORE any SQL. DB-verified: all 4 report SPs alive in dbo and `dm_sql_referenced_entities` resolves every reference cleanly. Fix: restart API from a build containing DotLiquid.dll (today's Release has it). |
| 8 | Setup / Admin (branches, products, lookups, roles, config, designer, audit) | PASS | All screens 200; branch edit → maker-checker Request #20275 Pending (left unapproved — reject to discard). |
| 9 | Notifications + document upload/download | PASS | Live events verified; upload/list/download byte-exact (docId 8). |
| 10 | Log/console/network sweep | PASS | Zero `Invalid object name`, zero view-binding errors, zero SqlException across all four 24-Nov log files. |

**Quarantine regressions: NONE.** The one failure (reports) was root-caused to a missing DLL in a
stale API build, proven independent of the database change.

Other (non-DB) observations logged by QA: two 404 endpoints called by branch screens
(`Role/Activelov`, `AddressGeography/GetCountriesAndStates`); new-branch create broken (Company
LOV labels "undefined", Request/Submit 409); `User/Logout` 400; intermittent SignalR negotiate
noise; User Management global search inert. QA data left: TLX00200001101 + request #20275.

**Verdict: safe to continue the soak.**

---

## 8. Wave 2 — REVIEW set resolved by code-scope analysis (24-Nov-2026)

The 47 REVIEW tables were resolved by full-codebase usage verification instead of waiting out
the usage-stat window (their "recent access" was local test-script pollution). Script:
`database/cleanup/03b_wave2_quarantine.sql`; log: `wave2_execution_log.txt`.

**Result: 45 / 45 moved, 0 failures.** Final census: **dbo 91 · graveyard 303 · workflow 16** —
**74% of the original 410 objects quarantined; live surface is now 107 objects.**

Scope verification outcomes (the "don't move blindly" checks):

| Object | Outcome | Why |
|---|---|---|
| REPO_SANCTIONED_COUNTRIES | **KEEP — in use** | Customer Insight Detail reads it (sanctioned-country flag/chip) |
| TmX_Configuration | **KEEP — live** | FE calls GET Configurations/GetUserCompanyConfigurations at every login |
| Table2Lkup | **KEEP — dependency** | HSCode_Details_Lkp_v (allowlisted HSCode report) selects from it |
| TmX_Request_Type | **KEEP — reclassified** | Live FK from dbo.TmX_Request (maker-checker submissions) + 5 seed migrations |
| TmX_Tenant | **KEEP — reclassified** | Referential anchor: live inserts carry TenantId FKs validated against it |
| REPO_SCREENING_GOODS | **Wave 3 (code change first)** | EF-mapped but no feature queries it — remove entity/DbSet/config, then quarantine |
| TmX_Reference_List / _Value | **Wave 3 (code change first)** | Mapped-only; superseded by TmX_Reference_Type model; one-time copy migration was the last use |
| The other 45 REVIEW tables | **Quarantined** | Zero references across Services/, seeds, FE; out-of-scope families (loan origination, account opening, PJP/field-force, eCIB, CRS/FATCA, legacy auth/session) |

The keep-lists in `02_classify.sql` / `03a_execute_quarantine.sql` now include TmX_Request_Type
and TmX_Tenant. Remaining FK findings are all graveyard→dbo (harmless; dropped by 04).

Spot-check after wave 2: Customer Intelligence page renders fully (317 customers, triage grid,
KPIs) against the slimmed dbo.

---

## 9. Wave 3 — mapped-but-dead entities (EXECUTED 24-Nov-2026)

Code change + quarantine in one maintenance step:

- **Code removed** (commit in working tree): entity classes `ReferenceList`, `ReferenceListValue`,
  `ScreeningGood`; their three `IEntityTypeConfiguration` classes; DbSet declarations in
  `IApplicationDbContext` + `ApplicationDbContext`. Verified beforehand: every remaining
  "ReferenceList" hit in code is the NEW normalized model (ReferenceType/Value) or a name
  coincidence (FlagRule.ReferenceListCode column, operand-type string, controller/privilege names).
- **Rebuild**: 0 errors. Side benefit: the fresh build restored the missing `DotLiquid.dll` —
  **all reports work again** (`POST /Report/ReportHTML` → 200, verified post-restart).
- **Quarantined**: `REPO_SCREENING_GOODS`, `TmX_Reference_List`, `TmX_Reference_List_Value`.
- **Verified**: Reference Lists admin screen fully functional on the normalized model (8 types,
  incl. migrated SCREENING_GOODS with 2,928 values feeding an auto-flag rule); Customer
  Intelligence renders; API background services clean.

**Census after wave 3: dbo 88 · workflow 16 · graveyard 306.**

---

## 10. Wave 4 — REPO_SANCTIONED_COUNTRIES repoint + retire (EXECUTED 24-Nov-2026)

The last feature-reader of `REPO_SANCTIONED_COUNTRIES` was repointed to the normalized reference
model, allowing the table to be retired:

- **Pre-check**: migrated `SANCTIONED_COUNTRIES` reference type verified — 82 active values,
  `Code` = ISO-2, `Name` = country name (same semantics as the old table's
  IsoCountryCode/CountryName).
- **Code**: `GetCustomerInsightDetailQueryHandler` now resolves the list via
  ReferenceType/ReferenceValueTypeMap/ReferenceValue (`TypeCode = 'SANCTIONED_COUNTRIES'`) —
  the same source the auto-flag engine uses; matching semantics preserved (code equality OR
  name-contains). `SanctionedCountry` entity, configuration and DbSets removed.
- **Rebuild**: 0 errors. **Quarantined**: `REPO_SANCTIONED_COUNTRIES`.
- **Verified**: Customer Insight Detail (abc123) renders fully post-restart.
- **Deliberately KEPT**: `Table2Lkup` — load-bearing for the live HSCode_Details report
  (`sp_hs_code_details_report` → `HSCode_Details_Lkp_v` → `Table2Lkup`). Retire only if the
  Bank drops that report from the allowlist.

**Census after wave 4: dbo 87 · workflow 16 · graveyard 307.**

---

## 11. Wave 5 — legacy checklist + rule-engine deviations (EXECUTED 26-Nov-2026)

Scope decided with full legacy-code tracing (tmx-finance-backend):

- **TmX_Application_Deviation (+_Approval, +_VW)**: written only by the retired legacy rule engine
  (product rules evaluated on ExecuteWf); the approve-deviation flow was wired only for LOANS —
  no trade deviation was ever approved; never rendered by the revamped FE (dead payload).
  126 deviations + 126 approvals archived to CSV, then all three objects quarantined.
- **TmX_Application_Checklist**: the legacy app's attachment mechanism for trades (one row = one
  required-document slot; file saved to disk/Blob, pointer in Attachment_URL; Image_Data unused
  for trades). 649 rows archived to CSV. Of the 23 attachment rows:
  - 8 pointed at the still-reachable finuat Azure Blob container → **files downloaded and
    re-ingested** into the new store (`ICBC_Data/Transaction/<number>/`) with TmX_Document +
    TmX_Transaction_Document rows (`Uploaded_By = 'legacy-checklist-migration'`, provider
    LOCAL_DISK 131273). Script: `05_migrate_checklist_attachments.ps1` (+ generated inserts, log).
  - 12 pointed at the dead internal host 192.168.0.242:8088 (timeout) and 3 were garbage ('0')
    → not migratable; preserved in the CSV archive + graveyard.
- **Code**: checklist/deviation reads + DTOs removed from GetTransactionById; both entities,
  configs and DbSets deleted. Build 0 errors. (sqlcmd gotcha for the record: inserts into
  TmX_Document require QUOTED_IDENTIFIER ON → run with `sqlcmd -I`.)
- **Verified post-restart**: GET /Transaction/7826 and ByNumber → 200, detail page renders all
  tabs; migrated files confirmed on disk in the serving folders.

**Final census: dbo 83 · workflow 16 · graveyard 311 — live surface 99 objects, down from 410
(76% reduction). Phase 1 quarantine is COMPLETE; soak period runs until the 04 drop.**
