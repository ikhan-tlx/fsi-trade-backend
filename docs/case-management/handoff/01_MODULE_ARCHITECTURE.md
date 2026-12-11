# 01 — Module Architecture & Integration with the Existing Application

## 1. Purpose and scope

CMS replaces the Oracle FCCM dependency with an internal module covering:

- **KYC onboarding risk assessment** — on every KYC approval/modification the module
  snapshots the customer, scores them on a versioned two-stage risk model, and opens a
  KYC case when generation policy fires. Customers are onboarded ONCE; scorecard history
  is versioned per customer.
- **TBML surveillance cases** — every flagged trade transaction produces (or attaches to)
  a TBML case carrying typed trade facts, goods lines and role-coded parties.
- **Investigation workflow** — claim/pool, tiered analyst escalation (L1→L2→L3),
  authorizer review, maker-checker, segregation of duties, the four signed STR statuses,
  goAML STR file generation, post-closure QA sampling.
- **Configuration suite** — 12 maker-checker'd config screens (models, parameters, score
  maps, rules, policy, bands, correlation, SLA, mappings, workflow binding, notifications,
  module settings).

Out of scope (spec §11): RFI module, graph/network visualisation, bulk re-score,
retrospective application of newly registered matching attributes, STR amendments,
automatic FIU submission (manual portal upload).

## 2. Where it lives

```text
FSI.Trade.Compliance (existing .NET 8 solution)
├── Services/FSI.Trade.Compliance.API            ← new CmsControllers (thin)
├── Services/FSI.Trade.Compliance.Application    ← new Features/Cms/** (CQRS handlers)
├── Services/FSI.Trade.Compliance.Infrastructure ← new Cms/** (EF configs, engines, jobs)
├── database/migrations/casemanagement/          ← new numbered SQL migrations (CMS schema)
tmx-finance-frontend-revamp (existing React/Vite)
└── src/features/cms/**                          ← new screens + cms-api.ts slices
```

Extraction-ready module rule: FKs only inside the `CMS` schema; **cross-boundary
references by value** (`Transaction_Id`, `Customer_Code`, `Process_Instance_Id`,
`Flag_Scope_Id`) — never FK into `dbo`/`workflow`.

## 3. Component map

```mermaid
flowchart TD
    FE[Frontend - 18 CMS screens<br/>src/features/cms] --> API["/api/v1/Cms/* controllers<br/>RequiresPrivilege on every route"]
    FE --> RTR["/api/v1/CaseManagement/*<br/>provider router (existing controller)"]
    RTR -- "Provider=OracleFccm" --> FCCM[Existing FCCM integration<br/>UNTOUCHED]
    RTR -- "Provider=TmxCms" --> SVC
    API --> SVC[Application services - Features/Cms]
    SVC --> SCORE[Scoring engine<br/>two-stage, versioned]
    SVC --> WF[CaseWF on EXISTING workflow engine<br/>schemes: CaseWF_TBML, CaseWF_KYC]
    SVC --> CORR[Correlation engine<br/>link · attach · dedupe]
    SVC --> STRG[STR generator<br/>goAML XML + XSD validate]
    SCORE --> DB[(CMS schema)]
    WF --> DB
    CORR --> DB
    STRG --> DOC[IDocumentStorage → TmX_Document<br/>EXISTING]
    DB -. "Field_Mapping bridges" .- DBO[(dbo — TmX transactions,<br/>TmX_Tab, customer master)]
    BG[Background hosted services:<br/>SLA scanner · escalation timers ·<br/>notification dispatcher · QA sampler ·<br/>reconciliation（dual-run）] --> DB
```

## 4. Major components and responsibilities

| Component | Responsibility | New/Existing |
|---|---|---|
| Provider router | Routes `/api/v1/CaseManagement/*` to FCCM or CMS from DB config (restart-apply) | Existing controller + new router branch |
| Field-mapping service | Translates per-tab dynamic TMX fields → typed CMS columns/attributes; applies `Source_Group` grid fan-out; records `Source_Mapping_Id` provenance | New |
| Scoring engine | Snapshot → Stage 1 algorithm (Σwᵢsᵢ/Σwᵢ) → Stage 2 rules → HigherWins → band → immutable scorecard + execution logs | New |
| Case service | Case creation (policy evaluation, DB-trigger numbering), claim/reassign, commands via engine | New |
| Correlation engine | Static-key + attribute matching, link/attach/duplicate/flag actions, `Matched_Context_Json` | New |
| CaseWF | Case lifecycle on the **existing workflow engine** (`workflow` schema): two uploaded XML schemes; commands, role gates, AppDelay timers, actions | Existing engine, new schemes + rule-provider guards + 2 actions |
| STR generator | `GenerateStrFile` action: sequence → goAML XML → XSD validate → store locked → close (one DB transaction) | New |
| Config suite | 12 screens over new CMS config tables + existing `TmX_Configuration_*` category | New screens, existing framework |
| Background services | SLA scanner, escalation timers, notification dispatcher, QA sampler, reconciliation | New hosted services, existing patterns |

