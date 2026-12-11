# 02 — Database Design

Schema: `CREATE SCHEMA [CMS]`. Numbered **idempotent SQL migrations** under
`database/migrations/casemanagement/`. EF maps with explicit `IEntityTypeConfiguration`
per table (repo convention — **no code-first**). Full column-level source:
`CMS_IMPLEMENTATION_DOCUMENT.md §2.2` and `ECM_MASTER_PLAN.md §8.3` (risk tables,
verbatim). This file is the implementation-ordered summary plus everything decided after
those sections were written.

One dbo change only: `ALTER TABLE dbo.TmX_Tab ADD Contract_Event_Type_Cd NVARCHAR(10) NULL`
(lookup `CONTRACT_EVENT_TYPE`; null = non-trade tab).

## 1. ERD

```mermaid
erDiagram
    Customer ||--o{ Case_Customer_Snapshot : "1:N (one Is_Active=1)"
    Customer ||--o{ Risk_Scorecard : "scored over time"
    Case_Customer_Snapshot ||--o{ Risk_Scorecard : "facts as scored"
    Risk_Model ||--o{ Risk_Scorecard : "version pinned"
    Risk_Scorecard ||--|{ Risk_Scorecard_Detail : "per-parameter rows"
    Risk_Scorecard ||--o{ Rule_Execution_Log : trace
    Risk_Scorecard ||--o{ Algorithm_Execution_Log : trace
    Risk_Model ||--|{ Risk_Param_Weight : "parameters at weights"
    Risk_Parameter ||--o{ Risk_Param_Weight : ""
    Risk_Parameter ||--o{ Risk_Param_Score_Map : "value→score sheets"
    Risk_Rule }o--|| Risk_Model : "scoped or global"
    Case ||--o{ Trade_Detail : "contract events"
    Trade_Detail ||--o{ Trade_Goods : "goods lines"
    Trade_Detail ||--o{ Trade_Party : "role-coded parties"
    Case ||--o{ Case_Event : "red flags"
    Case ||--o{ Case_Narrative : versioned
    Case ||--o{ Case_Decision : immutable
    Case ||--o{ Case_Status_History : immutable
    Case ||--o{ Case_Audit : immutable
    Case ||--o{ Case_Attachment : "docs (STR locked)"
    Case ||--o{ Case_Link : "from/to + rule provenance"
    Correlation_Rule ||--o{ Case_Link : "auto links"
    Case ||--o{ Matching_Attribute : "normalised values"
    Attribute_Def ||--o{ Matching_Attribute : ""
    Field_Mapping ||--o{ Trade_Party : "Source_Mapping_Id"
    Field_Mapping ||--o{ Matching_Attribute : "Source_Mapping_Id"
    Case }o--|| Customer : ""
    Risk_Scorecard }o--o| Case : "KYC case cites scorecard"
```

Ops tables not drawn: `Queue_Config`, `Sla_Config`, `Sla_Breach_Log`, `Str_Sequence`,
`Notification_Rule`, `Notification_Log`, `Case_Generation_Policy`, `Risk_Band_Config`,
`Risk_Recommendation_Config`, `Accelerated_ReReview_Rule`, `Mapping_Profile`,
`Transaction_Map`, `Api_Call_Log`, `Workflow_Execution_Log`, `Case_Party`, `Case_Note`.

## 2. Table groups and the columns that matter

Column-level definitions live in `CMS_IMPLEMENTATION_DOCUMENT.md §2.2` — treat that as
the DDL source. Key structural decisions repeated here because they are easy to get wrong:

### 2.1 Case + numbering (DECISION 09-Dec: DB trigger, no sequence table)

- `CMS.Case`: `Case_Id BIGINT IDENTITY PK`; `Case_Number NVARCHAR(20) UNIQUE`
  (`{TYPE}{yyyyMMdd}-{NNN}`, display identity only — **never parsed by services**);
  `Title`; `Case_Type` (`KYC_ONBOARDING | TBML_SURV`); `Transaction_Id` (value key);
  `Customer_Id FK` + denormalised `Customer_Code`; `Scorecard_Id NULL FK`;
  `Status_Lkp INT` (CASE_STATUS lookup incl. the four STR statuses); `Tier`;
  `Assignee_User_Id NULL`; `Process_Instance_Id UNIQUEIDENTIFIER NULL` (value key →
  engine); `Jurisdiction_Cd`; `Opened/Closed At/By`; `Disposition NULL`; audit cols.
