# 07 — Implementation Roadmap

Rule zero: **dark ship** — every phase lands behind `Provider = OracleFccm` **in
production**; dev/QA environments run `Provider = TmxCms` so CMS endpoints are exercised
(the `provider-mismatch` guard reads per-environment config). The FCCM path must stay
regression-clean after every merge. Each phase ends: build → targeted sanity → QA
browser regression (per `SANITY_PENDING.md` conventions) → findings dispositioned before
merge.

Seed ownership per phase (resolves the 02 §4 inventory into build order): **M0** seeds
lookup types, the `case-management` config category, privileges + roles; **M1** seeds
mapping targets + attributes, the parameter catalogue + score maps + rules + bands +
policy; **M2** uploads the CaseWF schemes + `Queue_Config`.

## Phase M0 — Foundation (DB + plumbing)

1. `CMS` schema migrations: all tables (02), `TRG_Case_Number` trigger, indexes,
   the one dbo column (`TmX_Tab.Contract_Event_Type_Cd`), lookup types.
2. EF `IEntityTypeConfiguration` set + DbContext wiring.
3. `case-management` configuration category (+ `Fccm.*` keys re-homed unchanged),
   provider router branch in the generic CaseManagement controller, privilege catalogue
   + seeded roles (surfacing filter by provider).
4. Verify probes: FCCM connection (existing) + `CmsReadiness` (schema present, active
   model, bands contiguous, scheme uploaded, STR identifiers set).

Exit gate: CmsReadiness probe runs (red is fine — nothing seeded yet); FCCM regression
clean.

## Phase M1 — Mapping + scoring (the engine before the cases)

1. `FieldMappingService` (incl. `Source_Group` grid fan-out + provenance stamping) +
   Mappings/Attributes config screens + endpoints (incl. `Preview`, `Coverage`,
   `BulkByTarget`).
2. M1-seed: lookup types, mapping targets (Awaiting-source), 28-parameter catalogue +
   LOV score maps + COUNTRY_RISK sheet + Section-F rules + bands + policy + config
   settings (02 §4 inventory; 05 §4 corrections).
3. `SnapshotService` + `ScoringEngine` + execution logs. In M1 the assessment
   transaction ends at scorecard + policy EVALUATION (verdict logged, **no case insert**
   — case creation is M2; the policy evaluator runs in log-only mode until then).
   `ReconciliationService` SKELETON ships here too (the M1 exit gate needs it; M4 only
   hardens it).
4. Risk Models / Parameter Library / Score Maps / Rule Management (+ dry-run) /
   Thresholds / Case Generation Policy screens.
5. Assessments screen + endpoints.

Exit gate: known customer scores match hand-calc from the Bank's sheet (08 §rule tests);
Σ-weight publish check enforces 100; dual-run reconciliation job compares FCCM vs CMS
bands on a UAT sample.

Dependency: **mapping workshop output** (which dynamic field = which role/target per
product) to convert Awaiting-source rows — UI works before the workshop, go-live
coverage blocks per product until done.

## Phase M2 — Case core + workflow

1. `CaseGenerationService` + `CorrelationEngine` (C-01 attach first — it runs before
   creation) + `Case_Link`/matched-context.
2. CaseWF schemes (TBML, KYC) uploaded; CheckRole + no-self-approval rule providers;
   `Queue_Config` + inbox fan-out; `CaseCommandService` (Commands/Execute).
3. Queue screen, case workspace (all tabs, stepper, mandatory-comment dialogs, EDR
   action), Customer 360 (3 tabs incl. compare-any-two), Correlation Rules + Workflow &
   Queues screens.

Exit gate: E2E onboarding→assessment→case→decision→closure incl. send-back and
no-self-approval (08 E2E-1/2); multi-event attach proves one case, ordered events.

## Phase M3 — STR + QA + notifications/SLA

1. `StrFileService` + `GenerateStrFile` engine action + locked attachment handling +
   `Str_Sequence`.
2. STR statuses/commands in both schemes; `RespondToOnboarding` action.
3. QA sampler + QA screen; `CaseSlaScannerService` + escalation bindings + SLA screen;
   `NotificationDispatcher` + Notifications screen (rules + delivery log).

Exit gate: STR file validates against the Bank's XSD for BOTH case types; invalid data
rolls back visibly; SLA auto-escalation observed on a shortened timer.

## Phase M4 — Hardening & cut-over readiness

Dual-run reconciliation hardening, legacy-data approach per spec §10, AG1–AG12
audit-gate walkthrough in UAT, cut-over rehearsal (flip to `TmxCms`, in-flight FCCM
cases finish in FCCM via ledger `Case_Source`), rollback rehearsal (flip back).

## Dependency graph

```mermaid
flowchart LR
    M0[Schema + config + router] --> M1[Mapping + scoring + seeds]
    M1 --> M2[Cases + workflow + correlation]
    M2 --> M3[STR + QA + SLA + notifications]
    M3 --> M4[Dual-run + audit gates + cut-over]
    W[Bank mapping workshop] -.unblocks coverage.-> M1
    X[goAML entity/branch ids] -.unblocks Verify.-> M3
```

External blockers (09 §open): mapping workshop (M1 coverage), goAML registration
particulars (M3), FCCM calibration export (M1 seed validation), QA authorizer creds
(test coverage), graveyard final drop before M1.
