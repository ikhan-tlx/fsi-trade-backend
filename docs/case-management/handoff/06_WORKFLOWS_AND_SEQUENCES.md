# 06 — End-to-End Workflows & Sequences

Engine note: all case lifecycles run on the EXISTING workflow engine via two uploaded XML
schemes (`CaseWF_TBML`, `CaseWF_KYC`), mapped per `CMS_IMPLEMENTATION_DOCUMENT.md §7.3`
(commands → `Command_Application_Status_Mapping`, CheckRole rules, AppDelay timers from
`Sla_Config`, inbox fan-out via the `WorkflowInboxSynchronizer` pattern, actions
`GenerateStrFile` / `RespondToOnboarding`).

## 1. KYC onboarding → assessment → case → closure

```mermaid
sequenceDiagram
    participant TMX as TMX Repository (existing)
    participant MAP as FieldMappingService
    participant SCORE as ScoringEngine
    participant POL as CaseGeneration
    participant WF as CaseWF_KYC
    participant LED as dbo.KycCaseRequest

    TMX->>MAP: KYC onboarding approved (trigger)
    MAP->>MAP: apply mapping rows (tab=KYC Onboarding)
    MAP->>SCORE: new Case_Customer_Snapshot (Is_Active flipped)
    SCORE->>SCORE: Stage 1 Σwᵢsᵢ/Σwᵢ → Stage 2 rules → HigherWins → band
    SCORE->>SCORE: write Risk_Scorecard + Detail + logs (immutable)
    SCORE->>POL: evaluate Case_Generation_Policy
    alt criterion fires (e.g. Band ≥ HIGH)
        POL->>POL: INSERT CMS.Case (TRG_Case_Number → KYC20261126-001)
        POL->>WF: start instance (Process_Instance_Id stored by value)
        WF-->>WF: pool → claim (L1) → investigate → recommend → authorize
        WF->>LED: RespondToOnboarding (Rcmnd_To_Onbrd + band) on closure
    else no criterion
        POL-->>LED: outcome written, no case
    end
```

Error handling: scoring is synchronous — a thrown mapping/scoring error fails the
assessment call visibly (no half-written scorecard: one transaction). Missing optional
values degrade per 05 §1 (logged, contribution 0), never crash.

## 2. TBML flagged transaction → case or attach (multi-event contract)

```mermaid
flowchart TD
    A[Flagged TMX transaction] --> B[FieldMappingService:<br/>typed trade facts + goods grid + role parties + attributes]
    B --> C{C-01: open TBML case with<br/>same Contract_Ref?}
    C -- yes --> D[ATTACH: Trade_Detail into that case<br/>Contract_Event_No = max+1<br/>Event_Type from TmX_Tab<br/>no new case, no new number]
    C -- no --> E{Case_Generation_Policy<br/>Flag_Count ≥ 1}
    E -- fires --> F[INSERT CMS.Case<br/>trigger numbers TBML20261126-001<br/>Trade_Detail Event_No=1]
    F --> G[Correlation rules C-02..C-04:<br/>link related / duplicate / flag<br/>Case_Link + Matched_Context_Json]
    G --> H[CaseWF_TBML starts → pool]
    D --> I[Case_Audit: attach recorded<br/>workspace shows ISSU then AMND]
    E -- none --> J[No case - flags remain queryable]
```

## 3. Investigation & decision (both types — tiers per CaseWF_TBML)

```text
pool → Claim (analyst, L1) → Investigate
  commands: Save · Request Info · Escalate (L1→L2→L3; SLA AppDelay auto-escalates)
          · Recommend Closure · Recommend STR Filing (→ STR_RECOMMENDED)
  every command = mandatory comment → Case_Decision
→ Pending Review (Authorizer; self-approval blocked)
  commands: Return for Clarification (→ RETURNED_FOR_CLARIFICATION, back to analyst)
          · Close — Irrelevant / Relevant (disposition)
          · Close without Filing (overrules STR rec; justification)
          · Report STR and Close (→ §4)
→ Closed → KYC-origin: RespondToOnboarding → QA sampler may select the case
```

EDR: initiated FROM case review (workspace action; reason + mandatory comment) → re-KYC
loop through the Trade Repository → next scorecard version carries case provenance.

## 4. Report STR and Close — one transaction, fails loudly

```mermaid
sequenceDiagram
    participant AUTH as Authorizer
    participant CMD as CaseCommandService
    participant WF as Engine transition
    participant STR as StrFileService
    participant DOC as IDocumentStorage/TmX_Document

    AUTH->>CMD: Execute ReportStrAndClose + comment
    CMD->>CMD: guards: command legal · comment · privilege · not self-approval
    CMD->>WF: begin transition (ONE DB transaction)
    WF->>STR: GenerateStrFile action
    STR->>STR: allocate Str_Sequence → STR-2026-0007
    STR->>STR: build goAML XML (case, snapshot-as-scored, txns+parties;<br/>KYC: customer's related trades; entity/branch ids from config)
    STR->>STR: validate against XSD
    alt invalid
        STR-->>WF: throw → WHOLE transition rolls back
        WF-->>AUTH: 422 str-generation-failed (+violations) — case stays open
    else valid
        STR->>DOC: store file → Case_Attachment Is_Locked=1
        WF->>WF: status CLOSED_STR_REPORTED + Case_Decision + history
        WF-->>AUTH: 200 (strReference) — re-download byte-identical forever
    end
```

Amendments out of scope; submission = manual FIU portal upload.

## 5. Configuration change (maker-checker — every config screen)

```text
Maker edits (e.g. new parameter / mapping BulkByTarget / weight change)
→ POST … → TmX_Request created → 202 requestId → UI shows PENDING badge + locked control
→ Checker (second user, RiskConfig.Manage) approves in Requests
→ target rows written + Version bump + history → consumers re-read (mapping cache by version)
Rejection → nothing written, maker notified.
```

## 6. SLA & escalation (background)

Scanner tick: read open cases × `Sla_Config` → compute time-left (feeds queue bars +
dashboard heat) → at-risk notify → breach: write `Sla_Breach_Log` + notification + ensure
engine AppDelay timer armed → timer fire = Escalate transition (L1→L2, L2→L3+MLRO) —
recorded in `Case_Status_History` like any transition.

## 7. QA post-closure sampling

Case closes → sampler: include if STR-reported, else random `Cms.Qa.SamplingPercent`
(+ `MinPerMonth` top-up) → QA queue row → QA records outcome + remarks
(`POST Qa/{caseId}/Outcome`) → stored ALONGSIDE the case (case itself immutable; reopen
view proves unchanged).