- **Numbering**: `CMS.TRG_Case_Number` — `INSTEAD OF INSERT` trigger on `CMS.[Case]`
  computes the next counter for the same case type + creation date under
  `UPDLOCK, HOLDLOCK`, writes `<Prefix><YYYYMMDD>-<NNN>` (daily reset per type). Rules:
  - **Prefix map** (data, on the `CASE_TYPE` lookup rows — not hard-coded):
    `KYC_ONBOARDING → KYC`, `TBML_SURV → TBML`.
  - Counter parsing: take the substring AFTER the `-` (`SUBSTRING(Case_Number,
    CHARINDEX('-', Case_Number)+1, 10)`), **never `RIGHT(…,3)`** — the counter is
    zero-padded to 3 but grows naturally past 999 (`-1000`), and `Case_Number` is
    `NVARCHAR(20)` which fits `TBML20261126-99999`.
  - Multi-row inserts: `ROW_NUMBER() OVER (PARTITION BY type, date)` added to the base
    counter (see the trigger SQL in the Visual Guide artifact / impl doc §2.2).
  - `SCOPE_IDENTITY()` does not survive an INSTEAD OF trigger — the insert code
    re-selects (or `OUTPUT…INTO`) the new `Case_Id`/`Case_Number`.
  - This **supersedes** the earlier `Case_Sequence` table design; the
    `Cms.CaseNumberFormat` config setting becomes **read-only documentation** of the
    format (the trigger is authoritative).
- `Priority NVARCHAR(10)` (High|Medium|Low) — set at creation from the band→priority
  map (seed data: HIGH→High, MEDIUM→Medium, LOW→Low; TBML default from severity),
  editable by authorizer. `Str_Reference NVARCHAR(15) NULL` — persisted on
  Report-STR-and-Close (`STR-YYYY-NNNN`).

### 2.2 Customer & snapshots (onboard once, history forever)

- `Customer` is a THIN registry (`Customer_Code UNIQUE`, name, type `IND|LE|FI`,
  jurisdiction). No "current snapshot/scorecard" pointers — current is **derived**:
  active snapshot via filtered unique index `UQ(Customer_Id) WHERE Is_Active=1` on
  `Case_Customer_Snapshot`; latest scorecard via `(Customer_Id, Version DESC)`.
- `Case_Customer_Snapshot`: frozen facts per assessment; provenance columns
  `Source_Transaction_Id`, `Source_Customer_Master_Id`; typed fact columns are exactly
  the `Field_Mapping` customer targets (57 ReVamp fields incl. `Jurisdiction`,
  `Customer_Type`). New assessment = INSERT new + flip old `Is_Active` in one transaction.

### 2.3 Trade facts (the FCCM-parity trio)

- `Trade_Detail`: one row per TMX transaction = one **contract event**. `Contract_Ref`
  (indexed), `Contract_Event_Type` **copied from `dbo.TmX_Tab.Contract_Event_Type_Cd`**
  (declared by sub-product, never inferred; fallback: first txn per `Contract_Ref`=ISSU
  else AMND, logged as defaulted), `Contract_Event_No` 1..n per contract (assigned by
  correlation attach step). **Unique index `(Case_Id, Contract_Event_No)`.**
