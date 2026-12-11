# 05 — Business Rules & Calculation Engine

The scoring engine is **configuration-executed, never code-encoded**: parameters, weights,
score sheets, rules, bands and policies are all table rows (02 §2.5), maker-checker'd and
versioned. The 10/20/30 scale below is seed DATA from the Bank's sheet — never hard-code
it.

## 1. Two-stage scoring — evaluation sequence

Triggers: onboarding approval · KYC modification · material change on a
`Cms.Review.WatchListFields` column · accelerated re-review · manual refresh · EDR.

```text
1. Snapshot: new Case_Customer_Snapshot (flip Is_Active) — facts frozen FIRST
2. Resolve model: active Risk_Model for snapshot.Jurisdiction × snapshot.Customer_Type
   (Customer_Type codes IND|LE|FI; a missing active model = configuration error → the
   assessment fails visibly, CmsReadiness probe red)
3. STAGE 1 (algorithm), per Risk_Param_Weight row of the model:
     value  = resolve(Risk_Parameter.Source_Binding)        -- grammar in §8
     score  = Risk_Param_Score_Map lookup(value)            -- model-override row wins,
                                                            -- else global; Code, Range
                                                            -- or Default row (02 §2.5a)
     contribution = weight × score
   S_algo = ( Σ(wᵢ·sᵢ) / Σwᵢ ) ÷ Risk_Model.Score_Scale_Max × 100
   -- Normalisation is DATA: Score_Scale_Max is a model column (production seed = 30.0,
   -- the sheet's HR score; the didactic example below uses a 0–10 sheet → max 10).
   -- Σw seeded = 100.0, enforced at publish, so the division by Σw is safe.
4. STAGE 2 (rules), Risk_Rule WHERE Enabled=1 (model-scoped + global) ORDER BY Priority:
     evaluate predicate over the SAME resolved parameter values
     on fire → outcome: Force_Band | Force_Score(floor) | Not_Recommended | Accelerate_ReReview
     Stop_On_Match=1 → stop walking
   Combination when several fire: Force_Score → MAX of floors; Force_Band → the riskiest
   pinned band; Force_Band + Force_Score → apply both, effective band = riskier of
   (pinned band, floor's band); Not_Recommended / Accelerate_ReReview are flags —
   they stack with anything (scorecard Not_Recommended bit; Next_Review_Date = earliest).
5. Supersession = HigherWins: effective score/band = the riskier of stage outcomes
6. Band: Risk_Band_Config (from-inclusive/to-exclusive): LOW [0,40) MEDIUM [40,70) HIGH [70,100]
   Banding uses the UNROUNDED effective score (internal DECIMAL(9,4)); display rounds to
   1 decimal afterwards — so 69.999 bands MEDIUM even though it displays 70.0.
7. Write immutable: Risk_Scorecard (both stage scores, effective, model version pinned,
   trigger + re-review reason, Not_Recommended, Next_Review_Date, override cols) +
   Risk_Scorecard_Detail (per parameter: raw value, sheet score, weight, contribution,
   stage marker A|R) + Algorithm/Rule_Execution_Log
8. Case_Generation_Policy (priority order, first fire): Band_At_Least | Flag_Count_At_Least
   | PEP | Not_Recommended | Rule_Hit | Expression | Always | Never (+ Combine And/Or
   within a row) → open case (or not)
```

Null/exception handling: unresolved `Source_Binding` value → parameter scored as the
sheet's configured default row if one exists, else contribution 0 **and** an
`Algorithm_Execution_Log` warning row (`value-missing`) — assessment never crashes on a
missing optional field; a missing MANDATORY mapped field blocks at capture time instead
(mapping coverage). Unmapped sheet value (e.g. a new LOV code with no score row) →
score 0 + `unmapped-value` log row + Score Maps screen shows the warning badge.
Division guard: Σw read from the published model; publish blocks Σ≠100, so no divide-by-0.

