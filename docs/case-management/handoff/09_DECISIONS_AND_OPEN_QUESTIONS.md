# 09 — Decisions, Assumptions & Open Questions

## 1. Confirmed decisions (authoritative — do not revisit)

| # | Decision | Decided | Where recorded |
|---|---|---|---|
| D-01 | Module inside existing app; `CMS` schema; extraction-ready (value keys across boundaries) | Master plan | impl doc §1 |
| D-02 | Binary provider `OracleFccm \| TmxCms`, DB config + restart; dark-ship every phase | Master plan | impl doc §1, §10 |
| D-03 | ONE singular Cases screen (KYC+TBML one queue, type lens, type-aware workspace) | FSI | impl doc §6 |
| D-04 | Case number `{TYPE}{yyyyMMdd}-{NNN}` daily per type; display-only, never parsed | FSI 26-Nov | impl doc §2.2 |
| D-05 | **Numbering by DB trigger `CMS.TRG_Case_Number` (INSTEAD OF INSERT); `Case_Sequence` table SUPERSEDED** | 09-Dec (artifact Q&A) | impl doc §2.2 (amended 11-Dec), 02 §2.1 |
| D-06 | Contract event TYPE declared on the sub-product: `dbo.TmX_Tab.Contract_Event_Type_Cd` (only dbo change); number assigned by C-01 attach; multi-event contract = one case, ordered `Contract_Event_No` | FSI 07-Dec | impl doc §2.3, 05 §6 |
| D-07 | Parity bar: replicate everything FCCM offers today, add-ons on top, never less (contract events ≙ transactions; role-coded `Trade_Party` via mappings defined initially; `Trade_Goods` rows) | FSI 07-Dec | impl doc §2.3 |
| D-08 | Thin `Customer` registry; snapshots 1:N one-active; "current" derived | FSI | impl doc §2.2 |
| D-09 | Two-stage scoring, both always compute, HigherWins; immutable scorecards + execution logs | Master plan | impl doc §8.1, 05 |
| D-10 | STR workflow per signed spec §8: four statuses, one independent authorizer, mandatory comments everywhere, locked goAML file, fail-loudly rollback, manual portal submission, no amendments | Spec V1.1 | impl doc §7/§8.3 |
| D-11 | EDR starts from case review (not standalone on Customer 360) | PO review 09-Dec | prototype + 04 §1 |
| D-12 | Models screen = plan screens #8/9/10 (Stage 1); Rule Management = #11 (Stage 2) — separate by design, cross-linked | PO/plan 09-Dec | 04, 05 |
| D-13 | M1 seed packs: target-only mapping seed (Awaiting source), destination-first `BulkByTarget` (UI+API only, no schema change), catalogue+LOV seeds | FSI 09-Dec | impl doc §2.2a |
| D-14 | Mandatory flags: feeds-a-parameter + goAML-required; Bank adjusts post-seed | Bank 10-Dec | impl doc §2.2a |
| D-15 | Country risk: bank-owned; ONE shared global COUNTRY_RISK sheet in `Risk_Param_Score_Map`, bound via `Lookup_Type=COUNTRY_RISK` by all 7 geography params; maintained on Score Maps | Bank/FSI 10-Dec | 05 §4 |
| D-16 | Section F: ignore Outstanding-IAP/Dishonored tabs; Section-F expressions seed as parameter bands + toggleable `Risk_Rule` per dual-stage param; 10/20/30 stays data | Bank 11-Dec | 05 §4 |
| D-17 | Shell=Yes → `Risk_Rule` Force_Band HIGH; No=10/Suspected=30 in Stage 1 | Bank 10-Dec | 05 §4 |
| D-18 | ESI = composite rule-based parameter captured on the TMX KYC form; checkpoints are form evidence only | Bank 10-Dec | 05 §4 |
| D-19 | Catalogue = **28 distinct parameters**: sheet S# 28–30 duplicates dropped; weights redistributed S#21→3, S#26→2, S#27→2; Σ=100.0 exactly | Bank 11-Dec | 05 §4 |
| D-20 | Sheet legend LR/MR/HR = Low/Medium/High Risk = 10/20/30 (seed data, not code) | Bank 11-Dec | 05 §4 |
| D-21 | CMS v3 prototype (post 5 passes) is the approved design; live-product idioms measured and locked in QA_THEME_AUDIT | PO accepted | 04 |
| D-22 | QA sampling: configured % + ALL STR-reported; outcome beside, never inside, the case | Spec §6.3 | impl doc §4.1-6 |
| D-23 | Matching attributes prospective-only; no retrospective re-index | Spec §11 | impl doc §2.2 |

## 2. Assumptions (reasonable defaults — flag if the codebase disagrees)

