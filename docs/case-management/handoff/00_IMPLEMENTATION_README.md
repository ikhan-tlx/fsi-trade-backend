# CMS Module — Implementation Handoff Package

**Prepared:** 11-Dec-2026 · **Prepared by:** FSI (Senior Solution Architect / Tech Lead role)
**For:** the implementing development agent/team working inside `FSI.Trade.Compliance` (.NET 8) + `tmx-finance-frontend-revamp` (React/Vite)
**Status of scope:** client-signed (Requirement Spec V1.1) + FSI-approved engineering baseline

---

## What is being built

**TMX CMS** — an internal Case Management System module that replaces the Oracle FCCM
integration for (a) KYC onboarding risk assessment and (b) TBML transaction surveillance
cases. It ships **inside the existing application** as feature folders + one new `CMS` SQL
schema, behind a provider switch (`OracleFccm | TmxCms`), so FCCM keeps running untouched
until cut-over.

You are NOT building a new application. You are adding a module to an application whose
architecture, conventions, auth, configuration framework, workflow engine, document store,
notification system and FE patterns **already exist and must be reused** (see
`01_MODULE_ARCHITECTURE.md` §Integration).

## Document index (read in this order)

| File | Contents |
|---|---|
| `00_IMPLEMENTATION_README.md` | This file — scope, index, starting instructions |
| `01_MODULE_ARCHITECTURE.md` | Module purpose, components, roles, integration with the existing app |
| `02_DATABASE_DESIGN.md` | ERD (Mermaid), table definitions, keys/indexes, sample records, seeds |
| `03_BACKEND_API_SPECIFICATION.md` | Services, endpoints, contracts, validation, transactions, background jobs |
| `04_FRONTEND_SPECIFICATION.md` | All 18 screens, controls, screen→API matrix, role-based visibility |
| `05_BUSINESS_RULES.md` | Two-stage scoring engine, worked calculations, decision tables, seed catalogue |
| `06_WORKFLOWS_AND_SEQUENCES.md` | End-to-end flows with Mermaid sequence/flow diagrams |
| `07_IMPLEMENTATION_ROADMAP.md` | Phases M0–M4, dependencies, build order |
| `08_TESTING_STRATEGY.md` | Positive/negative/boundary/E2E test cases with expected results |
| `09_DECISIONS_AND_OPEN_QUESTIONS.md` | Confirmed decisions, supersessions, assumptions, blockers |

## Authoritative companion documents (already in this repo — do not recreate)

| Document | Role | Status |
|---|---|---|
| `docs/case-management/CMS_IMPLEMENTATION_DOCUMENT.md` | Engineering baseline this package condenses; §2 schema, §3 config, §4 screens, §5 roles, §7 workflows, §8 engines, §13 traceability | ✅ Current (updated 11-Dec) |
| `docs/case-management/ECM_MASTER_PLAN.md` | Architecture rationale, §8.3 risk-model table definitions (verbatim source for scoring tables), audit gates AG1–AG12, migration M0–M4 | ✅ Current |
| `ICBC - CMS Enhancements Requirement Specification V1.1` (client-signed) | Requirements §3–§11; STR workflow §8 | ✅ Signed scope — contradictions are bugs in our docs, not in the spec |
| `docs/case-management/FCCM_LEARNING_GUIDE.md` | Background: how FCCM stores/generates cases today (context, not spec) | Reference |
| Claude Doc artifact "CMS Backend Implementation — Visual Guide" | Visual deep-dives + the M1 seed packs and 10/11-Dec clarifications (mirrored into the impl doc §2.2a) | Mirrored in repo |
| `D:\ICBC - Latest\Design Html\CMS v3 (standalone).html` (served copy: FE `public/cms-v3.html`) | **The approved UI prototype** — all 18 screens, PO-accepted after 5 designer passes; pixel/idiom parity with the live product verified | ✅ Design source of truth |
| `cms docs/KYC ReVamp V1.1_Update_Response.xlsx` | Bank's parameter catalogue + LOV sheets — **the authoritative seed-data workbook** (`ICBC - Requirement/KYC ReVamp_Updated.xlsx` is an EARLIER draft — do not seed from it) | ✅ With 11-Dec corrections (see 09) |
| `cms docs/goAMLReportDataSchema.xsd` | The FIU goAML schema the STR file must validate against | ✅ Bank-provided |
| `docs/case-management/CMS_DESIGNER_NOTES.md`, `PM_PARITY_REVIEW.md`, `QA_THEME_AUDIT.md`, `DESIGNER_CHANGELOG.md` | Theme tokens and review trail behind the prototype | Reference |