## 2. Worked example — Stage 1 (customer: Helix Pharma Ltd, PK × Corporate, model v3)

| Parameter | w | Resolved value | Sheet score s | w×s |
|---|---|---|---|---|
| Country of incorporation | 25 | PK | 8 | 200 |
| PEP exposure | 20 | Yes | 10 | 200 |
| Legal structure | 15 | Private Ltd | 5 | 75 |
| Mode of shipment | 10 | Multimodal/transshipment | 9 (model override) | 90 |
| Trade volume band | 15 | $1M–$5M | 6 | 90 |
| Years of relationship | 15 | < 2 years | 7 | 105 |
| **Σ** | **100** | | | **760** |

`S_algo = (760 / 100) ÷ 10 × 100 = 76.0` on 0–100 (this didactic model uses a 0–10 sheet,
so `Score_Scale_Max = 10`). On the PRODUCTION seed the sheets score 10/20/30 and
`Score_Scale_Max = 30`: e.g. Σws/Σw = 22.0 → 22/30 × 100 = **73.3**. Same formula, scale
is data. (Illustrative 6-param model; the production seed is the catalogue of §4.)

## 3. Worked example — Stage 2 + HigherWins

Rules (seed shape):

| Pri | Predicate | Outcome | Stop |
|---|---|---|---|
| 1 | PEP_EXP=Yes AND CNTRY_INC IN (AF,IR,KP) | Force_Band HIGH | Y |
| 2 | PEP_EXP=Yes | Force_Score ≥ 70 | N |
| 3 | LEGAL_STR=Bearer shares | Not_Recommended | Y |
| 4 | CNTRY_INC changed since last review | Accelerate_ReReview 90d | N |

Case A: S_algo=76.0 → rule 2 fires (floor 70) → 76 ≥ 70 → effective **76.0 HIGH**.
Case B: S_algo=52.0 (MEDIUM) → rule 2 fires → effective = max(52, 70) = **70.0 HIGH**,
scorecard shows both numbers + the firing rule (from `Rule_Execution_Log`).
Case C: rule 1 fires → band pinned HIGH regardless of score; stop-on-match ends the walk.

Decision table — effective result:

| S_algo band | Fired outcome | Effective |
|---|---|---|
| any | none | S_algo band |
| MEDIUM | Force_Score 70 | 70 / HIGH (floor lifts) |
| HIGH 76 | Force_Score 70 | 76 / HIGH (floor below actual — no change) |
| any | Force_Band HIGH | HIGH (score unchanged, band pinned) |
| any | Not_Recommended | band per score + `Not_Recommended` flag on scorecard |
| any | Accelerate_ReReview | band unchanged + next-review date shortened |

## 4. Seed catalogue (Bank's KYC ReVamp V1.1 — authoritative workbook:
`cms docs/KYC ReVamp V1.1_Update_Response.xlsx`)

**Counts, precisely:** the Parameters sheet has 34 parameter rows (S# 1–31 plus the
lettered A-6, A-9, A-19). Bank confirmed (11-Dec) that **S# 28–30 are duplicates →
ignored**, leaving **31 distinct catalogue entries = 28 weighted + 3 rule-only**
(A-1 PEP/SOE, D-3 dual-use, composite ESI). The 3 dropped points were redistributed
(old → new): **S#21 2→3, S#26 1→2, S#27 1→2**, so the 28 weights total **exactly 100.0**
(97 + 3 check). The Shell/Front-company indicator is a FIELD (A-20), not a catalogue
parameter — it seeds a rule + score-map rows, weight —.
**Sheet legend: LR=Low Risk=10 · MR=Medium Risk=20 · HR=High Risk=30 (seed data, not
code — `Score_Scale_Max=30`).** Parameter CODES are assigned at seed time from the
sheet labels (convention: short upper snake, e.g. `PEP_EXP`, `CNTRY_INC`, `LEGAL_STR`,
`MODE_SHIP`); the examples in §3/§8 use those codes.

