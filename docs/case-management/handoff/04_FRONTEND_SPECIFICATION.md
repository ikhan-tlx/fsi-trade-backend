# 04 — Frontend Specification

**Design source of truth: the approved prototype** `Design Html/CMS v3 (standalone).html`
(served at `/cms-v3.html` from the FE `public/` folder). It is PO-accepted after five
designer passes and is pixel/idiom-matched to the live product. Implement WHAT the
prototype shows with the live app's real components; do not re-design. Theme/idiom
reference: `reviews/QA_THEME_AUDIT.md` (measured tokens) + `PM_PARITY_REVIEW.md`.

Shared idioms every list screen must use (all demonstrated in the prototype and matching
the live transactions page): separate controls card (left-most **More filters** button
opening the live-style left drawer with blue FILTER BY header + Apply/Reset footer,
icon-in-input search, density Comfortable 60px / Compact 53px, row count); status tabs as
the pill strip **inside the grid card header**; dark chrome grid header with white
uppercase labels + gold-active sort triangles; zebra rows; pager card below the grid
("Showing 1–10 of N", rows selector, page buttons); dark page-banner band on every view
(breadcrumb, 22px/700 white title, subtitle, actions in the band); blue `#08519c`
primaries (red = danger only); ICBC roundel branding; light + dark mode.

New FE code: `src/features/cms/**` with RTK Query slices `cms-cases-api.ts`,
`cms-assessments-api.ts`, `cms-customers-api.ts`, `cms-config-api.ts`, `cms-qa-api.ts`.
One `FE_CHANGES_REQUIRED.md` entry per endpoint group (repo convention).

## 1. Screens (routes, purpose, controls, actions, visibility)

### Operational

| # | Screen (route) | Purpose / key UI | Main APIs | Roles |
|---|---|---|---|---|
| 1 | Dashboard `/cms/dashboard` | KPI tiles (open/overdue/by band), SLA heat strip, band distribution, my-workload; tiles drill to queue | `GET Cases?view=stats` | `Cases.View` |
| 2 | Cases queue `/cms/cases` | THE singular queue: KPI tile strip (synced to tabs), tabs-in-card All/Assigned to me/Open/Under review/Escalated/Closed + type lens All\|KYC\|TBML, SLA time-left bars, STR-status chips, linked-case indicator w/ basis tooltip, MULTI badge (multi-txn case), re-review reason column (KYC), saved views + CSV export, Claim on pool rows | `GET Cases`, `POST Claim` | `Cases.View` (+`Operate` to claim) |
| 3 | Case workspace `/cms/cases/:caseNumber` | **In-shell** detail (breadcrumb + back): header (number, type, status, SLA, assignee, Claim/Reassign), WORKFLOW STATUS stepper (actor+timestamp per step, reflects state incl. pool/SoD-block), type-aware tabs — KYC: Overview·KYC Onboarding (grouped brief snapshot)·Comparison (workers.dev-style side-by-side cards w/ deltas)·Events·Narrative·Notes·Parties·Documents·Audit; TBML: Overview·Events·Trade details (contract events ledger, goods, multi-txn)·Narrative·Notes·Parties(role chips + mapping provenance)·Documents·Audit. Action bar = `GET Commands` result; EVERY command opens mandatory-comment dialog; EDR action here (reason+comment → queued scorecard version). STR banner + locked file badge | `GET Cases/{n}`, `GET {id}/Commands`, `POST Execute`, tab GET/POSTs, `GET Str/{id}/File` | tab privileges `Cases.Tab.*`; commands per §5 roles |
| 4 | Onboarding (KYC Assessments) `/cms/assessments` | Assessment/scorecard events — NOT a case list: one row per customer (ONBOARDED ONCE badge, assessment-history chips v1/v2·Re-review/EDR), trigger + re-review reason, dual scores, superseded-by-rule marker, policy verdict + case link; customer name clicks through to 360 | `GET Assessments`, `GET Assessments/{id}` | `Cases.View` |
| 5 | Customer 360 `/cms/customers/:code` | Tabs: **Overview** (active snapshot + provenance, risk category, relationship view, trade summary, screening, charts: cases-by-type donut, score trend w/ band gridlines, counters), **Current scoring** (per-parameter table: value, sheet score, weight, contribution, Stage-1/Stage-2 markers, Σ row, fired rules, EFFECTIVE row), **Scoring history** (all versions + compare-any-two A/B → same comparison presentation). EDR is informational here (provenance pill) — initiation lives in case review | `GET Customers/{code}`, `/Scorecards`, `/Compare` | `Cases.View` |
| 6 | QA Review `/cms/qa` | Sampled closed cases (10% + all STR-reported), outcome select + remarks + Record; case stays immutable; recorded rows flip to RECORDED | `GET Qa`, `POST Qa/{id}/Outcome` | `Cases.Qa` |

### Configuration (all maker-checker: submit → PENDING badge + locked control + amber banner until a second user approves)

