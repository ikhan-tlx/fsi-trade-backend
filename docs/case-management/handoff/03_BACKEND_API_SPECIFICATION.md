# 03 — Backend & API Specification

Conventions (existing, non-negotiable): URL versioning `/api/v1/...`, standard response
envelope `{ status: { code, message }, data }`, `[RequiresPrivilege]` on every endpoint,
CQRS handlers under `Application/Features/Cms/**`, thin controllers, Serilog logging,
config writes through the `TmX_Request` maker-checker flow (POST ⇒ 202 pending-approval).

## 1. Service classes and responsibilities

| Service (Infrastructure/Cms) | Responsibility |
|---|---|
| `FieldMappingService` | Load mapping rows per tab (cached, version-stamped); apply to a transaction: single-field rows → `Trade_Detail`/snapshot columns; `Source_Group` rows → one `Trade_Goods` row per grid row; role-coded rows → `Trade_Party` (same role = same row); attribute rows → `Matching_Attribute` (normalised on capture); stamp `Source_Mapping_Id` everywhere. All inside the caller's transaction. |
| `SnapshotService` | Freeze customer facts: INSERT new `Case_Customer_Snapshot` + flip previous `Is_Active` (single txn); provenance columns set. |
| `ScoringEngine` | Two-stage assessment (05 for math): resolve active model by snapshot `Jurisdiction × Customer_Type` → algorithm stage → rule stage → HigherWins → band → write immutable `Risk_Scorecard(+Detail)` + both execution logs. Synchronous, in-process. |
| `CaseGenerationService` | Evaluate `Case_Generation_Policy` (priority order, first fire wins) → correlation pre-check (C-01 attach) → INSERT `CMS.Case` (trigger assigns number; re-select id/number) → run correlation rules → emit CaseCreated event. |
| `CorrelationEngine` | Probe static keys + `Matching_Attribute` index per active rule (scope, lookback, closed-inclusion) → actions: link-related / link-duplicate / attach-events / flag-for-review; write `Case_Link` + `Matched_Context_Json`. |
| `CaseCommandService` | `GET Commands` (engine-legal commands for user+state) and `Execute` (validate privilege + self-approval guard + mandatory comment → engine transition → `Case_Decision` + `Case_Status_History`). |
| `StrFileService` | `GenerateStrFile` action (06 §STR): `Str_Sequence` → goAML XML from case/snapshot/trades/parties → validate against the Bank's XSD at `cms docs/goAMLReportDataSchema.xsd` (fail ⇒ throw ⇒ transition rolls back) → `IDocumentStorage` → `TmX_Document` + `Case_Attachment(Is_Locked=1)`; persists `Case.Str_Reference`. Field→goAML element mapping = open item O-11 (blocks M3 content, not M3 scaffolding). KYC-case related-trades selection: the customer's `Trade_Detail` rows in the goAML-configurable lookback (default: all). |
| `OnboardingResponseService` | `RespondToOnboarding` action: write `Rcmnd_To_Onbrd` + band to `dbo.KycCaseRequest` ledger on KYC closure. |
| `QaSamplingService` | On close + daily sweep: include ALL STR-reported + random `Cms.Qa.SamplingPercent` per closed case; monthly top-up to `Cms.Qa.MinPerMonth` sampled cases if the random draw fell short; writes `Qa_Review` rows (outcome recorded alongside, never inside, the case; Remarks REQUIRED when Outcome=Fail). |
| Hosted services | `CaseSlaScannerService` (interval; breaches, heat, arm AppDelay timers), `NotificationDispatcher` (rule → `TmX_Notification`/SignalR → `Notification_Log`), `ReconciliationService` (dual-run band compare while enabled). |

## 2. API inventory (per screen mapping in 04 §matrix)

### Cases

