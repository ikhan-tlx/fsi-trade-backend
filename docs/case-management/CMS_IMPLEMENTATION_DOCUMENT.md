# TMX CMS — Implementation Document

**Status:** Implementation baseline for development (v1.0, 26-Nov-2026)
**Audience:** Techlogix engineering (BE + FE), QA, and FSI review
**Sources of truth this document consolidates:**

| Input | What it contributes |
|---|---|
| `ICBC - CMS Enhancements Requirement Specification V1.1` (client-signed scope) | Requirements §3–§10, STR workflow, meeting dispositions |
| `docs/case-management/ECM_MASTER_PLAN.md` | Architecture, schema design, provider abstraction, audit gates |
| `docs/case-management/CLIENT_CLARIFICATIONS.md` | Snapshot/scorecard chain, KycParam semantics, matching-storage decision |
| Deployed mockup `https://icbc.khan-waqas.workers.dev/` + `Design Html/CMS v2 (standalone).html` | Screen inventory, layouts, interaction states |
| Bank's current-state FCCM workflow diagrams (`Client Meeting/Doc/*.png`) | Workflow replication targets (§8 here) |
| Bank's `KYC ReVamp V1.1` response (Excel, `cms docs/KYC ReVamp V1.1_Update_Response.xlsx` — the authoritative copy) | Parameter catalogue (31 entries after 11-Dec duplicate removal; 28 weighted Σ=100), weightages, score sheets — seed data |
| Current system analysis (post-cleanup: dbo 83 · workflow 16 objects) | Integration points, config framework, RBAC, workflow engine |

Scope note: this is the engineering companion to the signed requirement spec — it says **how** each
requirement is built. Anything here that contradicts the spec is a bug in this document.

---

## 1. Architecture recap (what the module plugs into)

- **Module, not a product**: CMS ships inside `FSI.Trade.Compliance` as `src` feature folders +
  `CMS` database schema, extraction-ready (FKs only inside the schema; cross-boundary references
  by value: `Transaction_Id`, `Customer_Code`, `Process_Instance_Id`).