| # | Screen | Purpose / key UI | Main APIs |
|---|---|---|---|
| 7 | Case Management Config (existing `/admin/configuration` category) | §3 settings in the live config idiom (categories panel w/ counts, settings search, ⓘ + description + type chips + DUAL CONTROL badges + ON/OFF switches + "Last modified by · History"); provider select reveals/dims TMX CMS vs Oracle FCCM categories; Verify chips (FCCM connection · CmsReadiness) | existing config APIs |
| 8 | Risk Models ("Stage 1 — Algorithm") | Model registry (juris × ctype × version, Draft/Active/Retired), open → parameter+weight grid with Σ=100 meter (publish blocked when ≠100), copy-model, publish (dual control); explainer strip + cross-link to Rule Management | `Config/Models*` |
| 9 | → Parameter Library tab | 28 catalogue parameters: code/label/type/source binding (→Mappings link)/lookup type/multi-value; add/edit dialog with exactly those fields | `Config/Parameters` |
| 10 | → Score Maps tab | Reference sheets per lookup-bound parameter (value→score rows), global + per-model override, COUNTRY_RISK shared sheet, FCCM-export import, unmapped-value warning | `Config/ScoreMaps*` |
| 11 | Rule Management ("Stage 2 — Rules") | Scoring rules (predicate chips param/op/value AND/OR, outcome Force_Band/Force_Score/Not_Recommended/Accelerate_ReReview, priority, stop-on-match, **Enabled toggle**) + Accelerated re-review tab + **dry-run panel** (pick customer → fire trace w/ HigherWins summary) | `Config/Rules*`, `Rules/DryRun` |
| 12 | Case Generation Policy | Criterion rows (Band≥/Flag-count≥/PEP/Expression/Always/Never), type-dependent dialog, TBML Flag_Count≥1 seed visible | `Config/Policies` |
| 13 | Thresholds (bands) | Range grid + bar, contiguity validation, auto-snap, impact preview | `Config/Bands` |
| 14 | Correlation Rules | Match-context builder (static keys + registered attributes multi-select), case-type scope, lookback, closed-inclusion, action, priority | `Config/CorrelationRules` |
| 15 | SLA Management | Config / Escalation rules (L1→L2, L2→L3+MLRO, at-risk notify, idle reminder) / Breach log tabs | `Config/Sla` |
| 16 | Mappings | 4 tabs: Field mappings (per product→tab→field drill-down, coverage view w/ Awaiting-source counts, dynamic add dialog: tab → ITS fields → Column\|Attribute target w/ role select, duplicate warning, preview; **destination-first bulk dialog** → BulkByTarget), Matching attributes (3-step register→map→use), Contract events (per-tab `Contract_Event_Type_Cd` select), Profiles (JSON import/export) | `Config/Mappings*`, `Config/Attributes` |
| 17 | Workflow & Queues | Case-type → CaseWF scheme binding, tier/role queue routing; "Edit in Process Designer →" cross-link (scheme editing stays there). Privilege: `Workflow.Manage` | `Config/Queues` + existing designer |
| 18 | Notifications | Rules (event→recipient roles≥1→template) + Delivery log tab | `Config/Notifications` |

Plus Reports and Audit-trail views as in the prototype (grids over existing report/audit
sources), and the banner ⓘ on every screen opening that screen's intent dialog (purpose,
data, actions, privilege — content per impl doc §4).

## 2. Screen → API matrix (condensed)

| Screen | GET | POST |
|---|---|---|
| Dashboard | Cases?view=stats | — |
| Queue | Cases | Cases/{id}/Claim |
| Workspace | Cases/{n}, {id}/Commands, {id}/Events·Narrative·Notes·Links·Documents·Audit, Str/{id}/File | {id}/Execute, {id}/Reassign, tab writes |
| Assessments | Assessments, Assessments/{id} | Assessments/Refresh |
| Customer 360 | Customers/{code}, /Scorecards, /Compare | — |
| QA | Qa | Qa/{id}/Outcome |
| Config screens 7–18 | Config/* GETs (+ Mappings/Products, /Fields, /Coverage) | Config/* submits (+ Mappings/Preview, /BulkByTarget, Models/{id}/Publish·Copy, Rules/DryRun) |

## 3. Validation on the FE (mirror of server rules — server remains authoritative)

Mandatory comment on every workflow command (disable CTA until non-empty); claim only on
pool rows; Σ-weight meter ambers ≠100 and publish disabled; band editor blocks gaps;
mapping dialog: no submit without tab+field+target, duplicate warning requires explicit
override tick; BulkByTarget: ≥1 source row; QA outcome requires remarks on Fail;
notifications rule requires ≥1 recipient role; EDR dialog requires reason + comment.

## 4. Role-based visibility

Nav + routes gated by `Cases.View`; QA nav by `Cases.Qa`; CONFIGURATION section by
`RiskConfig.Manage` (Workflow & Queues also `Workflow.Manage`); workspace tabs by
`Cases.Tab.*`; action bar renders ONLY `GET Commands` output (never hard-code command
availability); STR commands appear only with `Cases.Authorize`/`Cases.ReportStr`;
self-approval state renders the SoD-blocked banner. The whole CMS module tile +
privileges appear only when `Provider=TmxCms`.