| Method + route | Purpose | Privilege |
|---|---|---|
| `GET /api/v1/Cms/Cases` | Queue: filters `type,status,tier,sla,assignee,q,savedView`; paging `page,size,sort` | `Cases.View` |
| `GET /api/v1/Cms/Cases/{caseNumber}` | Workspace payload (header + tab availability) | `Cases.View` |
| `POST /api/v1/Cms/Cases/{id}/Claim` | Pool → mine; fails if already claimed | `Cases.Operate` |
| `POST /api/v1/Cms/Cases/{id}/Reassign` | `{assigneeUserId, reason}` | `Cases.Authorize` |
| `GET /api/v1/Cms/Cases/{id}/Commands` | Engine-legal commands for THIS user+state (drives the action bar) | `Cases.View` |
| `POST /api/v1/Cms/Cases/{id}/Execute` | Execute workflow command (below) | per command |
| `GET/POST …/{id}/Events·Narrative·Notes·Links·Documents·Audit` | Tab reads/writes (writes: `Cases.Operate` + tab privilege) | tab privs |

**Command catalogue** (identifier → decision type → who → parameters). The action bar
renders ONLY `GET Commands`; this table is the server-side truth:

| Command | Decision_Type | Privilege | Parameters |
|---|---|---|---|
| `Save` | — (Case_Audit only, no decision row, no transition) | `Cases.Operate` | — |
| `RequestInfo` | RequestInfo | `Cases.Operate` | — |
| `Escalate` | Escalate | `Cases.Operate` | targetTier? |
| `RecommendClosure` | Recommend | `Cases.Operate` | proposedDisposition |
| `RecommendStrFiling` | RecommendStr | `Cases.Operate` (analyst action) | — |
| `ReturnForClarification` | SendBack | `Cases.Authorize` | — |
| `CloseIrrelevant` / `CloseRelevant` | Approve (+Disposition) | `Cases.Authorize` | — |
| `CloseAcceptedCustomer` / `CloseRejectedCustomer` (KYC) | Approve (+Disposition) | `Cases.Authorize` | — |
| `CloseWithoutFiling` | CloseNoFiling | `Cases.Authorize` OR `Cases.ReportStr` | justification = the comment |
| `ReportStrAndClose` | ReportStrAndClose | `Cases.Authorize` OR `Cases.ReportStr` (impl doc §5: whoever holds either may act; seed CCO holds both) | narrativeVersion (which narrative version is embedded in the STR report) |
| `StartEdr` | Escalate→EDR (audit + scorecard trigger) | `Cases.Operate` | reason |

`Case_Decision.Decision_Type` enum extends the impl-doc set with `RequestInfo`
(recorded in 09). Every command except `Save` writes a decision row; ALL require a
comment.

**Trigger wiring into the existing app** (where CMS gets invoked — same seams FCCM uses
today, branched by `Provider`): (a) the KYC onboarding approval pipeline (today: calls
the FCCM submit path, ledger `KycCaseRequest`) → when `TmxCms`: `SnapshotService` +
`ScoringEngine` + policy, synchronously, ledger row written either way; (b) KYC
modification / watch-list field change (existing update pipeline) → same; (c) the
flagged-transaction event (auto-flag pipeline that today feeds FCCM staging) → when
`TmxCms`: `FieldMappingService` + C-01/`CaseGenerationService`; (d) EDR = workspace
command `StartEdr` → re-KYC loop → (a) fires on its approval with trigger=EDR +
case provenance.

`Execute` request/response + validation:

```json
POST /api/v1/Cms/Cases/4312/Execute
{ "command": "ReportStrAndClose",
  "comment": "STR grounds verified against narrative v2; filing authorized.",
  "parameters": { "narrativeVersion": 2 } }

200 → { "status": {"code":200}, "data": { "caseNumber":"TBML20261126-001",
        "status":"CLOSED_STR_REPORTED", "strReference":"STR-2026-0007" } }
```