- **Provider abstraction**: binary `CaseManagementProvider = OracleFccm | TmxCms` resolved from
  DB-managed configuration at startup (config + restart switching). One generic
  `CaseManagementController` (`/api/v1/CaseManagement/*`); a provider router sends each call to
  the FCCM integration (today's code path) or the internal CMS services. The dbo ledger
  `KycCaseRequest.Case_Source` carries era lineage so mixed-era history reads work in both modes.
- **Workflow**: case lifecycles run on the existing engine (now isolated in the `workflow` DB
  schema). CMS stores `Process_Instance_Id` as a value key and keeps its own case-scoped audit
  (see §9.5) so the case story never depends on engine tables alone.
- **Data flow** (Figure 1 of the requirement spec): Trade Repository → field-mapping layer →
  CMS (assessment on KYC approval — automatic; case per generation policy; red flags become
  `Case_Event` rows). EDR requests loop back from case review to a re-KYC in the Trade Repository.
- **Cleanup synergy**: Phase-1 DB cleanup reduced live dbo to 83 objects; the CMS schema starts
  clean with no legacy collisions, and `graveyard` is dropped before CMS M1 lands.

---

## 2. CMS schema / entities — in depth

`CREATE SCHEMA [CMS]`. Numbered idempotent SQL migrations under
`database/migrations/casemanagement/`. No EF code-first; EF maps with explicit
`IEntityTypeConfiguration` per table (repo convention).

### 2.1 Entity catalogue (grouped)

| Group | Tables | Purpose |
|---|---|---|
| Case core | `Case` (numbered by trigger `TRG_Case_Number`), `Case_Event`, `Case_Party`, `Case_Note`, `Case_Narrative`, `Case_Attachment`, `Case_Link`, `Case_Decision`, `Case_Status_History`, `Case_Audit` | The case, its red-flag events, parties, notes, grounds-of-suspicion narrative, documents, links, decisions and self-contained audit |
| Customer & snapshots | `Customer` (thin registry), `Case_Customer_Snapshot` (1:N, one active) | Frozen customer facts per assessment; registry carries only minimum identity |
| Trade facts | `Trade_Detail`, `Trade_Goods`, `Trade_Party`, `Transaction_Map` | Typed trade columns + goods/service lines for rules/reporting; map to TMX transactions by value |
| Matching (hybrid) | `Attribute_Def`, `Matching_Attribute` | Extensible correlation attributes (vessel, UBO, …) normalised once |
| Risk model (config) | `Risk_Model`, `Risk_Parameter`, `Risk_Param_Weight`, `Risk_Param_Score_Map`, `Risk_Rule`, `Accelerated_ReReview_Rule`, `Risk_Band_Config`, `Risk_Recommendation_Config`, `Case_Generation_Policy` | Versioned two-stage scoring configuration |
| Scoring (history) | `Risk_Scorecard`, `Risk_Scorecard_Detail`, `Rule_Execution_Log`, `Algorithm_Execution_Log` | Immutable assessments + queryable breakdown + replay logs |
| Correlation | `Correlation_Rule` (links live in `Case_Link` with rule provenance) | Configurable match rules |
| Assignment/SLA | `Queue_Config`, `Sla_Config`, `Sla_Breach_Log` | Queues, case SLAs, breaches |
| Mapping | `Field_Mapping`, `Mapping_Profile` | Dynamic-field ↔ typed column/attribute bridge; JSON profiles |
| STR | `Str_Sequence` (+ reuse of `TmX_Document` via `Case_Attachment.Is_Locked`) | STR reference numbers; locked filing file |
| Notifications / Ops | `Notification_Rule`, `Notification_Log`, `Api_Call_Log`, `Workflow_Execution_Log` | Rules, delivery log, integration log, engine-history projection |

### 2.2 Core structures (column level)

```text
CMS.Case
  Case_Id BIGINT IDENTITY PK
  Case_Number NVARCHAR(20) UQ   -- {TYPE}{yyyyMMdd}-{NNN}: 'TBML20261126-001',
                                -- 'KYC20261126-001' (FSI standard 26-Nov; supersedes
                                -- the earlier 'TMX-CA'+seq from the master plan)
  Title NVARCHAR(200)           -- display title (type + customer + subject; KDD_CASES
                                -- CASE_TITL_NM parity for list/search)
  Case_Type NVARCHAR(20)        -- KYC_ONBOARDING | TBML_SURV
  Transaction_Id BIGINT (idx, value key — primary source txn; more via Transaction_Map)
  Customer_Id FK->CMS.Customer · Customer_Code NVARCHAR(50) (idx, denormalised)
  Scorecard_Id BIGINT NULL FK->Risk_Scorecard (KYC cases cite the scorecard)
  Priority · Status_Lkp INT (CASE_STATUS lookup — includes the four STR statuses)
  Tier NVARCHAR(10) NULL (L1|L2|L3|AUTH…) · Assignee_User_Id NULL
  Process_Instance_Id UNIQUEIDENTIFIER NULL (value key -> workflow engine)
  Jurisdiction_Cd · Opened_At/By · Closed_At/By · Disposition NVARCHAR(30) NULL · audit cols
  -- No Case_Source here (rows exist only under TmxCms); era lineage = dbo.KycCaseRequest.

CMS.Customer                      -- THIN registry (FSI decision): minimum identity only,
  Customer_Id BIGINT PK           -- no current-snapshot/current-scorecard pointers.
  Customer_Code NVARCHAR(50) UQ · Customer_Name · Customer_Type (IND|LE|FI)
  Jurisdiction_Cd · Created/Updated audit cols
  -- "Current" anything is DERIVED: active snapshot via the filtered index below;
  --  latest scorecard via (Customer_Id, Version DESC).

CMS.Case_Customer_Snapshot        -- frozen facts; 1 customer -> N snapshots, ONE active
  Snapshot_Id BIGINT PK · Customer_Id FK -> CMS.Customer
  Is_Active BIT                   -- UNIQUE filtered index: UQ(Customer_Id) WHERE Is_Active=1
  Source_Transaction_Id BIGINT    -- provenance: which TMX submission produced these facts
  Source_Customer_Master_Id BIGINT-- provenance: the TmX_Customer_Master row snapshotted
  <typed customer fact columns per Field_Mapping targets> · Captured_At/By
  -- New assessment => insert new snapshot, flip Is_Active (single UPDATE+INSERT txn).

CMS.Case_Event                    -- TBML: one row PER red flag (auto or manual) + one
  Event_Id PK · Case_Id FK        --   customer-details event (EVENT_STAGING parity).
  Event_Type (Flag|Customer) · Flag_Scope_Id INT NULL (value key -> dbo flag catalogue)
  Description NVARCHAR(500) · Matched_Value NVARCHAR(400) NULL
  Rule_Id/Rule_Version NULL       -- which auto-flag rule + version raised it (spec §ENH-07)
  Origin (Auto|Manual) · Severity · Status_Lkp (event status) · Proof_Ref NULL · Created_At/By

CMS.Case_Narrative                -- grounds of suspicion (spec §8.1): separate tab, versioned
  Narrative_Id PK · Case_Id FK · Body NVARCHAR(MAX) · Version INT
  Created_At/By                   -- append-only; latest version displayed, history retained

CMS.Case_Decision
  Decision_Id PK · Case_Id FK
  Decision_Type (Recommend|Approve|Reject|SendBack|Escalate|RecommendStr|CloseNoFiling|ReportStrAndClose)
  Disposition NULL · Remarks NVARCHAR(1000) NOT NULL  -- every action requires a comment (spec §8.1)
  Actor_User_Id · Actor_Role · Decided_At

CMS.Case_Link
  Link_Id PK · From/To_Case_Id FK · Link_Type (related|duplicate|reopens|merged_into)
  Correlation_Rule_Id INT NULL FK (NULL = manual) · Matched_Context_Json (basis-of-linkage
  display, spec §4.3) · Reason · Created_At/By

CMS.Attribute_Def                 -- hybrid matching: registry of extensible attributes
  Attribute_Code NVARCHAR(50) PK (e.g. VESSEL, UBO, DRAWEE) · Label · Data_Type
  Normalization (Trim|Upper|LookupResolve) · Active_Flag · audit cols

CMS.Matching_Attribute            -- normalised values captured at case/snapshot creation
  Id BIGINT PK · Case_Id FK NULL · Snapshot_Id FK NULL
  Attribute_Code FK -> Attribute_Def · Value_Raw · Value_Normalized NVARCHAR(400)
  idx (Attribute_Code, Value_Normalized)   -- the correlation probe index
  -- Static high-frequency keys (customer, bank, branch, amount, dates) stay as real
  -- columns on Case/Trade_Detail; attributes cover the long tail. Prospective-only:
  -- a newly registered attribute applies to cases created after its mapping exists.

CMS.Field_Mapping                 -- no hardcoded mappings, ever
  Mapping_Id PK · Entity (Customer|Trade) · Product_Id/Tab_Id/Customer_Type scope
  Source_Udf_Path NVARCHAR(400)   -- TenantFieldSetup field code / JSON path
  Target_Kind (Column|Attribute)  -- typed column on snapshot/trade tables OR Attribute_Code
  Target_Name NVARCHAR(100) · Transform (None|Lookup|Date|Amount) · Version · audit cols

CMS.Trade_Detail                  -- typed trade facts, one row per TMX transaction
  Trade_Id BIGINT PK · Transaction_Id (value key) · Case_Id FK NULL
  Contract_Ref NVARCHAR(50) (idx) -- the contract identity typed in the form (LC/guarantee/
                                  -- collection no.) — FCCM's TRD_FIN_CNTRCT_INTRL_ID parity
  Contract_Event_Type NVARCHAR(10)-- DECLARED BY THE SUB-PRODUCT (FSI, 07-Dec): copied from
                                  -- dbo.TmX_Tab.Contract_Event_Type_Cd — the tab/sub-product
                                  -- definition says what lifecycle event it is ("Import LC
                                  -- Issuance" tab → ISSU, "LC Amendment" → AMND, …), never
                                  -- inferred from arrival order. Fallback when a tab has no
                                  -- code: first txn per Contract_Ref = ISSU, else AMND,
                                  -- logged as defaulted.
  Contract_Event_No INT           -- 1..n per Contract_Ref (ordering only — assigned by the
                                  -- Contract_Ref correlation step) — the ledger FCCM intends
  <typed trade columns: amount, currency, ports, expiry, HS summary…> · audit cols

CMS.Trade_Goods                   -- goods/service lines (FCCM GOOD_SRVC parity): multi-line
  Goods_Id PK · Trade_Id FK       -- LCs are rows, never flattened
  HS_Code NVARCHAR(20) · Description NVARCHAR(500) · Quantity · Unit · Unit_Price · Line_Value

CMS.Trade_Party                   -- parties as ROLE-CODED ROWS (fixes today's all-'BENE')
  Party_Id PK · Trade_Id FK
  Role_Cd NVARCHAR(20)            -- TRADE_PARTY_ROLE lookup: APPLICANT · BENEFICIARY · DRAWEE
                                  -- · ISSUING_BANK · ADVISING_BANK · NEGOTIATING_BANK ·
                                  -- ORDERING_CUST · PRESENTOR · RECEIVER_BANK ·
                                  -- INTERMEDIARY_BANK · THIRD_PARTY (seeded, extensible)
  Party_Name NVARCHAR(200) · Party_Code NVARCHAR(50) NULL (resolved customer/bank id)
  Country_Cd NULL · Source_Mapping_Id FK -> Field_Mapping  -- WHICH mapping produced this row
  -- Population is ONLY via Field_Mapping rows (UDF path -> Role_Cd), defined per
  -- product/tab UP FRONT (M1 mapping workshop with the Bank) and maker-checker'd.
  -- No hardcoded field names, no guessed roles — the exact gap §2.3 documents.

-- Case numbering (SUPERSEDED 09-Dec: no Case_Sequence table) — Case_Number is generated
-- in the DATABASE by CMS.TRG_Case_Number, an INSTEAD OF INSERT trigger on CMS.[Case]:
-- it finds MAX(RIGHT(Case_Number,3)) for the same Case_Type + creation date under
-- UPDLOCK, HOLDLOCK and writes {TYPE}{yyyyMMdd}-{NNN} (daily reset per type, 3-digit
-- zero-pad). Unique index on Case_Number backs it. SCOPE_IDENTITY() does not survive an
-- INSTEAD OF trigger — the API re-selects (or OUTPUT…INTO) the new Case_Id/Case_Number.
-- Case_Number stays DISPLAY identity only — services key on Case_Id, never parse it.

CMS.Str_Sequence                  -- STR-YYYY-NNNN reference numbers (spec §8.5)
  Year INT PK · Next_No INT       -- allocated inside the Report-STR transaction
```

Risk model, scorecard and scorecard-detail structures are per `ECM_MASTER_PLAN.md §8.3`
verbatim (Risk_Model versioned per jurisdiction × customer type; `Risk_Param_Weight` = the
weightage; `Risk_Param_Score_Map` = the reference sheet with global + per-model override rows;
`Risk_Band_Config` LOW [0–40) / MEDIUM [40–70) / HIGH [70–100] from-inclusive/to-exclusive;
`Risk_Scorecard` immutable with `Snapshot_Id` FK, both stage scores, effective score/band, model
version pinned; `Risk_Scorecard_Detail` = the reportable per-component breakdown). The Bank's
parameter catalogue (31 entries after duplicate removal, 28 weighted Σ=100; KYC ReVamp V1.1: sections A–F, weighted + rule-based + Section-F
threshold ranges + LOV sheets incl. Legal Structure, Inter-Regional, Mode of Shipment, ESI)
is the **seed content** for `Risk_Parameter`/`Risk_Param_Weight`/`Risk_Param_Score_Map`/
`Risk_Rule` in migration M1-seed.

### 2.2a M1 seed packs (FSI, 09-Dec — detailed in the "CMS Backend Implementation — Visual Guide" artifact)

Migration M1 ships three seed packs so the module never goes live empty:

1. **Mapping target seed.** `Field_Mapping` rows seeded with the TARGET side only
   (`Target_Kind`/`Target` + mandatory flag set, source field empty — status *Awaiting
   source*): contract identity, amount/currency, mandatory party roles
   (APPLICANT/BENEFICIARY per trade tab), goods-grid targets, the 57 customer statics from
   the ReVamp **Fields** sheet (sections A–F) into `Case_Customer_Snapshot.*`, plus
   `Snapshot.Jurisdiction`/`Customer_Type` (model resolution) and the starter attributes
   (VESSEL, UBO, PORT_AGENT). Source fields are then picked manually in the Mappings UI
   against this pre-built checklist; the coverage view counts seeded-mandatory targets
   down and blocks per-product go-live while any remain unmapped.
2. **Destination-first bulk mapping (UI + code only, no schema change).** The mapping
   editor also works destination-first: pick one destination (e.g. `Trade_Party.Role_Cd =
   BENEFICIARY`) and tick a source field under EACH tab in one dialog. New endpoint
   `POST Cms/Config/Mappings/BulkByTarget {target, sources:[{tab, field}…]}` fans out into
   N ordinary `Field_Mapping` rows inside ONE maker-checker request. `Field_Mapping`
   stays one row per (tab, source, target).
3. **Parameter catalogue + LOV score sheets (KYC ReVamp V1.1 workbook).** 28 distinct
   parameters seed `Risk_Parameter`/`Risk_Param_Weight` as the sheet defines them —
   sheet rows S# 28–30 are duplicates (Bank, 11-Dec) and are ignored, and their three
   points are redistributed per the Bank (11-Dec): S# 21 → weight 3, S# 26 → 2,
   S# 27 → 2, so the weighted total is exactly 100.0 and the Σ-weight publish check
   passes as-is;
   pure rule-based items (PEP/SOE, dual-use goods, composite ESI, shell indicator) seed
   `Risk_Rule`; Section-F low/medium/high expressions seed those parameters' bands; the
   LOV tabs (Legal_Structure, Products, Cross_Border, Payment, Mode_Shipment,
   INTER_REGIONAL, ISS 58 segments, LoB-RBA 52 lines w/ HS prefixes, OPA, Shell, ESI
   checklist) seed `Risk_Param_Score_Map` on the uniform LR=10 / MR=20 / HR=30 scale
   (sheet abbreviations: LR = Low Risk, MR = Medium Risk, HR = High Risk).

Clarifications resolved (10-Dec, FSI/Bank): (1) mandatory = feeds-a-parameter +
goAML-required, Bank adjusts after seeding; (2) country risk is a **bank-owned list**
residing as ONE shared global COUNTRY_RISK sheet in `Risk_Param_Score_Map` (ISO country
code → 10/20/30), bound by all seven geography parameters via
`Risk_Parameter.Lookup_Type = COUNTRY_RISK`, maintained on the Score Maps screen;
(3) ignore the Outstanding-IAP/Dishonored range tabs (no field relation) — the Section-F
tab's own expressions (params 19–30, e.g. X=0 low · 1<X≤2 medium · X>2 high) are the
seed: each dual-stage parameter gets its weighted entry PLUS a `Risk_Rule` row that can
be activated/deactivated or edited on Rule Management (existing `Enabled` flag +
predicate editor, no new mechanics); the 30/20/10 scale is only the sheet's assumption
and stays score-map data, never hard-coded; (4) Shell company: Yes → seeded `Risk_Rule`
Force_Band HIGH, No (10) / Suspected (30) score in the algorithm stage; (5) ESI: composite
rule-based parameter captured on the TMX transaction (KYC form) and mapped into the
snapshot — checkpoints stay on the form as evidence, no per-checkpoint CMS triggers.

### 2.3 FCCM storage comparison (architect review, 26-Nov — from this deployment's Oracle DDL)

How the current provider actually stores transaction + KYC detail (observed in
`FCCM_Oracle_Atomic_DDL.sql` / `OFSAA DDL/`), versus our model:

| Concern | Oracle FCCM (as deployed) | TMX CMS model | Verdict / action |
|---|---|---|---|
| Ingest | Wide **string-typed staging** keyed by MESSAGE_ID (`CUST_MASTER_STAGING`, `BENEFICIARY_DETAIL_STAGING`, `LC_TRN_DET_STAGING` — nearly every column `VARCHAR2(300)`, amounts included in some, plus positional spare columns `EAPMRL1–8`/`EDMRL1–8`), then procedure fan-out (`PR_CREATE_EVENT_*`) | `Field_Mapping`-driven typed capture straight into snapshot/trade tables; no staging hop, no spare columns | Ours strictly better; the staging anti-patterns are explicitly what §13 mapping exists to avoid |
| Parties | Staging: parties **flattened into columns** (PK on MESSAGE_ID ⇒ one row per message — ~20 role columns on the beneficiary table); case layer: proper rows in `KDD_CASE_TRD_FIN_PARTY` | `Trade_Party` / `Case_Party` role-coded rows from day one | Aligned with FCCM's better half; never reproduce the column-flattening |
| Goods/services | Separate row table `KDD_CASE_TRD_FIN_GOOD_SRVC` (multi-line LCs) | **GAP FOUND** → `Trade_Goods` added to the catalogue (HS code, description, qty, value per line) | Adopted |
| Red flags/events | `EVENT_STAGING` (INPUT_NAME, INPUT_MATCH, DESCRIPTION per flag) → `FCC_EVENTS`/details | `Case_Event` (Description, Matched_Value) + what FCCM lacks: `Flag_Scope_Id`, rule id **and version**, event status | Parity + provenance superset |
| Case record | `KDD_CASES`: one 54-column table (title, owner/assignee ids, status, due/closed ts, resolution + comments, pessimistic `LOCK_BY/TS`, stored `LINKED_ALERT_CT`/`LINKED_CASE_CT`) | Normalised: `Case` + `Case_Decision` + `Case_Status_History` + `Case_Audit` + links | Ours cleaner. Adopted from theirs: display `Title` column. Deliberately NOT adopted: row locks (claim/assignee model instead), stored link counters (derived; revisit only if queue perf demands) |
| KYC assessment | `FCC_OB_RA`: one row per request — score, category key, override score, `RCMND_TO_ONBRD`, case id. **No per-parameter breakdown row store** | `Risk_Scorecard` (same fields present: override, recommend-to-onboard, case link) **plus** `Risk_Scorecard_Detail` + execution logs | Ours is a strict superset — the breakdown is the audit answer FCCM can't SELECT |
| Customer | Per-message snapshot only (`CUST_MASTER_STAGING`), no registry | Registry + 1:N snapshots, one active, provenance | Ours stronger |
| Correlation | `TMX_TRANS_FROM_REPO` (payload CLOB + HIT flag + CATEGORY_CODE) + fixed `FCC_CORRELATION_EVENT_MAP` | Configurable `Correlation_Rule` + normalised `Matching_Attribute` + `Case_Link` with matched context | Ours configurable vs their fixed-shape |
| Case identity | `CASE_INTRL_ID` — opaque `VARCHAR2(15)` ('CA…') | `{TYPE}{yyyyMMdd}-{NNN}` (self-describing; see TRG_Case_Number) | FSI standard adopted; number stays display-only, never parsed |
| Integration contract | Polling tables (`RT_CASE_TRACKING`, `CASEIDTOTRANSACTION`) | In-process provider + dbo ledger continuity | Simpler, no poll loop |

Catalogue delta from this review: **`Trade_Goods` added** to the Trade facts group; **`Title`
added** to `CMS.Case`; case numbering standardised as above.

**Parity bar (FSI, 07-Dec): the CMS must replicate everything FCCM offers today — add-ons on
top, never less.** The three parity commitments this fixes in the model:

1. **Contract events ≙ transactions**: each TMX transaction is a contract event. `Trade_Detail`
   carries `Contract_Ref` + `Contract_Event_Type`/`_No`, so transactions sharing a contract
   identity form the event ledger FCCM intends. The event TYPE is **declared on the
   tab/sub-product definition** — new nullable `dbo.TmX_Tab.Contract_Event_Type_Cd` (lookup
   `CONTRACT_EVENT_TYPE`: ISSU, AMND, PAYM, SHPT, EXTN, CANC… seeded), maintained where tabs
   are configured — because "Import LC Issuance" vs "LC Amendment" is a property of the
   sub-product, not of arrival order. The Contract_Ref correlation step assigns only the event
   NUMBER. No caller flag anywhere (the deployed FCCM amendment path is dead code because TMX
   hardcodes `NUM=1`).
2. **Party roles are a separate role-coded entity** (`Trade_Party` + `TRADE_PARTY_ROLE`
   lookup), populated exclusively through `Field_Mapping` rows **defined initially** per
   product (M1 workshop) — vs today's all-'BENE' hardcoding over mostly-NULL staging columns.
3. **Goods are their own row table** (`Trade_Goods`), matching `KDD_CASE_TRD_FIN_GOOD_SRVC`.

### 2.4 Keys, indexing, immutability

- Queue composite `(Status_Lkp, Tier, Priority, Opened_At)`; `Customer_Code`; `Transaction_Id`;
  correlation probe `(Attribute_Code, Value_Normalized)`; scorecard `(Customer_Id, Version DESC)`.
- Immutable after write: `Risk_Scorecard(+Detail)`, `Case_Decision`, `Case_Status_History`,
  `Case_Audit`, execution logs, locked STR attachments. Enforced in services (no UPDATE path)
  + `Is_Locked` check on document download/delete endpoints.
- All tables carry `Created_By/At`, mutable ones `Last_Updated_By/At` (repo convention).

---

## 3. Configuration to add for CMS

Built on the existing DB-managed Configuration Management (`TmX_Configuration_*`,
maker-checker, history). One category, provider-scoped visibility:

| Category | Setting (Definition) | Type / values | Scope (`Provider_Scope`) | Notes |
|---|---|---|---|---|
| `case-management` | `Provider` | enum `OracleFccm` \| `TmxCms` | both | restart-apply; drives router + module tile + privilege surfacing |
| `case-management` | `Reconciliation.Enabled` | bool | both | dual-run band comparison during transition |
| `case-management` | `Fccm.*` (connection, schema, poll interval) | existing keys re-homed | OracleFccm | unchanged behaviour |
| `case-management` | `Cms.CaseNumberFormat` | string (`{TYPE}{yyyyMMdd}-{000}`) | TmxCms | FSI standard: `TBML20261126-001` / `KYC20261126-001`; daily per-type sequence |
| `case-management` | `Cms.SelfApprovalBlock` | bool (default true) | TmxCms | AG3 guard |
| `case-management` | `Cms.Str.EntityId` / `Cms.Str.BranchCode` | string | TmxCms | **Bank input — goAML registration particulars (spec §8.5)**; `Verify` chip fails readiness until set |
| `case-management` | `Cms.Str.SequenceFormat` | string (`STR-{yyyy}-{0000}`) | TmxCms | |
| `case-management` | `Cms.Correlation.Enabled` + `Cms.Correlation.DefaultLookbackDays` | bool / int | TmxCms | rule-level lookback overrides |
| `case-management` | `Cms.Review.WatchListFields` | csv of snapshot columns | TmxCms | material-change triggers (spec §5.1) |
| `case-management` | `Cms.Qa.SamplingPercent` / `Cms.Qa.MinPerMonth` | int | TmxCms | post-closure QA queue (spec §6.3) |
| `case-management` | `Verify` probes | action | both | FCCM connection/onboarding · **CmsReadiness** (schema present, active model, bands contiguous, scheme uploaded, STR identifiers set) |

Also: lookup types `CASE_STATUS` (incl. `STR_RECOMMENDED`, `RETURNED_FOR_CLARIFICATION`,
`CLOSED_NO_FILING`, `CLOSED_STR_REPORTED`), `CASE_DISPOSITION`, `EVENT_STATUS`, `CASE_TIER`,
`TRADE_PARTY_ROLE` and `CONTRACT_EVENT_TYPE` (ISSU, AMND, PAYM, SHPT, EXTN, CANC…) seeded via
the `TmX_Lookup_Type` registry. One dbo migration outside the CMS schema: nullable
`TmX_Tab.Contract_Event_Type_Cd` — each trade tab/sub-product declares which contract lifecycle
event it represents (maintained in the existing tab-configuration area; null = non-trade tab). Existing transaction-level `'sla'` category stays; case
SLAs live in `CMS.Sla_Config` (own screen). Nothing CMS-related goes to appsettings except
nothing — all runtime-tunable values are DB-config by project rule.

---

## 4. Screens — defined against the current mockup

Design seed = the deployed prototype (`https://icbc.khan-waqas.workers.dev/`, mirrored in
`Design Html/CMS v2 (standalone).html`; **superseded by `CMS v3 (standalone).html`, the PO-accepted design: live-product tokens — chrome #0a2e2a, blue #08519c primaries, gold active nav — per reviews/QA_THEME_AUDIT.md**): module-switcher
chip, the seeded views referenced below. All screens: server-driven, privilege-gated, no
localStorage state, maker-checker on every config write, Field-Config/Auto-Flags admin idioms.

### 4.1 Operational screens

| # | Screen (route) | Mockup view | Definition |
|---|---|---|---|
| 1 | **Dashboard** (`/cms/dashboard`) | DASH | Case KPIs (open/overdue/by band), SLA heat strip, band distribution, my-workload card. Data: queue aggregates + `Sla_Breach_Log`. Priv `Cases.View`. |
| 2 | **Cases — queue** (`/cms/cases`) | CASES | THE singular queue (decision §6): status tabs (All / Assigned to me / Open / Under review / Escalated / Closed), case-type lens `KYC \| TBML \| All`, SLA time-left bars, priority/band chips, STR-status chips, linked-case indicator with basis-of-linkage tooltip, saved views + export. Row → workspace. Priv `Cases.View`. |
| 3 | **Case workspace** (`/cms/cases/:caseNumber`) | CASES→detail | Fullscreen investigation workspace. Header: case number, type, status, SLA, assignee, Re-assign/Claim. Tabs (privilege-gated per tab): **Summary** (type-aware: KYC → scorecard panel + dual-score + recommendation card; TBML → events/flags grid with matched values + rule version + source transactions list), **Events** (TBML; event status edits), **Onboarding/Comparison** (KYC; per-parameter old-vs-new), **Narrative** (grounds of suspicion, versioned, `Cases.Operate`), **Parties**, **Related cases** (links + matched context + manual link/unlink with reason), **Documents** (TmX_Document bridge; locked STR file badge), **Notes**, **Audit trail** (decisions + status history + workflow projection). Action bar = workflow commands for my role incl. Recommend STR Filing / Return for Clarification / Close without Filing / Report STR and Close — every command opens the comment-required dialog; self-approval block state rendered when I recommended it. |
| 4 | **Onboarding (KYC Assessments)** (`/cms/assessments`) | ASSESS | Every assessment/scorecard event (list + drill-in): trigger (incl. re-review reason, spec §5.3), dual scores, superseded-by-rule marker, band, policy verdict (case generated? which criterion), link to case. Drill-in = scorecard breakdown (`Risk_Scorecard_Detail` rows). Priv `Cases.View`. |
| 5 | **Customer 360 / Scorecards** (`/cms/customers/:code`) | SCV | Spec §6.1 composition: profile (active snapshot + provenance), risk category, scorecard history + compare-any-two, case history across both types, trade summary, screening results, relationship view (structured links, spec §6.2). EDR is initiated from case review (09-Dec); 360 shows EDR provenance only. Priv `Cases.View`. |
| 6 | **QA Review queue** (`/cms/qa`) | (new tab on CASES) | Post-closure sampling queue (spec §6.3): sampled closed cases, QA outcome + remarks capture; closed case stays immutable. Priv `Cases.Qa`. |

### 4.2 Configuration screens (consolidated inventory — each maker-checker'd, versioned)

| # | Screen | Mockup view | Backing tables | Key behaviours |
|---|---|---|---|---|
| 7 | Case Management category (existing `/admin/configuration`) | CONFIG | `TmX_Configuration_*` | §3 settings, provider-scoped visibility, Verify chips |
| 8 | Risk Models / Algorithm Builder | MODELS | `Risk_Model`, `Risk_Param_Weight` | model list (juris × ctype × ver, Draft/Active/Retired), parameter+weight grid, copy-model, publish |
| 9 | Parameter Library | MODELS→params | `Risk_Parameter` | code/label/type, source binding (mapping key), lookup type, multi-value strategy |
| 10 | Score Maps (reference sheets) | MODELS→sheets | `Risk_Param_Score_Map` | value→score rows picked from bound lookup (AF=10, PK=8…), global + per-model override, FCCM-export import |
| 11 | Rule Management | RULES | `Risk_Rule`, `Accelerated_ReReview_Rule` | predicate composer on parameters, outcome, priority, stop-on-match, dry-run panel |
| 12 | Case Generation Policy | POLICY | `Case_Generation_Policy` | band ≥ / flag-count ≥ / PEP / expression / Always/Never rows; TBML seed Flag_Count≥1 (CA-NOHIT parity) |
| 13 | Thresholds (bands) | BANDS | `Risk_Band_Config`, `Risk_Recommendation_Config` | range grid + bar, contiguity validation, auto-snap, impact preview |
| 14 | Correlation Rules | CORR | `Correlation_Rule` | match-context builder (static keys + registered attributes), case-type scope, lookback, closed-inclusion, action (link/duplicate/attach-events/flag), priority |
| 15 | SLA Management | SLAS | `Sla_Config`, `Sla_Breach_Log` | thresholds per case type/priority/tier, aging states, escalation bindings, breach log |
| 16 | Mappings + Matching Attributes | MAPS | `Field_Mapping`, `Attribute_Def`, `Mapping_Profile` | field-mapping editor (Target_Kind Column\|Attribute), 3-step attribute flow (register → map per product → use in rules), per-product coverage view, JSON profile registry |
| 17 | Workflow & Queues | (designer exists) | `Queue_Config` + scheme mapping | case-type → CaseWF scheme binding, tier/role queue routing (scheme editing stays in the existing Process Designer) |
| 18 | Notifications | NOTIF | `Notification_Rule`, `Notification_Log` | event→recipient→template rules + delivery log |

---

## 5. Roles & privileges

Seeded with the module; surfaced in Role Management **only when `Provider = TmxCms`**
(privilege-entities endpoint filters the CMS group otherwise). `[RequiresPrivilege]` on every
endpoint stays active regardless of presentation.

| Role (seeded) | Privileges |
|---|---|
| Case Analyst L1 / L2 / L3 | `Cases.View`, `Cases.Operate` (+ tier via queue routing) |
| Case Authorizer (L1–L3) | `Cases.View`, `Cases.Authorize` |
| CCO | `Cases.View`, `Cases.Authorize`, `Cases.ReportStr` |
| QA Reviewer | `Cases.View`, `Cases.Qa` |
| Configuration Administrator | `RiskConfig.Manage`, `Workflow.Manage` |
| (existing) IT Admin | all of the above via Role Management as the Bank assigns |

Privilege catalogue: `Cases.View / Operate / Authorize / ReportStr / Qa`,
`RiskConfig.Manage / Override`, `Workflow.Manage`, `Reports.View`, plus **tab privileges**
`Cases.Tab.Onboarding / Comparison / Events / Narrative / Notes / Parties / Audit` (tab-visibility
parity). Segregation of duties: no self-approval (engine rule + service guard, AG3); STR
authorization requires `Cases.Authorize` or `Cases.ReportStr` — whoever holds it may act, roles
above are the seed, assignment is the Bank's (spec §8.1). Config writes require
`RiskConfig.Manage` AND maker-checker approval by a second user.

---

## 6. Cases screen — recommendation (FSI point 5)

**Decision: ONE singular Cases screen** — adopt the proposed-approach mockup as deployed (which
already presents a single queue), extended with the additional features from the requirement
document. KYC/onboarding cases and TBML cases live in the same queue; the **case-type lens**
(`KYC | TBML | All`) and the **type-aware workspace** carry the differences.

Why singular wins over separate screens:

1. **One inbox, one workload truth** — analysts and authorizers manage a single SLA surface;
   splitting screens splits aging/assignment and double-counts nothing cleanly on the dashboard.
2. **Correlation crosses types** — a TBML case links to the customer's KYC case (spec §4);
   related-case navigation inside one surface beats cross-screen jumps.
3. **FCCM parity** — the current ECM presents one case list with case-type filtering; users keep
   their mental model at cut-over.
4. **The differences are detail-level, not list-level** — list columns are shared (number, type,
   customer, band/priority, status, SLA, assignee); what differs is the workspace (KYC →
   scorecard/comparison tabs; TBML → events/transactions tabs), which §4.1-3 already type-gates.

Clarification of adjacent screens (so "singular" is precise): the **Onboarding (KYC Assessments)**
screen (§4.1-4) is NOT a second case screen — it lists **assessments/scorecards** (every scoring
event, most of which never become cases). Cases of both types appear only in `/cms/cases`.

Additional features folded into the queue from the requirement document: STR status chips (§8),
basis-of-linkage tooltip on the linked indicator (§4.3), multi-transaction badge (§4.4),
re-review reason column on KYC cases (§5.3), QA tab (§6.3), saved views + CSV export, and the
SLA time-left bars from the prototype.

---

## 7. Sample workflows — replicating the current implemented flows

Targets = the Bank's current-state FCCM diagrams (TBML_WF, ECM_KYCOB): `New Case → Investigate
Case ⇄ Case Pending Review`, analyst escalation (FCCM L4→L5 ≙ CMS tier model L1→L2→L3),
closure outcomes, `Case Response to Onboarding` — extended with the signed STR statuses (spec §8).
Both run on the existing engine; schemes are XML uploaded via the Process Designer.

### 7.1 CaseWF_TBML (seed scheme)

```text
START
  v
[New Case] --auto--> [Investigate (L1)] <-------------------------------+
                        |  Commands: Save · Request Info · Escalate     |
                        |  · Recommend STR Filing · Recommend Closure   |
                        |  (every command = mandatory comment)          |
         +--------------+-----------------+                             |
         | Escalate                       | Recommend (status:          |
         v                                | STR RECOMMENDED when STR)   |
     [Investigate (L2)] --Escalate--> [Investigate (L3)]                |
         |  (SLA timer: AppDelay auto-escalation per Sla_Config)        |
         +---------------+----------------+                             |
                         v                                              |
              [Pending Review (Authorizer)]                             |
                 | Commands (role-gated, no self-approval):             |
                 |  Return for Clarification --------------------------+
                 |    (status: RETURNED FOR CLARIFICATION, case open)
                 |  Close - Irrelevant  (disposition, mandatory comment)
                 |  Close - Relevant    (disposition)
                 |  Close without Filing (overrules STR rec, justification)
                 |  Report STR and Close (dual effect: close +
                 |    generate locked STR file; status CLOSED - STR REPORTED)
                 v
              [Closed] --(KYC-origin cases)--> Action: Case Response to
                                               Onboarding (writes outcome
                                               back to the dbo ledger)
```

### 7.2 CaseWF_KYC (seed scheme)

Same skeleton, single analyst tier by default (L1 → Authorizer), closure outcomes
`Closed — Accepted Customer` / `Closed — Rejected Customer` + `Case Response to Onboarding`
always fires (writes `Rcmnd_To_Onbrd` + band back to the ledger). STR statuses identical —
goAML file for a KYC case carries the customer's related trade transactions (spec §8.3).

### 7.3 Engine mapping (how it's built — nothing new invented)

| Flow element | Engine construct (existing idiom) |
|---|---|
| States above | Activities; `Command_Application_Status_Mapping` rows map command→`CASE_STATUS` lookup |
| Role gating | CheckRole rules per command (same rule provider as trade flows) |
| No self-approval | Rule provider guard: actor ≠ recommender (reads `Case_Decision`) |
| SLA auto-escalation | AppDelay timers per state bound from `Sla_Config`; timer transition = Escalate |
| Mandatory comments | Command parameter (required) → `Case_Decision.Remarks` |
| Queue fan-out | Inbox synchronizer (existing `WorkflowInboxSynchronizer` pattern) + `Queue_Config` |
| STR file generation | Action `GenerateStrFile` on the Report-STR-and-Close transition (§9.3) |
| Response to onboarding | Action `RespondToOnboarding` on KYC closure transitions |
| Optional parallel approval | `FillApprovers` / `IsApproveComplete` pattern (kept available, off by default) |

---

## 8. Runtime engines (added — missing from the original list)

### 8.1 Scoring engine (two-stage, both ALWAYS compute)

On every assessment trigger (onboarding approval, KYC modification, material change on a
watch-list field, accelerated re-review, manual refresh, EDR): resolve active `Risk_Model` for
jurisdiction × customer type → snapshot facts (new `Case_Customer_Snapshot`, flip active) →
**algorithm stage** (per parameter: resolve value via `Source_Binding`, score via sheet
(model-override else global), × weight; Σwᵢsᵢ/Σwᵢ) → **rule stage** (priority order, predicate
on parameters; `Force_Band`/`Force_Score`/`Not_Recommended`/`Accelerate_ReReview`) →
supersession `HigherWins` → effective score/band via `Risk_Band_Config` → write immutable
`Risk_Scorecard` + `Risk_Scorecard_Detail` + both execution logs → evaluate
`Case_Generation_Policy` → open case if a criterion fires. Re-review reason stored on the
scorecard trigger and displayed (spec §5.3).

### 8.2 Correlation engine

On case creation: capture matching values (static columns + `Matching_Attribute` rows,
normalised once) → run active `Correlation_Rule`s in priority order (match context over the
probe index, lookback window, closed-inclusion flag) → action per rule: link-related /
link-duplicate / **attach events to the open case** (multi-transaction case, spec §4.4) /
flag-for-review. Every auto link records rule id + `Matched_Context_Json` (basis display,
spec §4.3). Manual link/unlink with mandatory reason (`Cases.Operate`).

### 8.3 STR file generation (`GenerateStrFile` action)

Executed inside the Report-STR-and-Close transition: allocate `Str_Sequence` reference →
build the FIU-format XML (goAML schema shared by the Bank) from case, snapshot, transaction
and party data (TBML: source transactions; KYC: customer's related trades) + entity/branch
identifiers from config (§3) → validate against the XSD — **generation fails loudly on invalid
data and the transition rolls back** (case stays open, error surfaced) → store via
`IDocumentStorage` → `TmX_Document` + `Case_Attachment(Is_Locked=1)` → close case. Re-download
any time, byte-identical; amendments out of scope (spec §8.4). Submission = manual portal upload.

### 8.4 Notifications & SLA

`Notification_Rule` (event → recipients → template) evaluated on case events
(created/assigned/escalated/breached/decided) through the existing notification system
(`TmX_Notification` + SignalR). SLA scanner (same pattern as the transaction SLA service) reads
`Sla_Config`, writes `Sla_Breach_Log`, feeds the queue time-left bars and dashboard heat, and
arms the engine timers for auto-escalation.

### 8.5 Audit & immutability

AG1–AG12 gates from the master plan apply verbatim as go-live exit criteria. Case story is
self-contained in `[CMS].*`: `Case_Audit` (non-transition actions), `Case_Status_History`,
`Case_Decision`, `Workflow_Execution_Log` (engine projection). One-query audit pack (AG11):
case → events → scorecard(+detail) → decisions → history export from the workspace Audit tab.

---

## 9. API surface (envelope, URL versioning, `[RequiresPrivilege]` on every endpoint)

```text
/api/v1/CaseManagement/...      provider-routed (existing generic controller; FCCM or CMS)
/api/v1/Cms/Cases               GET list (queue filters) · GET {caseNumber} · POST {id}/Claim ·
                                POST {id}/Reassign · GET {id}/Commands · POST {id}/Execute
/api/v1/Cms/Cases/{id}/Events | Narrative | Notes | Links | Documents | Audit   (GET/POST per tab)
/api/v1/Cms/Assessments         GET list · GET {id} (scorecard + detail) · POST Refresh
/api/v1/Cms/Customers/{code}    GET 360 · GET Scorecards · GET Compare?a=&b=
/api/v1/Cms/Qa                  GET queue · POST {caseId}/Outcome
/api/v1/Cms/Str/{caseId}/File   GET (locked file download)
/api/v1/Cms/Config/...          Models | Parameters | ScoreMaps | Rules | Policies | Bands |
                                CorrelationRules | Sla | Mappings | Attributes | Notifications
                                (GET + maker-checker POST via TmX_Request submit/approve flow)
```

FE ledger (`FE_CHANGES_REQUIRED.md`) gets one entry per shipped endpoint group (repo convention).

---

## 10. Migration & cut-over (added)

1. **Dark ship**: every milestone lands behind `Provider = OracleFccm` — CMS code inert in prod.
2. **Dual-run**: `Reconciliation.Enabled` compares FCCM vs CMS bands on the same assessments;
   mismatches reported (scorecard `Reconciled_Band` / `Reconciliation_Status`).
3. **Cut-over**: flip `Provider = TmxCms` (config + restart). In-flight FCCM cases finish in
   FCCM (ledger `Case_Source` routing); new work opens in CMS. Module tile + CMS privileges
   appear; FCCM poller idles.
4. **Legacy data**: per requirement spec §10 — transform where feasible, otherwise read-only
   legacy reports. (Checklist-attachment precedent from DB-cleanup wave 5 — re-ingest via the
   document store — is the model for any FCCM evidence migration.)
5. **Retirement**: FCCM config category archived; Oracle objects retired per the OFSAA side.

---

## 11. Delivery phases & verification gates

| Phase | Ships | Exit gate |
|---|---|---|
| M0 | `CMS` schema migrations + config category + provider router skeleton + Verify probes | CmsReadiness probe green on dev; existing FCCM path regression-clean (QA agent run) |
| M1 | Snapshot/scorecard engine + parameter catalogue seed + assessments screen | Bank's Excel catalogue reproduced: known customer scores match hand-calc; dual-run reconciliation on UAT sample |
| M2 | Case core + queue + workspace + CaseWF schemes + correlation + admin screens | E2E: onboarding→assessment→case→decision→closure incl. send-back + no-self-approval; QA-agent full regression |
| M3 | STR statuses + goAML generation + QA queue + notifications/SLA + 360 | STR file validates against XSD for both case types; SLA auto-escalation observed |
| M4 | Dual-run hardening, migration tooling, audit-gate walkthrough | AG1–AG12 internal-audit walkthrough in UAT; cut-over rehearsal |

Each phase ends with the established verification pattern: build → targeted sanity → QA-agent
browser regression (per `SANITY_PENDING.md` conventions) → findings dispositioned before merge.

---

## 12. Dependencies & open items

| # | Item | Owner | Blocks |
|---|---|---|---|
| 1 | goAML registration particulars (entity id, branch codes) | Bank | M3 Verify chip, §3 |
| 2 | UBO/director structured capture (data points confirmed in KYC ReVamp response) | Bank+TLX | UBO attribute correlation (§8.2), 360 display |
| 2a | Field→party-role mapping workshop per product (which dynamic field is the drawee, applicant, banks…) — seeds the initial `Field_Mapping`/`Trade_Party` rows | Bank+TLX | M1; party parity (§2.3) and drawee correlation |
| 3 | FCCM weight/score export for calibration (UI grids empty under "All" jurisdiction) | Bank DBA | M1 seed validation |
| 4 | Seeded QA authorizer credentials | TLX | QA-agent approve-leg coverage (open since 20-Nov) |
| 5 | HSCode report keep/retire decision (`Table2Lkup` chain) | Bank | DB cleanup final drop only |
| 6 | Graveyard final drop (post-soak) before M1 | TLX | clean schema baseline |

## 13. Traceability (requirement spec V1.1 → this document)

| Spec | Here |
|---|---|
| §3 Baseline scoring + catalogue | §2.2 risk tables, §8.1, M1 seed |
| §4 Correlation (4.1–4.4) | §2.2 Attribute/Field_Mapping/Case_Link, §4.2-14/16, §8.2 |
| §5 Dynamic re-assessment + flow | §8.1 triggers, §3 watch-list config, EDR loop (§1) |
| §6 Investigation 360 / QA / relationships | §4.1-5/6, §2.2 snapshots/links |
| §7 RBAC/SoD | §5 |
| §8 STR workflow + file | §7 workflows, §8.3, §3 identifiers, §2.2 Narrative/Str_Sequence |
| §9 Configurable case workflows | §7, §4.2-17 |
| §10 Migration from current CMS | §10 |
| §11 Exclusions | honoured: no RFI module, no graph view, no bulk re-score, prospective attributes |