## Precedence rule

Where documents disagree: **signed Requirement Spec V1.1 > this handoff package >
`CMS_IMPLEMENTATION_DOCUMENT.md` > `ECM_MASTER_PLAN.md` > older documents.** The
supersession list in `09 §4` names the known deltas (trigger numbering vs Case_Sequence,
catalogue counts, Field_Mapping column set, prototype v3 vs v2 theme, EDR placement). A
disagreement NOT listed there is a defect — flag it, don't pick silently.

## Starting instructions

1. Read this package fully before coding (01 → 09).
2. Inspect the existing codebase and reconcile: configuration framework
   (`TmX_Configuration_*` + maker-checker `TmX_Request`), workflow engine (`workflow`
   schema + Process Designer + `WorkflowInboxSynchronizer`), lookups (`TmX_Lookup_Type`),
   documents (`IDocumentStorage` → `TmX_Document`), notifications (`TmX_Notification` +
   SignalR), privileges (`[RequiresPrivilege]`), EF conventions (explicit
   `IEntityTypeConfiguration`, no code-first), FE conventions (RTK Query `*-api.ts`
   slices, `FE_CHANGES_REQUIRED.md` ledger, feature folders under `src/features/`).
3. Implement in the `07_IMPLEMENTATION_ROADMAP.md` sequence (M0 → M4). Do not reorder
   phases; later phases depend structurally on earlier ones.
4. Validate each phase with its exit gate before starting the next.
5. **Never modify FCCM-path behaviour.** Everything ships dark behind
   `Provider = OracleFccm` until cut-over.

## INSTRUCTIONS FOR THE RECEIVING IMPLEMENTATION LLM

- **Read before coding.** The whole package, then the two authoritative repo docs
  (`CMS_IMPLEMENTATION_DOCUMENT.md`, `ECM_MASTER_PLAN.md §8.3`) for any detail this
  package summarises.
- **Reconcile with the codebase first.** Where this package names an existing component
  (engine, config framework, document store), find it in the repo and use its actual
  current API — the component names here are correct as of Dec-2026 but the code is the
  truth for signatures.
- **Preserve conventions.** Numbered idempotent SQL migrations under
  `database/migrations/casemanagement/`; explicit EF configurations; standard response
  envelope; `[RequiresPrivilege]` on every endpoint; DB-managed configuration only (no
  appsettings for runtime-tunable values); one `FE_CHANGES_REQUIRED.md` entry per shipped
  endpoint group.
- **Implement incrementally** in the documented M0–M4 sequence; keep the app releasable
  after every phase (dark-ship rule).
- **No unnecessary architectural changes.** Do not introduce new frameworks, new storage
  mechanisms, a second workflow engine, or EF code-first.
- **Validate each phase** against its exit gate (07) and the test cases (08) before
  proceeding.
- **Flag, don't assume.** Anything in `09_DECISIONS_AND_OPEN_QUESTIONS.md §Open` is
  unresolved on purpose: if it blocks you, raise it — do not invent the answer. If you
  find a contradiction between this package, the repo docs, or the code, STOP and flag it
  with file/line references rather than silently picking one.
- **Do not parse `Case_Number`**, never self-approve server-side, never add an UPDATE
  path to immutable tables (scorecards, decisions, audit, locked attachments).