| # | Parameter | Stage | W | LOV/sheet |
|---|---|---|---|---|
| A-1 | PEP / SOE in relationship | R | — | — |
| A-2 | Shareholder's country of residence | A | 2.5 | COUNTRY_RISK |
| A-3 | Legal structure of business | A+R | 10 | Legal_Structure |
| A-4 | Parent/sister/subsidiary geography | A | 5 | COUNTRY_RISK |
| A-5 | Expected turnover — import | A | 2 | ranges |
| A-6 | Expected turnover — export | A | 2 | ranges |
| A-7 | Line of business | A+R | 2 | LoB RBA (HS prefixes) |
| A-8 | Industry/sector/segment | A+R | 2 | ISS (58 segments) |
| A-9 | Online presence assessment | A+R | 1 | OPA |
| B-1 | Trade facilities utilized | A | 7.5 | Products |
| B-2 | Inland/cross-border/both | A | 7.5 | Cross_Border |
| B-3 | Terms of payment | A | 3 | Payment |
| C-1 | Local counterparty geography | A | 10 | INTER_REGIONAL |
| C-2 | Foreign counterparty geography | A | 10 | COUNTRY_RISK |
| C-3 | Related party geography | A | 5 | COUNTRY_RISK |
| D-1 | HS code risk rating | A | 3 | LoB RBA |
| D-2 | Country of manufacture | A | 4 | COUNTRY_RISK |
| D-3 | Defense/dual-use goods | R | — | manual red-flag |
| E-1 | Port of loading (country) | A | 2.5 | COUNTRY_RISK |
| E-2 | Port of discharge (country) | A | 2.5 | COUNTRY_RISK |
| E-3 | Mode of shipment | A+R | 2.5 | Mode_Shipment |
| F S#19 | Outstanding/overdue export bills | A+R | 2 | Section-F conditions |
| F S#20 | Outstanding export advance payments | A+R | 3 | Section-F conditions |
| F S#21 | Outstanding import advance payments | A+R | **3** | Section-F conditions |
| F S#22 | STR history (trade) | A+R | 1 | Section-F conditions |
| F S#23 | Dishonored trade payments | A+R | 1 | Section-F conditions |
| F S#24 | Outstanding shipping guarantees | A+R | 1 | Section-F conditions |
| F S#25 | Personal account performance | A+R | 1 | Section-F conditions |
| F S#26 | Export bills volume (PKR eq.) | A+R | **2** | Section-F conditions |
| F S#27 | Import advance volume (PKR eq.) | A+R | **2** | Section-F conditions |
| — | Composite ESI | R | — | captured on TMX KYC form |