Validation: command ∈ `GET Commands` result (else 409 `command-not-available`);
`comment` non-empty ≤1000 (400 `comment-required` — EVERY command requires it);
self-approval guard: actor ≠ recommender of the pending recommendation when
`Cms.SelfApprovalBlock=true` (403 `self-approval-blocked`); STR commands additionally
require `Cases.Authorize`/`Cases.ReportStr`. DB ops: engine transition +
`Case_Decision` insert + `Case_Status_History` insert (+ command-specific action) in ONE
transaction. Errors: 422 `str-generation-failed` (XSD detail surfaced, case stays open).

### Assessments / Customer 360 / QA / STR

| Method + route | Purpose |
|---|---|
| `GET /api/v1/Cms/Assessments` | All scoring events (trigger, re-review reason, dual scores, band, policy verdict, case link) |
| `GET /api/v1/Cms/Assessments/{id}` | Scorecard + `Risk_Scorecard_Detail` rows + fired rules |
| `POST /api/v1/Cms/Assessments/Refresh` | `{customerCode, trigger: "Refresh"\|"Edr", reason, caseId?}` — manual re-assessment (`Cases.Operate`); `caseId` carries EDR case provenance onto the new scorecard |
| `POST /api/v1/Cms/Assessments/{id}/Override` | `{overrideScore, reason}` — scorecard score override (master-plan feature; priv `RiskConfig.Override`; writes Override_* columns, original stays visible) |
| `GET /api/v1/Cms/Customers/{code}` | 360: profile (active snapshot + provenance), stats, cases, trades, relationships, screening |
| `GET /api/v1/Cms/Customers/{code}/Scorecards` | Version history |
| `GET /api/v1/Cms/Customers/{code}/Compare?a=3&b=5` | Any-two comparison (per-parameter deltas) |
| `GET /api/v1/Cms/Qa` · `POST /api/v1/Cms/Qa/{caseId}/Outcome` | Sampled queue · `{outcome: Pass|Fail, remarks}` (`Cases.Qa`; case immutable) |
| `GET /api/v1/Cms/Str/{caseId}/File` | Locked STR download — byte-identical; 403 unless `Cases.View`; delete always 405 |

### Configuration (all: GET read + POST maker-checker submit; `RiskConfig.Manage`)

`/api/v1/Cms/Config/` → `Models` (+ `{id}/Publish`, `{id}/Copy`) · `Parameters` ·
`ScoreMaps` (+ `Import` for FCCM export) · `Rules` (+ `DryRun {customerCode}` → per-rule
fire trace) · `Policies` · `Bands` (contiguity validated server-side) ·
`CorrelationRules` · `Sla` · `Mappings` (+ `Products`, `Fields?tabId=`, `Preview`,
`Coverage`, **`BulkByTarget`**) · `Attributes` · `Notifications`.

`BulkByTarget` (new, 09-Dec — destination-first multi-source mapping; NO schema change):

```json
POST /api/v1/Cms/Config/Mappings/BulkByTarget
{ "target": { "kind":"Column", "column":"Trade_Party", "roleCd":"BENEFICIARY" },
  "sources": [ { "tab":"Import LC Issuance", "field":"ILF_BeneName" },
               { "tab":"LC Amendment",       "field":"AMD_BeneName" },
               { "tab":"Export Collection",  "field":"EXC_DraweeName" } ] }
→ 202 { "status":{"code":202,"message":"pending-approval"}, "data":{"requestId":20311,"rowCount":3} }
```

Fans out into N ordinary `Field_Mapping` rows inside ONE `TmX_Request`. Validation:
every `(tab, field)` must exist in that tab's field setup; duplicate mapping (same tab +
source already mapped, any status incl. pending) ⇒ 409 `duplicate-mapping` unless
`"allowDuplicate": true`.

Config publish validations worth naming: Models publish blocked unless Σ weights = 100.0
(400 `weights-not-100`, returns the Σ); Bands reject gaps/overlaps (400
`bands-not-contiguous`); Mappings preview runs the mapper read-only over a sample
transaction and returns the would-be `Trade_Detail/Party/Goods` rows.