| # | Assumption | Basis |
|---|---|---|
| A-01 | Tab dynamic-field values are readable per transaction through the existing TenantFieldSetup/tab field infrastructure addressed by `Source_Udf_Path` | existing dynamic-field design |
| A-02 | Engine supports the listed constructs (AppDelay, CheckRole, custom actions, command parameters) — all are existing idioms used by trade flows | impl doc §7.3 |
| A-03 | Goods-grid sample field names (`ILF_GoodsGrid.HSCode`…) are PLACEHOLDERS — real names come from the mapping workshop / tab setup (see O-01) | artifact note |
| A-04 | Dual-run reconciliation compares BANDS only (not raw scores) | master plan |
| A-05 | **The workflow engine's persistence enlists in the caller's DB transaction** (same database), so the STR fail-loudly rollback and the command one-transaction rule hold. VERIFY THIS EARLY in M2 — if false, the STR action needs a compensation design and this becomes a blocker to flag | engines share the DB |
| A-06 | `Risk_Model.Model_Type (RealTime\|Batch)` is informational in v1; resolution is jurisdiction × customer type only | 02 §2.5a |
| A-07 | Interim default for O-03: AMND after closure opens a NEW case linked to the closed one (never auto-reopen) until the Bank rules | 05 §6 |

## 3. Open questions (unresolved on purpose — DO NOT GUESS; flag when reached)

| # | Question | Blocks | Owner |
|---|---|---|---|
| O-01 | How does TMX store a tab's repeating grid rows (child table vs JSON)? Determines `Source_Group` reader implementation + real grid field names | M1 FieldMappingService grid fan-out | TLX (code inspection) + workshop |
| O-02 | Source of `Snapshot.Jurisdiction` + `Customer_Type` — which TMX field/customer-master column? If absent: derive (branch country / CIF category)? | M1 model resolution | Bank+TLX workshop |
| O-03 | AMND arriving after the ISSU case is CLOSED: reopen, or new case linked `reopens`? | M2 correlation edge case | Bank policy |
| O-04 | goAML registration particulars (`Cms.Str.EntityId`, `Cms.Str.BranchCode`) | M3 readiness Verify chip | Bank |
| O-05 | Mapping workshop output: which dynamic field = which role/target per product (converts Awaiting-source seed rows) | M1 per-product coverage / go-live | Bank+TLX |
| O-06 | FCCM weight/score calibration export (grids empty under "All" jurisdiction in UI — must come from DB) | M1 seed validation | Bank DBA |
| O-07 | UBO/director structured capture data points | UBO attribute correlation, 360 display | Bank+TLX |
| O-08 | Seeded QA authorizer credentials for test coverage | approve-leg E2E tests | TLX |
| O-09 | HSCode report keep/retire (`Table2Lkup` chain) | DB-cleanup final drop only (not CMS) | Bank |
| O-10 | Legacy FCCM case data: transform scope vs read-only legacy reports (spec §10 allows either) | M4 | Bank+TLX |
| O-11 | goAML field mapping: which case/snapshot/trade/party fields feed which XSD elements (`cms docs/goAMLReportDataSchema.xsd`); related-trades lookback for KYC STRs | M3 STR content (scaffolding proceeds) | Bank+TLX |
| O-12 | Verify `dbo.KycCaseRequest` actually has `Case_Source` + `Rcmnd_To_Onbrd` columns (not found in `2026_05_007_CreateKycCaseRequest.sql`) — if absent, ADD an M0 ledger migration (amends the "one dbo change" statement) | M0 | TLX code inspection |
| O-13 | Graveyard final drop (post-soak) before M1 — clean schema baseline | M1 | TLX |

## 4. Superseded designs (do not implement from older docs)

- `CMS.Case_Sequence` allocation table → replaced by the `TRG_Case_Number` trigger (D-05).
- Master plan's `'TMX-CA'+seq` case id format → replaced by D-04.
- Catalogue-count statements predating 11-Dec ("31-parameter", "28 distinct") → the
  precise statement is D-19 as refined in `05 §4`: 34 sheet rows − 3 duplicates =
  **31 entries (28 weighted Σ=100 + 3 rule-only)**.
- Master plan §8.5 `Field_Mapping` column names (`Target_Column`, `Source_Kind`,
  `Grid_Strategy`, `Active_Flag`) → replaced by the authoritative set in handoff
  `02 §2.4` (adds `Role_Cd`, `Party_Field`, `Source_Group`, `Status`).
- Master plan `Risk_Rule.Active_Flag`/`Rule_No` naming → `Enabled`/`Priority`;
  `Model_Id` now nullable (global rules).
- `Case_Decision.Decision_Type` enum extended with `RequestInfo` (impl doc §2.2 set was
  short by one); `Save` writes audit only, no decision row.
- `Cms.CaseNumberFormat` setting → read-only documentation (trigger is authoritative).
- Prototype v2 (navy/red theme, separate FILTER layouts) → replaced by v3 (D-21).
- "Start review (EDR)" as a standalone Customer-360 action → moved into case review (D-11).
- Indicative Section-F volume-band seed table (10-Dec) → withdrawn by D-16.

## 5. Known implementation blockers (explicit)

M1 cannot declare per-product mapping coverage complete without O-05; M1 model
resolution needs O-02 answered (or the derivation rule agreed); M3 readiness stays red
without O-04. Everything else proceeds without external input.