Section-F conditions (seed as both the parameter's bands AND a toggleable `Risk_Rule`):
e.g. S#21: `X=0 → LR · 1<X≤2 → MR · X>2 → HR`; S#20: `X=0 · 1<X≤10 · X>10`;
S#23 Dishonored: `X=0 · X=1 · X>1`. Shell company: `Yes → Risk_Rule Force_Band HIGH`;
`No=10 / Suspected=30` score in Stage 1. ESI: the composite result (not the ~30
checkpoints) maps from the TMX form into the snapshot and drives its seeded rule.
Country risk: ONE shared bank-owned COUNTRY_RISK sheet in `Risk_Param_Score_Map`
(ISO code → score), bound by all seven geography parameters via
`Lookup_Type=COUNTRY_RISK`. Ignore the workbook's Outstanding-IAP / Dishonored range
tabs (no field relation).

## 5. Case generation policy (seed — master plan §10.4 KYC criteria kept in full)

| Pri | Case type | Criterion | Value |
|---|---|---|---|
| 1 | TBML | Flag_Count_At_Least | 1 (CA-NOHIT parity — every flagged txn gets a case, as today) |
| 2 | KYC | Band_At_Least | HIGH |
| 3 | KYC | PEP | true |
| 4 | KYC | Not_Recommended | true (a rule flagged the relationship) |
| 5 | KYC | Rule_Hit | any accelerating rule |

## 6. Correlation rules (seed shape) + contract-event attach

| Pri | Scope | Match context | Lookback | Action |
|---|---|---|---|---|
| C-01 | TBML | Contract_Ref | unlimited | **Attach events to open case** |
| C-02 | Both | CIF + country | 180d | Link related |
| C-03 | TBML | VESSEL attribute | 365d | Flag for review |
| C-04 | Both | CIF + same txn ref | 30d | Link duplicate |

C-01 runs BEFORE case creation (pseudocode):

```sql
SELECT TOP(1) td.Case_Id,
       MAX(td.Contract_Event_No) OVER (PARTITION BY td.Case_Id) + 1 AS Next_Event_No
FROM CMS.Trade_Detail td WITH (UPDLOCK, HOLDLOCK)
JOIN CMS.[Case] c ON c.Case_Id = td.Case_Id
WHERE td.Contract_Ref = @Contract_Ref AND c.Case_Type='TBML_SURV'
  AND c.Status NOT IN (closed statuses)
ORDER BY td.Case_Id DESC;
-- row  → attach: INSERT Trade_Detail(Case_Id, …, Contract_Event_No=Next_Event_No)
-- none → Case_Generation_Policy → new case, Contract_Event_No=1
```

`Contract_Event_Type` is NEVER computed here — it is copied from
`dbo.TmX_Tab.Contract_Event_Type_Cd` of the transaction's tab (fallback first=ISSU else
AMND, logged as defaulted). Every auto link writes `Case_Link` + `Matched_Context_Json`;
manual link/unlink requires a reason. **Interim default for O-03** (AMND after the ISSU
case closed): the closed case is NOT reopened — a NEW case opens per policy and C-02/C-04
link it to the closed one (`Link_Type=reopens` reserved for when the Bank decides
otherwise).

## 7a. Section-F value resolution (no live aggregation)

Section-F parameters (outstanding bills, advances, dishonored payments, volumes…) are
**captured numbers on the KYC form** (ReVamp Fields F-50…F-57), mapped into snapshot
columns like any other static — the engine reads `snapshot.<col>` and scores it on the
parameter's Range rows. No live aggregation over trade data in v1.

## 8. Expression grammars (small on purpose)

- `Source_Binding`: `snapshot.<Column>` | `trade.<Column>` — dot path into the frozen
  snapshot or the triggering trade row. Nothing else in v1.
- `Risk_Rule.Predicate_Json`: `{ "op": "AND"|"OR", "terms": [ {"param":"<CODE>",
  "cmp":"eq|ne|gt|gte|lt|lte|in|changed", "value": <scalar|array>} | <nested group> ] }`.
  `changed` = differs from the previous snapshot's value (engine passes both snapshots).
- `Case_Generation_Policy.Expression`: same predicate JSON, evaluated over the scorecard
  (`score`, `band`, `flag_count`, parameter codes).
- Multi-value parameters (`Multi_Value_Strategy`): `MaxScore` (default) | `Sum` (capped
  at `Score_Scale_Max`) | `Any` (predicate use only).

## 9. Workflow command rules

Every command: mandatory comment → `Case_Decision.Remarks`. Role gates per
`Command_Application_Status_Mapping` + CheckRole rule. No self-approval: engine rule AND
service guard compare actor vs the recommender in `Case_Decision`
(`Cms.SelfApprovalBlock`, default true). STR statuses: Recommend STR Filing →
`STR_RECOMMENDED`; Return for Clarification → `RETURNED_FOR_CLARIFICATION` (case stays
open, back to analyst); Close without Filing → `CLOSED_NO_FILING` (overrules the
recommendation — justification required); Report STR and Close → `CLOSED_STR_REPORTED`
only if `GenerateStrFile` succeeds (else whole transition rolls back). QA sampling:
`Cms.Qa.SamplingPercent` random + ALL STR-reported; outcome recorded alongside the case.
