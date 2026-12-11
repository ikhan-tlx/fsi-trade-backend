# 08 — Testing Strategy

Pattern: per phase — unit (engines, services) → API (contract + validation) → QA-agent
browser regression (existing convention). Below are the named cases with inputs and
expected results; IDs are referenced by the roadmap exit gates.

## 1. Business-rule / calculation tests (unit — ScoringEngine)

| ID | Input | Expected |
|---|---|---|
| CALC-01 | 05 §2 table (6 params, Σw=100, Σws=760) | S_algo=76.0; 6 detail rows with exact contributions; band HIGH |
| CALC-02 | A customer whose Stage 1 lands at 52.0 (MEDIUM) and PEP=Yes fires the Force_Score-70 rule | effective 70.0 HIGH; scorecard shows both stage scores + firing rule id in Rule_Execution_Log |
| CALC-03 | Force_Band HIGH via stop-on-match rule pri 1; later rules NOT evaluated | band HIGH; Rule_Execution_Log shows pri-1 fired, pri-2+ skipped |
| CALC-04 | Boundary: effective score exactly 40.0 / 69.999 / 70.0 | MEDIUM / MEDIUM / HIGH — banding on the UNROUNDED value (display may show 70.0 for the middle case) |
| CALC-11 | Normalisation: production sheets (10/20/30, Score_Scale_Max=30), Σws/Σw=22.0 | S_algo = 73.3 on 0–100; same customer on a 0–10 model scales identically |
| CALC-12 | Two Force_Score rules fire (floors 60, 75) + one Force_Band HIGH | effective floor 75; band HIGH (riskiest of pinned/floor bands) |
| CALC-05 | Optional parameter value missing | contribution 0 + `value-missing` log row; assessment succeeds |
| CALC-06 | LOV value with no score-map row | score 0 + `unmapped-value` log; Score Maps screen flags it |
| CALC-07 | Model-override sheet row (9) vs global row (8) for the same value | override wins: Mode of shipment scores 9 |
| CALC-08 | Seed catalogue hand-calc: a UAT customer scored by hand from the Bank sheet | engine matches to 0.1 (M1 exit gate) |
| CALC-09 | Σ weights ≠ 100 on publish attempt | 400 `weights-not-100`; model stays Draft |
| CALC-10 | Disabled rule (Enabled=0) matching predicate | does NOT fire; log notes skipped-disabled |

## 2. Case generation / correlation

| ID | Scenario | Expected |
|---|---|---|
| CORR-01 | Flagged TBML txn, no open case for Contract_Ref | new case, trigger number `TBML<today>-001`, Event_No=1, Event_Type from TmX_Tab |
| CORR-02 | Second txn, same Contract_Ref, case open (AMND tab) | ATTACHED: same Case_Id, Event_No=2, Event_Type=AMND, no new case/number; Case_Audit row |
| CORR-03 | Two cases same CIF within 180d | C-02 Case_Link `related` + Matched_Context_Json carries cif+country |
| CORR-04 | Same normalised VESSEL within 365d (`MV Stellar` vs ` mv  stellar `) | C-03 flag-for-review link; normalisation proves match |
| CORR-05 | Concurrent inserts, same type/date | distinct numbers -001/-002 (trigger UPDLOCK); concurrent attach → unique (Case_Id, Event_No) never violated |
| CORR-06 | Tab without Contract_Event_Type_Cd | first txn ISSU else AMND + `defaulted` log |
| CORR-07 | KYC assessment band=HIGH / PEP=true / band=MEDIUM non-PEP | case / case / no case (policy priority) |

## 3. Workflow / STR