**Config CRUD semantics** (uniform across `/Config/*`): one POST shape
`{ "action": "Create"|"Update"|"Delete", "id": <when Update/Delete>, "payload": {...} }`
→ `TmX_Request`; GET returns current + pending-badge metadata. Workflow & Queues routes:
`GET/POST Cms/Config/Queues` (priv `Workflow.Manage`); Contract-events tab writes the
`TmX_Tab.Contract_Event_Type_Cd` through `POST Cms/Config/Mappings/ContractEvents`
(maker-checker, priv `RiskConfig.Manage`); Profiles: `GET/POST Cms/Config/Profiles`
(+ `Export/{id}`, `Import`).

**Remaining read endpoints** (thin, for 04's matrix): `GET Cases?view=stats` returns
`{ kpis: {open, overdueCount, byBand[], byType[]}, slaHeat[], myWorkload }`;
`GET/POST Cms/SavedViews` (per-user queue views); `GET Cms/Cases/Export` (CSV of current
filter); `GET Cms/Reports/*` and `GET Cms/Audit` reuse the existing report/audit
infrastructure (grids over `Case_Audit`/`Notification_Log`/engine projection). Workspace
tab payloads are plain DTOs of their 02 tables; Documents upload goes through the
existing document upload endpoint + `POST {id}/Documents {documentId, label}` to attach;
attachment delete is allowed only while `Is_Locked=0`. FE resolves `{id}` from the
`GET Cases/{caseNumber}` response (`caseId` field) — routes use the number, actions use
the id.

### Provider-routed (existing controller — extend, don't fork)

`/api/v1/CaseManagement/*` keeps today's contract; the router branches on
`Provider` config. FCCM branch untouched.

## 3. Transaction boundaries (the ones that matter)

| Operation | One DB transaction containing |
|---|---|
| Assessment | snapshot insert + active flip → scorecard + detail + logs → policy evaluation → (maybe) case insert + correlation links |
| Case insert | policy check → `INSERT CMS.Case` (trigger numbers it) → correlation attach/link writes |
| C-01 attach | `SELECT … WITH (UPDLOCK, HOLDLOCK)` open case by `Contract_Ref` → insert `Trade_Detail` with `Contract_Event_No = max+1` (unique index `(Case_Id, Contract_Event_No)` backstops) |
| Execute command | engine transition + decision + status history + command action (STR gen / respond-to-onboarding) — any failure rolls back the WHOLE command (case stays open on STR failure) |
| Config approve | `TmX_Request` approve → target-table write + version bump + history |

## 4. Exception handling

Standard envelope errors; never leak stack traces. Named business errors:
`command-not-available` 409 · `comment-required` 400 · `self-approval-blocked` 403 ·
`str-generation-failed` 422 (with XSD violation list) · `duplicate-mapping` 409 ·
`weights-not-100` 400 · `bands-not-contiguous` 400 · `case-already-claimed` 409 ·
`document-locked` 405 · `provider-mismatch` 409 (CMS endpoint hit while FCCM active —
guard on mutating endpoints). Background services: catch-log-continue per tick
(pattern: existing `PeriodicReviewService`); scoring failures surface to the caller
(assessment is synchronous).

## 5. Background jobs summary

| Job | Schedule | Reads/Writes |
|---|---|---|
| CaseSlaScanner | every `Cms.Sla.ScanIntervalMinutes` (new config setting, default 5) | `Sla_Config` → `Sla_Breach_Log`, arms engine AppDelay timers, dashboards |
| NotificationDispatcher | on case events (in-proc handler) | `Notification_Rule` → `TmX_Notification`/SignalR → `Notification_Log` |
| QaSampler | on close + daily | closed cases → QA queue |
| Reconciliation | per assessment while `Reconciliation.Enabled` | FCCM vs CMS band compare → scorecard reconciliation cols |

Deliberately NOT jobs (transactional): case numbering, STR generation.
Retired with FCCM at cut-over: staging feed, `KycCaseRequest.AwaitingCaseId` poller,
risk-category poller.