## 5. User roles and permissions (seed)

Privilege catalogue: `Cases.View / Operate / Authorize / ReportStr / Qa`,
`RiskConfig.Manage / Override` (Override = scorecard score-override feature),
`Workflow.Manage` (Workflow & Queues screen), `Reports.View` (Reports screen), plus tab
privileges `Cases.Tab.Onboarding / Comparison / Events / TradeDetails / Narrative /
Notes / Parties / Documents / Related / Audit`.

| Seeded role | Privileges |
|---|---|
| Case Analyst L1 / L2 / L3 | `Cases.View`, `Cases.Operate` (tier via queue routing) |
| Case Authorizer (L1–L3) | `Cases.View`, `Cases.Authorize` |
| CCO | `Cases.View`, `Cases.Authorize`, `Cases.ReportStr` |
| QA Reviewer | `Cases.View`, `Cases.Qa` |
| Configuration Administrator | `RiskConfig.Manage`, `Workflow.Manage` |
| (existing) IT Admin | any of the above via Role Management, as the Bank assigns |

Rules: privileges surface in Role Management **only when `Provider=TmxCms`** (the
privilege-entities endpoint filters the CMS group otherwise) but `[RequiresPrivilege]`
is always enforced. Segregation of duties: self-approval blocked by BOTH an engine rule
and a service guard (`Cms.SelfApprovalBlock`, AG3). Config writes = `RiskConfig.Manage`
AND maker-checker approval by a second user.

## 6. Functional workflows (summary — full detail in 06)

1. **KYC onboarding** → assessment → scorecard → policy → (maybe) KYC case → investigate
   → authorize → close → `RespondToOnboarding` writes outcome to the dbo ledger.
2. **TBML flagged transaction** → correlation (attach to open contract case or new case)
   → investigate (flags = `Case_Event` rows) → recommend → authorize → close / STR.
3. **STR branch** (both types): Recommend STR → STR RECOMMENDED → authorizer: Return for
   Clarification / Close without Filing / Report STR and Close (locked goAML file).
4. **EDR** — initiated from case review (not standalone): re-KYC loop back through the
   Trade Repository, producing the next scorecard version with case provenance.
5. **Post-closure QA sampling** — configured %, plus all STR-reported; outcome recorded
   alongside the immutable case.

## 7. Integration with the existing application — reuse table

**This is the no-duplication contract. Build NONE of these.**

| Need | Existing component to reuse | How CMS uses it |
|---|---|---|
| Runtime settings | DB-managed Configuration Management (`TmX_Configuration_*`, maker-checker, history, Verify chips) | New `case-management` category (settings list: impl doc §3) with `Provider_Scope` visibility |
| Config approval | `TmX_Request` submit/approve maker-checker flow | Every CMS config POST creates a pending request |
| Workflow | Existing engine in `workflow` schema + Process Designer + `Command_Application_Status_Mapping` + rule providers + AppDelay timers + `FillApprovers`/`IsApproveComplete` + `WorkflowInboxSynchronizer` | Two new schemes; new CheckRole/no-self-approval rule guards; two new actions (`GenerateStrFile`, `RespondToOnboarding`); `Queue_Config` fan-out |
| Lookups | `TmX_Lookup_Type` registry | New types: `CASE_STATUS` (incl. 4 STR statuses), `CASE_DISPOSITION`, `EVENT_STATUS`, `CASE_TIER`, `TRADE_PARTY_ROLE`, `CONTRACT_EVENT_TYPE` |
| Documents | `IDocumentStorage` → `TmX_Document` | Case attachments bridge; STR file stored locked (`Case_Attachment.Is_Locked=1`) |
| Notifications | `TmX_Notification` + SignalR | Dispatcher evaluates `Notification_Rule`, delivers through it, logs to `Notification_Log` |
| AuthZ | `[RequiresPrivilege]` attribute + Role Management + privilege-entities endpoint | New privilege group `Cases.*`/`RiskConfig.*` |
| Dynamic fields | TenantFieldSetup / tab field definitions (`dbo.TmX_Tab` + field setup) | `Field_Mapping.Source_Udf_Path` points at them; **one dbo migration**: nullable `TmX_Tab.Contract_Event_Type_Cd` |
| Era lineage | `dbo.KycCaseRequest` ledger (`Case_Source`) | Mixed-era history reads; `RespondToOnboarding` writes back `Rcmnd_To_Onbrd` + band |
| SLA pattern | Existing transaction SLA service pattern | Case SLA scanner clones the pattern over `CMS.Sla_Config` |
| FE scaffolding | RTK Query slices, feature folders, grid/toolbar/drawer components, theme tokens | 04 maps every screen to the live idioms the prototype replicates |

## 8. What must NOT change

- FCCM code path behaviour (runs until cut-over; `Fccm.*` config keys re-homed unchanged).
- Workflow engine internals (schemes/designer only).
- Existing dbo tables — except the single nullable column `TmX_Tab.Contract_Event_Type_Cd`.
- Response envelope, URL versioning, privilege enforcement conventions.