| ID | Scenario | Expected |
|---|---|---|
| WF-01 | Claim from pool; second user claims same case | first 200; second 409 `case-already-claimed` |
| WF-02 | Execute command not in GET Commands for state/role | 409 `command-not-available` |
| WF-03 | Any command, empty comment | 400 `comment-required`; no Case_Decision row |
| WF-04 | Recommender attempts authorize (SelfApprovalBlock=true) | 403 `self-approval-blocked` (and the engine rule alone also blocks if guard removed) |
| WF-05 | Return for Clarification | status RETURNED_FOR_CLARIFICATION, case open, lands back in analyst inbox |
| WF-06 | Close without Filing over STR_RECOMMENDED | closes with justification; disposition recorded; no STR file |
| WF-07 | Report STR and Close, valid data | CLOSED_STR_REPORTED; Str ref STR-YYYY-NNNN; locked attachment; re-download byte-identical (hash compare) |
| WF-08 | Report STR and Close, XSD-invalid (strip a mandatory party) | 422 with violations; case STILL OPEN; no sequence burn visible to user; no attachment |
| WF-09 | Delete/replace locked STR attachment | 405 `document-locked` |
| WF-10 | KYC closure | RespondToOnboarding wrote Rcmnd_To_Onbrd + band to dbo ledger |
| WF-11 | SLA timer expiry (shortened config) | auto-escalation L1→L2 recorded in Case_Status_History + breach row + notification; repeat at L2 → L3+MLRO notification |
| WF-12 | KYC case: Report STR and Close | goAML file carries the customer's related trades + snapshot; validates against the XSD (the M3 both-types gate) |
| WF-13 | StartEdr from workspace (reason+comment) | audit row + re-assessment with trigger=EDR + caseId provenance on the new scorecard version |
| WF-14 | Reassign by authorizer | assignee changes, reason recorded; analyst without `Cases.Authorize` gets 403 |
| QA-01 | Record QA outcome (Fail without remarks → rejected; Fail with remarks → recorded) | `Qa_Review` row written; re-opening the case shows content byte-identical (immutability) |
| NTF-01 | Case escalated with a rule Event=Escalated, 2 recipient roles | 2 `Notification_Log` Sent rows; rule with 0 recipients rejected at config time |

## 4. Mapping / config

| ID | Scenario | Expected |
|---|---|---|
| MAP-01 | Apply mappings to Import LC Issuance sample | Trade_Detail + 2 Trade_Goods (from grid rows) + 3 role parties + VESSEL attribute; every row carries Source_Mapping_Id |
| MAP-02 | Grid row with all mapped fields empty | skipped; Line_Value derived Qty×Unit_Price when no value field |
| MAP-03 | Same tab+source mapped twice | 409 `duplicate-mapping` unless allowDuplicate |
| MAP-04 | BulkByTarget 4 sources | ONE TmX_Request; on approve 4 Field_Mapping rows; coverage counts drop |
| MAP-05 | Mandatory target still Awaiting-source | coverage blocks that product's go-live readiness |
| MAP-06 | Preview endpoint | returns would-be rows, writes nothing |
| CFG-01 | Config POST by maker | 202 + PENDING; target table unchanged until checker approves; approve writes + version bump |
| CFG-02 | Checker = maker | approval refused (maker-checker) |
| CFG-03 | Bands with gap 40–69/71–100 | 400 `bands-not-contiguous` |
| CFG-04 | Provider=OracleFccm hits CMS mutating endpoint | 409 `provider-mismatch`; CMS privileges hidden in Role Management |

## 5. Data integrity

Filtered unique active snapshot (second active insert for same customer fails);
scorecard/detail/decision/audit have no UPDATE path (service-level test + attempted
repository update throws); Case_Number unique; (Case_Id, Contract_Event_No) unique;
immutability of closed case verified by QA reopen-view (QA-01: record outcome → case
content byte-identical).

## 6. End-to-end

- **E2E-1 (KYC):** onboard customer (PEP=Yes, PK) → assessment auto-runs → scorecard
  matches hand-calc → policy opens KYC case → claim → recommend → authorizer send-back →
  analyst re-recommends → an authorizer (may be the same one — only recommender-side
  self-approval is barred) closes Accepted → ledger updated → QA samples → dashboard/360
  reflect all of it.
- **E2E-2 (TBML multi-event + STR):** flagged ISSU opens case-001 → AMND attaches as
  event 2 → analyst recommends STR → authorizer Reports STR and Close → locked
  STR-2026-NNNN validates against XSD, contains both transactions + role-coded parties →
  QA auto-samples (STR-reported) → file re-download hash-identical.
- **E2E-3 (EDR):** from case review start EDR (reason+comment) → re-KYC → new scorecard
  version with case provenance → 360 history shows v(n+1) EDR + compare v(n) vs v(n+1).
- **REG-FCCM:** full existing-app regression with `Provider=OracleFccm` after every
  phase — zero behaviour change (the standing QA-agent run).

## 7. Regression considerations

The provider router is the highest-risk shared touchpoint — contract tests on
`/api/v1/CaseManagement/*` for both provider values. Workflow engine shared with
transactions: scheme upload must not disturb existing schemes (list + run a trade flow
after upload). Config framework: new category must not affect existing categories
(snapshot compare of `/admin/configuration` payload).