- `Trade_Goods`: one row per goods line (multi-line LCs are rows). Populated via
  `Field_Mapping` rows sharing a `Source_Group` (the tab's repeating grid) —
  `Line_Value = Quantity × Unit_Price` derived when the grid has no value field; a grid
  row with every mapped field empty is skipped.
- `Trade_Party`: role-coded rows (`Role_Cd` from `TRADE_PARTY_ROLE`:
  APPLICANT · BENEFICIARY · DRAWEE · ISSUING_BANK · ADVISING_BANK · NEGOTIATING_BANK ·
  ORDERING_CUST · PRESENTOR · RECEIVER_BANK · INTERMEDIARY_BANK · THIRD_PARTY), with
  `Source_Mapping_Id FK → Field_Mapping` provenance. Fields mapped to the same role fill
  the SAME party row; each distinct role gives its own row. **Population is ONLY via
  mapping rows — no hardcoded field names anywhere** (this is the all-'BENE' FCCM gap fix).

### 2.4 Mapping bridge — AUTHORITATIVE column set

(The impl-doc §2.2 and master-plan §8.5 column names differ; **this set is the one to
build** — recorded as a supersession in 09 §4.)

```text
CMS.Field_Mapping
  Mapping_Id INT IDENTITY PK
  Entity NVARCHAR(10)            -- Customer | Trade
  Product_Id INT NULL · Tab_Id INT NULL · Customer_Type NVARCHAR(5) NULL   -- scope
  Source_Udf_Path NVARCHAR(400) NULL   -- NULLABLE: seeded target-only rows await it
  Source_Group NVARCHAR(100) NULL      -- repeating-grid name → one target row per grid row
  Target_Kind NVARCHAR(10)       -- Column | Attribute
  Target_Name NVARCHAR(100)      -- e.g. 'Trade_Detail.Contract_Ref' · 'Snapshot.Country_Of_Inc'
  Role_Cd NVARCHAR(20) NULL      -- when target is Trade_Party: which role row
  Party_Field NVARCHAR(20) NULL  -- when target is Trade_Party: Name | Country | Code
  Attribute_Code NVARCHAR(50) NULL     -- when Target_Kind=Attribute
  Transform NVARCHAR(20)         -- None|Lookup|Date|Amount|Trim|Upper|ISO2|Decimal
  Is_Mandatory BIT · Status NVARCHAR(20)  -- AwaitingSource | Active | Retired
  Version INT · audit cols
```

- Rows mapped to the same `(Tab_Id, Role_Cd)` fill the SAME `Trade_Party` row,
  `Party_Field` saying which column each feeds.
- `Attribute_Def` (code PK e.g. VESSEL/UBO/PORT_AGENT, label, data type, normalization
  `Trim|Upper|LookupResolve`, active flag) + `Matching_Attribute` (`Case_Id NULL`,
  `Snapshot_Id NULL`, **`Trade_Id NULL`** — whichever owner applies, `Attribute_Code`,
  `Value_Raw`, `Value_Normalized`, `Source_Mapping_Id`, probe index
  `(Attribute_Code, Value_Normalized)`). Prospective-only.
- `Mapping_Profile`: importable/exportable JSON bundles (environment promotion,
  FCCM-era status/action-code translations).

### 2.5 Risk model & scoring (defs verbatim in master plan §8.3)

`Risk_Model` (jurisdiction × customer type × version, Draft/Active/Retired),
`Risk_Parameter` (code/label/type, `Source_Binding` = snapshot/trade path,
`Lookup_Type` — e.g. `COUNTRY_RISK`, multi-value strategy), `Risk_Param_Weight`
(Σ=100 enforced at publish), `Risk_Param_Score_Map` (global + per-model override rows;
one shared `COUNTRY_RISK` sheet serves all seven geography parameters),
`Risk_Rule` (predicate JSON over parameters, outcome
`Force_Band|Force_Score|Not_Recommended|Accelerate_ReReview`, priority, stop-on-match,
`Enabled`), `Accelerated_ReReview_Rule`, `Risk_Band_Config` (from-inclusive/to-exclusive,
contiguity validated: LOW [0–40) / MEDIUM [40–70) / HIGH [70–100]),
`Risk_Recommendation_Config`, `Case_Generation_Policy` (criterion type
`Band≥|FlagCount≥|PEP|Expression|Always|Never`, case type, priority, enabled).
History: `Risk_Scorecard` (immutable; both stage scores, effective score/band, model
version pinned, trigger + re-review reason, `Snapshot_Id` FK, reconciliation cols),
`Risk_Scorecard_Detail` (parameter, raw value, sheet score, weight, contribution, stage
marker), `Rule_Execution_Log`, `Algorithm_Execution_Log`.

### 2.5a Scoring-table deltas vs master plan §8.3 (authoritative here)

- `Risk_Param_Score_Map` supports BOTH discrete and range rows:
  `Value_Kind (Code|Range|Default)` · `Code_Value NULL` · `Range_Min DECIMAL NULL` ·
  `Range_Max DECIMAL NULL` (min-inclusive/max-exclusive; NULL max = open-ended) ·
  `Score`. Section-F conditions (`X=0 → LR · 1<X≤2 → MR · X>2 → HR`) and turnover ranges
  seed as Range rows; a `Default` row is the fallback used when a value has no match.
- `Risk_Rule`: this package's `Enabled`/`Priority` = master plan's
  `Active_Flag`/`Rule_No` (one name set in code — use `Enabled`/`Priority`);
  **`Model_Id` is NULLABLE** — NULL = global rule (the seeded catalogue rules are
  global); `Predicate_Json` grammar in 05 §8.
- `Risk_Model.Score_Scale_Max DECIMAL(5,1)` added — the sheet scale ceiling used to
  normalise Stage 1 to 0–100 (production seed: 30.0). Data, not code (05 §1).
- `Risk_Scorecard` additional columns: `Not_Recommended BIT`, `Next_Review_Date NULL`
  (set by Accelerate_ReReview), `Override_Score/Override_By/Override_Reason NULL`
  (master-plan override feature, `RiskConfig.Override`), `Str_Reference` stays on Case.
- `Customer_Type` values are the registry codes `IND | LE | FI` ("Corporate" in examples
  = display label for `LE`).
- `Risk_Scorecard.Trigger` enum = the six triggers of 05 §1 (Onboarding, Modification,
  WatchListChange, AcceleratedReReview, Refresh, Edr) — supersedes the master plan's
  four. `Risk_Scorecard_Detail`'s "stage marker" = master plan's `Component_Type`
  (values A|R) — one column, use `Component_Type`.
- Master plan's `Risk_Model.Model_Type (RealTime|Batch)` is retained as a column but the
  engine resolves by jurisdiction × customer type only (single active per pair);
  Model_Type is informational until a batch mode ships.
- `Case_Generation_Policy`: criterion names here map to master-plan `Trigger_Kind`
  (`Band≥`=Band_At_Least, `FlagCount≥`=Flag_Count_At_Least, plus PEP, Expression,
  Always, Never, **Not_Recommended**, **Rule_Hit**); `Combine (And|Or)` kept; evaluation
  remains priority order, first fire wins.

### 2.6 Keys, indexes, immutability

- Queue composite `(Status_Lkp, Tier, Priority, Opened_At)`; `Customer_Code`;
  `Transaction_Id`; probe `(Attribute_Code, Value_Normalized)`; scorecard
  `(Customer_Id, Version DESC)`; `Contract_Ref`; UQ `Case_Number`;
  UQ `(Case_Id, Contract_Event_No)`; filtered UQ active snapshot.
- Immutable after write (service-enforced, **no UPDATE path**): `Risk_Scorecard(+Detail)`,
  `Case_Decision`, `Case_Status_History`, `Case_Audit`, execution logs, locked STR
  attachments (`Is_Locked` honoured by download/delete endpoints).
- All tables: `Created_By/At`; mutable ones add `Last_Updated_By/At`.

### 2.7 Remaining tables — minimum column sets (implementer completes, following repo conventions)

These are deliberately thin in the baseline docs; build them with AT LEAST the columns
below (+ standard audit columns). No invention beyond this is needed.

| Table | Minimum columns |
|---|---|
| `Case_Status_History` | Id PK · Case_Id FK · From_Status_Lkp · To_Status_Lkp · Command · Actor_User_Id · At (immutable) |
| `Case_Audit` | Id PK · Case_Id FK · Action NVARCHAR(50) · Detail NVARCHAR(1000) · Ref_Type/Ref_Id NULL · Actor · At (immutable; non-transition actions: claim, attach, link, note, EDR start…) |
| `Case_Attachment` | Id PK · Case_Id FK · Document_Id (value key → TmX_Document) · Label · Is_Locked BIT · Uploaded_By/At |
| `Case_Note` | Id PK · Case_Id FK · Body NVARCHAR(2000) · Created_By/At |
| `Case_Party` | Id PK · Case_Id FK · Role_Cd · Party_Name · Party_Code NULL · Country_Cd NULL · Source (Snapshot\|Manual) — case-level party view (populated from snapshot + trade parties at case creation; manual adds allowed) |
| `Transaction_Map` | Case_Id FK · Transaction_Id · Added_At/By · UQ(Case_Id, Transaction_Id) — every txn associated to the case incl. attaches (Trade_Detail is the typed subset) |
| `Correlation_Rule` | Rule_Id PK · Name · Case_Type_Scope (KYC\|TBML\|Both) · Match_Context_Json (static keys + attribute codes) · Lookback_Days NULL (NULL=unlimited) · Include_Closed BIT · Action (LinkRelated\|LinkDuplicate\|AttachEvents\|FlagForReview) · Priority · Enabled |
| `Queue_Config` | Id PK · Case_Type · Tier · Role_Id (value key) · Scheme_Code — case-type→scheme binding + tier/role routing |
| `Sla_Config` | Id PK · Case_Type · Priority NULL · Tier NULL · Target_Hours · AtRisk_Threshold_Pct · Escalation_Binding NVARCHAR(50) NULL |
| `Sla_Breach_Log` | Id PK · Case_Id FK · Sla_Config_Id · Breached_At · Escalated_To NULL (immutable) |
| `Notification_Rule` | Id PK · Event (Created\|Assigned\|Escalated\|Breached\|Decided…) · Recipient_Roles_Json (≥1) · Template_Code · Enabled |
| `Notification_Log` | Id PK · Rule_Id · Case_Id NULL · Recipient · Channel · Status (Sent\|Failed) · At |
| `Mapping_Profile` | Id PK · Name · Kind (Status\|Risk\|Promotion) · Json NVARCHAR(MAX) · Version · Active |
| `Qa_Review` | Id PK · Case_Id FK · Sampled_By (Random\|StrReported\|MinTopUp) · Outcome (Pass\|Fail) NULL · Remarks NULL (required when Fail) · Reviewed_By/At — the "alongside the case" store |
| `Saved_View` | Id PK · User_Id · Screen · Name · Filter_Json — queue saved views |
| `Rule_Execution_Log` / `Algorithm_Execution_Log` | Id PK · Scorecard_Id FK · (rule: Rule_Id, Fired BIT, Skipped_Reason NULL, Outcome) / (algo: Param_Id, Raw_Value, Score, Weight, Warning NULL) (immutable) |
| `Accelerated_ReReview_Rule` | Id PK · Predicate_Json · Review_Within_Days · Priority · Enabled |
| `Risk_Recommendation_Config` | Band → recommendation text/action rows (3 seeds) |
| `Api_Call_Log` / `Workflow_Execution_Log` | existing-pattern integration/engine-projection logs (copy the dbo shapes) |

## 3. Sample records — one realistic multi-event TBML scenario

`Customer` 8812 / `CIF-000234` Helix Pharma Ltd (LE, PK) · active snapshot 5501
(PEP=Yes, Country_Of_Inc=PK, Legal_Structure=Private Ltd …).

**Case** (number written by the trigger):

| Case_Id | Case_Number | Case_Type | Status_Lkp | Tier | Assignee | Scorecard_Id |
|---|---|---|---|---|---|---|
| 4312 | TBML20261126-001 | TBML_SURV | 3 (Under review) | L2 | m.tariq | — |

**Trade_Detail** — ISSU opened the case; the AMND on the same `Contract_Ref` was
ATTACHED by correlation rule C-01 (no new case, no new number):

| Trade_Id | Transaction_Id | Case_Id | Contract_Ref | Event_Type | Event_No | Amount | Ccy |
|---|---|---|---|---|---|---|---|
| 901 | TLX00200001017 | 4312 | ILC-2026-0042 | ISSU | 1 | 2,400,000 | USD |
| 907 | TLX00200001058 | 4312 | ILC-2026-0042 | AMND | 2 | 2,900,000 | USD |

**Trade_Goods** (from `Source_Group=ILF_GoodsGrid` mapping rows):

| Goods_Id | Trade_Id | HS_Code | Description | Qty | Unit_Price | Line_Value |
|---|---|---|---|---|---|---|
| 55 | 901 | 8471.30 | Laptop computers | 1,200 | 820 | 984,000 |
| 56 | 901 | 8528.52 | Monitors 27" | 2,000 | 310 | 620,000 |

**Trade_Party** (each row provenanced to the mapping that produced it):

| Party_Id | Trade_Id | Role_Cd | Party_Name | Country | Source_Mapping_Id |
|---|---|---|---|---|---|
| 2001 | 901 | APPLICANT | Helix Pharma Ltd. | PK | 14 |
| 2002 | 901 | BENEFICIARY | Orion Trading FZE | AE | 15 |
| 2003 | 901 | DRAWEE | Helix Pharma Ltd. | PK | 17 |

**Matching_Attribute** → correlation probe:

| Id | Case_Id | Trade_Id | Attribute | Value_Normalized | Source_Mapping_Id |
|---|---|---|---|---|---|
| 7701 | 4312 | 901 | VESSEL | MV STELLAR | 21 |

**Field_Mapping** sample (incl. an Awaiting-source seed row and a grid row):

| Id | Tab | Source_Group | Source field | Target_Kind | Target | Mandatory |
|---|---|---|---|---|---|---|
| 12 | Import LC Issuance | — | ILF_LCNo | Column | Trade_Detail.Contract_Ref | Y |
| 17 | Import LC Issuance | — | ILF_DraweeName | Column | Trade_Party.Role_Cd=DRAWEE | N |
| 21 | Import LC Issuance | — | ILF_VesselName | Attribute | VESSEL | N |
| 40 | Import LC Issuance | ILF_GoodsGrid | HSCode | Column | Trade_Goods.HS_Code | Y |
| 34 | KYC Onboarding | — | KYC_CntryInc | Column | Snapshot.Country_Of_Inc | Y |
| 61 | Export Collection | — | *(awaiting source)* | Column | Trade_Party.Role_Cd=BENEFICIARY | Y |

**Case_Link** with basis-of-linkage JSON:
`{"rule":"C-02","matched":{"cif":"CIF-000234","country":"AE"},"candidate":"TBML20261019-001","lookbackDays":180,"closedIncluded":false}`

## 4. Seed migrations (M1-seed) — content inventory

| Seed | Target tables | Source | Count |
|---|---|---|---|
| Lookup types | `TmX_Lookup_Type` registry | §3 of impl doc + this row (enumerations are the seed) | **CASE_STATUS**: 1 OPEN_POOL · 2 INVESTIGATING · 3 UNDER_REVIEW · 4 ESCALATED · 5 STR_RECOMMENDED · 6 RETURNED_FOR_CLARIFICATION · 7 CLOSED (generic, disposition carries outcome) · 8 CLOSED_NO_FILING · 9 CLOSED_STR_REPORTED — closed set = {7,8,9}. **CASE_TYPE**: KYC_ONBOARDING (prefix KYC) · TBML_SURV (prefix TBML). **CASE_DISPOSITION**: Relevant · Irrelevant · AcceptedCustomer · RejectedCustomer · StrReported. **EVENT_STATUS**: Open · Confirmed · Dismissed. **CASE_TIER**: L1 · L2 · L3 · AUTH. **TRADE_PARTY_ROLE** (11 roles, 02 §2.3). **CONTRACT_EVENT_TYPE**: ISSU · AMND · PAYM · SHPT · EXTN · CANC |
| Mapping targets | `Field_Mapping` (target-only, `Is_Mandatory`) + `Attribute_Def` (VESSEL, UBO, PORT_AGENT) | ReVamp Fields sheet (57) + schema targets | ~80 rows |
| Parameters | `Risk_Parameter`, `Risk_Param_Weight` | ReVamp Parameters sheet — **28 distinct** (S# 28–30 duplicates dropped; weights redistributed 11-Dec: S#21→3, S#26→2, S#27→2; Σ=100.0 exactly) | 28 |
| Score maps | `Risk_Param_Score_Map` | LOV tabs on LR=10/MR=20/HR=30: Legal_Structure (12), Products (10), Cross_Border (3), Payment (6), Mode_Shipment (6), INTER_REGIONAL (9), ISS (58), LoB-RBA (52 w/ HS prefixes), OPA (4), Shell (No=10/Suspected=30) + bank-owned shared COUNTRY_RISK sheet | ~160+ |
| Scoring rules | `Risk_Rule` | PEP/SOE, dual-use goods, composite ESI, Shell=Yes→Force_Band HIGH, Section-F conditions (params S#19–27, e.g. X=0 low · 1<X≤2 med · X>2 high) — each dual-stage param gets weighted entry + toggleable rule | ~16 |
| Bands | `Risk_Band_Config`, `Risk_Recommendation_Config` | master plan §8.3 | 3 + 3 |
| Policy | `Case_Generation_Policy` | TBML `Flag_Count ≥ 1` (CA-NOHIT parity), KYC `Band ≥ HIGH`, `PEP = true` | 3 |
| Config | `TmX_Configuration_*` `case-management` category | impl doc §3 table | ~14 settings |
| Roles/privileges | privilege catalogue + 5 seeded roles | 01 §5 | — |
| Workflow | CaseWF_TBML + CaseWF_KYC scheme XML upload, `Queue_Config` | impl doc §7 | 2 schemes |
