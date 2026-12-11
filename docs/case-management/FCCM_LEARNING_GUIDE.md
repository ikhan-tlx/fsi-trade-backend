# Oracle FCCM — A Learning Guide
### How cases are generated, how correlation works, and how the data is stored — explained from scratch

**Audience:** anyone new to Oracle FCCM who needs to understand what our current case-management
provider actually does under the hood. No prior FCCM knowledge assumed. Everything concrete in
this guide is taken from THIS deployment's own artifacts (`FCCM_Oracle_Atomic_DDL.sql`,
`OFSAA DDL/`, the `PR_CREATE_EVENT` procedure) — so what you read here is what actually runs,
not brochure theory.

---

## 1. What is FCCM, in plain words?

FCCM stands for **Financial Crime and Compliance Management** — Oracle's suite of applications
that banks use to catch money-laundering and comply with regulations. It is not one program; it
is a family of modules sitting on a shared data platform (OFSAA). The two pieces our bank uses:

- **ECM — Enterprise Case Management**: the "case file" system. When something suspicious is
  found, ECM is where an investigator opens a case, reads the evidence, writes notes, and
  closes it with a decision.
- **KYC / Onboarding risk assessment**: when a new customer is onboarded, this piece calculates
  a risk score (Low/Medium/High) and tells the bank whether it recommends onboarding.

One naming quirk you'll see everywhere: many core tables start with **`KDD_`** (e.g.
`KDD_CASES`). That prefix is inherited from *Mantas*, the anti-money-laundering product Oracle
acquired — KDD stood for "Knowledge Discovery in Databases". Newer tables start with **`FCC_`**.
When you see `KDD_` think "the old, battle-tested case core"; when you see `FCC_` think "the
newer FCCM application layer". Both live together in one Oracle schema called the **atomic
schema** — "atomic" just means the detailed, row-level data (as opposed to summarised reporting
marts).

---

## 2. The mental model: three shelves

Think of FCCM's database as a records room with three shelves:

```text
  SHELF 1: BUSINESS DATA          SHELF 2: EVENTS                SHELF 3: CASES
  "what happened at the bank"     "what looked suspicious"       "what we investigated"
  customers, accounts,            one row per red flag /         the case file: header,
  transactions, LC contracts,     alert, pointing at the         evidence copies, notes,
  parties, goods                  business data it fired on      actions, decision
```

Everything in FCCM is about moving right: business data comes in → detection raises **events**
on it → events are grouped (**correlation**) → a group becomes a **case** → an investigator
works the case and closes it. Keep this picture; every table below sits on one of these shelves.

---

## 3. Shelf 1 — how FCCM stores business data (transactions, customers, trade)

### 3.1 The general FCCM pattern: header + satellite rows

FCCM stores each business object as a **typed header table plus child ("satellite") tables** —
never as one giant blob. For a trade-finance contract (our world — Letters of Credit,
collections, guarantees), the deployed tables are:

| Table (in our deployment) | One row means… | Banking example |
|---|---|---|
| `KDD_CASE_TRD_FIN_CNTRCT` | one trade contract (the LC itself) | "Import LC no. ILC-2026-0042, USD 120,000, expiry Karachi" |
| `KDD_CASE_TRD_FIN_CNTRCT_EVT` | one lifecycle event of that contract | "ISSU (issuance) on 26-Nov-2026" — later amendments would be more rows |
| `KDD_CASE_TRD_FIN_GOOD_SRVC` | one goods/services line | "HS 8445.20 — textile spinning machines, 4 units" (a second line = a second ROW, not more columns) |
| `KDD_CASE_TRD_FIN_PARTY` | one party in one role | one row for the applicant (Crescent Textiles), one for the beneficiary, one for the issuing bank… |

Notice the design idea: **things that can repeat become rows, not columns.** Three goods lines
= three rows in `GOOD_SRVC`. Five parties = five rows in `PARTY`, each with a role code. The
contract header holds what exists exactly once (amount, expiry, ports, product type).

Columns are **typed and coded**: amounts are NUMBER, dates are DATE, and categories are short
codes (`CNTRCT_EVENT_TYPE_CD = 'ISSU'`, `PRDCT_TYPE_CD`) rather than free text. Codes make
rules and reports reliable — `WHERE PRDCT_TYPE_CD = 'LC'` always works; free-typed
"L/C", "LC ", "Letter of credit" would not.

Customer data follows the same idea: a customer master row, satellite rows for addresses,
identifiers, and — on the case shelf — `KDD_CASE_CUSTOMERS` (one row per customer *involved in
a case*, a frozen copy so the case file stays stable even if the customer record changes later).

### 3.2 What a case header looks like

`KDD_CASES` is the case header — one row per case, ~54 columns in our deployment. The ones
worth knowing:

```text
CASE_INTRL_ID    'CA2041'        -- internal id: literally 'CA' + a sequence number
CASE_TITL_NM     title shown in the case list
STATUS_CD        'NW' (new), investigation statuses, closed
OWNER_ID / ASSIGNED_TO_ID        -- who owns / works it
CASE_DUE_TS      SLA due date    CASE_CLOSED_TS  when closed
CASE_RESOLUTION + CASE_RESOLUTION_COMMENTS       -- the closing decision + justification
LINKED_ALERT_CT / LINKED_CASE_CT -- counters of linked events/cases
LOCK_BY / LOCK_TS                -- pessimistic lock while someone edits
```

Everything else about the case — which customers, which contract, which events, what actions
were taken (`KDD_CASE_ACTIONS`) — lives in satellite tables keyed by `CASE_INTRL_ID`.

### 3.3 How business data normally ENTERS FCCM — and how ours differs

In a classic FCCM installation, the bank's core systems export files overnight and a **batch
ETL** loads them into the atomic schema; detection scenarios then run on a schedule. **Our
deployment is different and simpler**: TMX (our trade platform) pushes each approved
transaction in **real time** into four plain *staging tables*, and a PL/SQL procedure
immediately builds the case from them. The staging tables are deliberately simple — almost
every column is `VARCHAR2(300)` text, and all four rows of one submission share one
`MESSAGE_ID` (from the `MESSAGE_ID_SEQ` sequence):

| Staging table | Carries | Quirk worth noticing |
|---|---|---|
| `CUST_MASTER_STAGING` | the customer + applicant/drawee/ordering parties | parties are **columns** here (APPLICANT, DRAWEE…), one row per message |
| `BENEFICIARY_DETAIL_STAGING` | ~20 bank/beneficiary role columns | same flattening; its PK is MESSAGE_ID, so exactly one row per message |
| `LC_TRN_DET_STAGING` | the trade facts: LC id, HS code, amounts, goods description | has spare filler columns (EAPMRL1–8…) — a classic wide-staging smell |
| `EVENT_STAGING` | **one row per red flag**: INPUT_NAME (which flag), INPUT_MATCH (the matched value), DESCRIPTION | this is the most important one — see Shelf 2 |

So: the proper FCCM satellite tables are typed and row-per-thing, but the *doorway* our
integration uses is wide, text-typed staging. The procedure is what converts doorway → shelves.

---

## 4. Shelf 2 → Shelf 3: how a case is generated (step by step)

### 4.1 The pipeline

```text
TMX (trade platform)                         ORACLE FCCM (atomic schema)
--------------------                         -----------------------------------------
Transaction approved
  |  writes 4 staging rows (one MESSAGE_ID)
  |  + MESSAGE_ID into RT_CASE_TRACKING
  v
          PR_CREATE_EVENT procedure runs ------------------------------+
                                                                       |
   1. new ids from sequences:  CM_CASES_SEQ -> case id 'CA'+number     |
   2. read LC_TRN_DET_STAGING by the MESSAGE_ID in RT_CASE_TRACKING    |
   3. write the trade satellites: CNTRCT, CNTRCT_EVT('ISSU'),          |
      GOOD_SRVC lines, PARTY rows                                      |
   4. for EVERY EVENT_STAGING row -> one FCC_EVENTS row (+ details,    |
      + fcc_event_entity_map linking event->contract/customer)         |
   5. group the events: FCC_CORRELATION_EVENT_MAP (all this message's  |
      events into one correlation group) + FCC_PRECASE_CASE_MAP        |
      (group -> the new case)                                          |
   6. create the case: KDD_CASES row + KDD_CASE_CUSTOMERS +            |
      KDD_CASE_ACTIONS ('case created')                                |
   7. write the case id back: RT_CASE_TRACKING + CASEIDTOTRANSACTION   |
                                                                       v
TMX poller (FccmCaseIdPoller) reads the case id back  <----------------+
and stamps it on the transaction (ledger + Fccm_Case_Id)
```

### 4.2 Worked example — a TBML case, table by table

**Story**: Crescent Textiles (customer code CT-091) asks for an Import LC of USD 120,000 to
import spinning machines from "Golden Trade FZE", Dubai. The TMX analyst reviews it; two red
flags are active: *price variance vs market* (auto-raised) and *dual-use goods* (ticked
manually). The authorizer approves and submits to FCCM. Illustrative rows (values invented,
shapes real):

```text
MESSAGE_ID_SEQ  ->  5001

CUST_MASTER_STAGING         (5001, 'LC', customer='Crescent Textiles', CUSTOMERID='CT-091',
                             APPLICANT='Crescent Textiles', DRAWEE='Golden Trade FZE', ...)
BENEFICIARY_DETAIL_STAGING  (5001, BENEFICIARY='Golden Trade FZE', ISSUINGBANK='ICBC KHI',
                             BENEFICIARYADDRESS='JAFZA, Dubai', TRANSACTIONNUMBER='TLX...915')
LC_TRN_DET_STAGING          (5001, LCID='ILC-2026-0042', LCAMOUNT=120000, HSCODE='8445.20',
                             DESCGOODS='Textile spinning machines x4', FINALDEST='Karachi', ...)
EVENT_STAGING   row 1       (id 9001, MSG_ID 5001, INPUT_NAME='Price variance vs market',
                             INPUT_MATCH='quoted 38% above reference', TITLE='TBML flag')
EVENT_STAGING   row 2       (id 9002, MSG_ID 5001, INPUT_NAME='Dual-use goods',
                             INPUT_MATCH='HS 8445.20', TITLE='TBML flag')
RT_CASE_TRACKING            (MESSAGE_ID 5001, case id: empty for now)
```

The procedure fires:

```text
CM_CASES_SEQ.NEXTVAL = 2041           -> case id 'CA2041'

KDD_CASE_TRD_FIN_CNTRCT      1 row    the LC: ILC-2026-0042, 120000, ports, expiry
KDD_CASE_TRD_FIN_CNTRCT_EVT  1 row    event 'ISSU' dated today, version 1
KDD_CASE_TRD_FIN_GOOD_SRVC   1 row    HS 8445.20, 'Textile spinning machines x4'
KDD_CASE_TRD_FIN_PARTY       n rows   applicant CT-091 · beneficiary Golden Trade FZE ·
                                      issuing bank · advising bank ...
FCC_EVENTS                   2 rows   one per EVENT_STAGING row (price variance, dual-use)
fcc_event_entity_map         rows     each event -> the contract + the customer entity
FCC_CORRELATION_EVENT_MAP    rows     events 9001 + 9002 -> correlation group G-7733
FCC_PRECASE_CASE_MAP         1 row    group G-7733 -> case 'CA2041'
KDD_CASES                    1 row    'CA2041', title, STATUS_CD='NW', due date
KDD_CASE_CUSTOMERS           1 row    CT-091 frozen into the case
KDD_CASE_ACTIONS             1 row    'case created'
RT_CASE_TRACKING             updated  case id 'CA2041'
CASEIDTOTRANSACTION          1 row    'CA2041' <-> TLX...915
```

TMX's poller sees `CA2041` in the tracking table and stamps it on the transaction. An FCCM
investigator now opens case CA2041 and sees: the LC, its goods line, all parties, and two
events each carrying *what matched* ("quoted 38% above reference") — that matched value is the
heart of the evidence.

**The one-sentence takeaway**: in this deployment, *a case is generated per submitted
transaction that carries at least one red flag; the flags become the case's events.* (That is
exactly the behaviour our CMS `Case_Generation_Policy` seed `Flag_Count ≥ 1` reproduces.)

### 4.3 Worked example — a KYC onboarding assessment

**Story**: a brand-new customer, "Mehran Rice Exporters", submits KYC onboarding. TMX sends the
profile; FCCM's onboarding service scores it.

```text
FCC_OB_CUST      the submitted customer profile (snapshot of facts at onboarding)
FCC_OB_RISK_PRMS_CODE_SCRE_MAP   the "reference sheet": parameter value -> score
                 (e.g. CountryOfResidence: AF=10, PK=8, AE=6 ...)
FCC_OB_RA        THE RESULT — one row per assessment request:
                 (REQUEST_ID 7312, RISK_SCORE 72.50, RISK_CATEGORY_KEY 3 (=High),
                  OVERRIDDEN_RISK_SCORE null, RCMND_TO_ONBRD 'Y',
                  CASE_ID 'CA2042', STATUS_CD, JURISDICTION_CD 'PK')
```

Note what `FCC_OB_RA` does **not** contain: any per-parameter breakdown. It stores the final
score, the category, an optional manual override, the onboard recommendation flag, and the case
id if a case was opened. If an auditor asks "why 72.50?", FCCM's answer lives in the scoring
engine's internals, not in a queryable row set — remember this; it is the single biggest thing
our CMS improves (the `Risk_Scorecard_Detail` breakdown rows).

A KYC case ('CA2042') goes through the KYC case workflow (Investigate ⇄ Pending Review, analyst
escalation) and closes as *Accepted Customer* or *Rejected Customer*, and a "Case Response to
Onboarding" step reports the outcome back — TMX polls and shows it on the Risk Assessment tab.

---

## 4b. Deep dive — contract events and parties (reader questions, 07-Dec)

### `KDD_CASE_TRD_FIN_CNTRCT_EVT` — what event recording is actually implemented?

Designed as a lifecycle ledger (one contract, many event rows: number, date, type). The deployed
procedure has TWO paths via its `NUM` parameter: `NUM = 1` = issuance (new case 'CA'+seq, event
'ISSU', event number = staging VERSION, per-product branches, contract identity =
COALESCE(LCID, WBID, FTID, DRID, MDID)); `NUM != 1` = amendment (NO new case — looks up the
EXISTING case via the contract id, inserts an 'AMND' event with the next VERSION, MERGEs
FCC_TRADE_FIN_CNTRCT_EVNT, deletes + re-inserts the party snapshot; the case-action insert is
commented out).

**Punchline: the amendment path is dead code in practice** — TMX's caller hardcodes
`NUM = 1` (`FccmOracleReader`), so every submission creates a new case with an 'ISSU' event;
resubmitting the same LC id would create a second contract row + second case. Oracle's general
design appends events over time and correlates new alerts into the EXISTING case; our usage
degenerates that to one-ISSU-one-case. The CMS restores the intended outcome at the case layer
through correlation rules (attach-events / link with basis) instead of a NUM flag nobody sends.

### `KDD_CASE_TRD_FIN_PARTY` — how are parties defined as of now?

Confirmed at both ends of the pipe: (1) the procedure hardcodes `PARTY_ROLE_CD` at all 12 insert
sites — and every one writes **'BENE'**; party risk numbers are constants (5/5), ID type 'OT',
and some products capture only ONE of beneficiary/receiver bank/intermediary via an ELSIF chain.
(2) TMX barely sends parties anyway: `BuildCustMasterStaging` fills only Customer + Customerid
(APPLICANT/DRAWEE/ORDERINGCUST/PRESENTOR = NULL) and `BuildBeneficiaryDetailStaging` fills only
MessageId/Product/TransactionNumber (all ~20 party columns NULL) — so live party rows are mostly
absent, and the few present are name-only 'BENE' rows. Root cause: parties live in dynamic form
fields with no authoritative field→role mapping (trade FACTS got hardcoded UDF keys — "LCId",
"HSCode" — parties never did). Oracle's general design: a coded role vocabulary per party per
contract event, entity-resolved, screened risk — roles are what scenarios key on. This gap is
exactly why the CMS has `Field_Mapping` (UDF path → `Trade_Party.Role_Cd`, maker-checker'd on a
screen) and the `Attribute_Def` registry.

### How this maps to the TMX CMS — parity commitments (confirmed 07-Dec)

Bar: **replicate everything FCCM offers today; add-ons on top, never less** (fixed in
`CMS_IMPLEMENTATION_DOCUMENT.md §2`): contract event ≙ the transaction itself — `Trade_Detail`
carries `Contract_Ref` + `Contract_Event_Type`/`_No`; the event TYPE is declared on the
tab/sub-product definition (new `TmX_Tab.Contract_Event_Type_Cd`: "Import LC Issuance" → ISSU,
"LC Amendment" → AMND…), a property of the sub-product, not of arrival order; transactions
sharing a contract id form the event ledger, with the Contract_Ref correlation step assigning
only the event number; parties
= separate role-coded `Trade_Party` + `TRADE_PARTY_ROLE` lookup, populated only through
`Field_Mapping` defined initially per product (M1 workshop, maker-checker'd); goods = separate
row table `Trade_Goods`.

## 5. Correlation — the concept, and what actually runs here

### 5.1 The idea in plain words

**Correlation = deciding which suspicious events belong together before making cases.** Without
it, every red flag would become its own case and an investigator would open five case files for
what is really one story. With it, related events are grouped, and the group gets ONE case.

Think of a mail room: letters (events) arrive all day; correlation is the clerk who says "these
three are about the same customer and the same shipment — one folder."

FCCM models this with two mapping tables you saw above:

```text
FCC_EVENTS ──> FCC_CORRELATION_EVENT_MAP ──> correlation group ──> FCC_PRECASE_CASE_MAP ──> KDD_CASES
 (letters)          (which letters                 (the folder)        (folder -> case file)
                     go in one folder)
```

In full-blown FCCM, configurable *correlation rules* decide grouping (same customer within N
days, same account, same external id…), and a group may attach to an **existing open case**
instead of creating a new one.

### 5.2 What THIS deployment actually does

Two honest observations from the procedure and feed tables:

1. **Grouping is per submission**: the procedure takes all of one MESSAGE_ID's events and maps
   them into one new group → one new case. So today, correlation's job here is "all flags of
   this transaction = one case" — it does NOT search for the customer's earlier open cases and
   attach to them. A second flagged LC from the same customer becomes a second case.
2. **Cross-transaction awareness exists as a data feed, not an action**: every repository
   transaction is also written to `TMX_TRANS_FROM_REPO` (transaction id, contract id, product
   type, a `HIT` Y/N flag, `CATEGORY_CODE`, the full payload as a CLOB — later extended with
   correlation columns: customer name, client ref, transaction number). FCCM-side analysis can
   use this to see relatedness, and the investigator can link cases manually — but automatic
   "attach these new events to last week's open case" is not what the deployed procedure does.

### 5.3 Worked example — the second LC

A week later Crescent Textiles submits another LC, again to Golden Trade FZE, and the price
variance flag fires again:

```text
What happens TODAY (FCCM deployment):
  MESSAGE_ID 5077 -> new group G-7801 -> NEW case 'CA2103'
  TMX_TRANS_FROM_REPO gets a row (HIT='Y', customer 'Crescent Textiles', ...)
  CA2041 and CA2103 both exist; an investigator who notices may link them manually.

What the TMX CMS will do (per the signed requirements, for contrast):
  correlation rule "same customer + same drawee within 90 days" matches CA-2041's keys
  -> depending on the rule's action: link the new case as related (with the matched
     context shown: 'Drawee: GOLDEN TRADE FZE'), or ATTACH the new events to the open
     case so one case carries both transactions.
```

That contrast is the precise reason correlation was requirement ENH-01: the capability exists
in FCCM as a concept, but what runs here groups per transaction, and the Bank wants true
cross-transaction linking with a visible basis.

---

## 6. Pocket glossary

| Term | Plain meaning |
|---|---|
| Atomic schema | The Oracle schema holding detailed row-level FCCM data (vs summarised marts) |
| KDD_* | Case-core tables inherited from Mantas ("Knowledge Discovery in Databases") |
| FCC_* | Newer FCCM application-layer tables (events, correlation, onboarding) |
| Event / Alert | One suspicious observation — here, one red flag with its matched value |
| Correlation | Grouping related events (and cases) so one story = one case |
| Case | The investigation file: header (`KDD_CASES`) + evidence satellites + actions |
| Disposition / Resolution | The closing decision of a case ("Closed — Relevant", etc.) |
| Satellite table | Child table holding repeatable detail rows for a header (parties, goods…) |
| Staging table | Simple intake table the source system writes to; a procedure converts it |
| MESSAGE_ID | The handshake key: one TMX submission = one MESSAGE_ID across all staging rows |
| `FCC_OB_RA` | One row per onboarding risk assessment: score, category, override, recommendation |
| RT_CASE_TRACKING / CASEIDTOTRANSACTION | The "call me back" tables TMX polls for the created case id |
| Jurisdiction | FCCM's partitioning of models/cases by legal territory (`JURISDICTION_CD`) |

---

## 7. Where to go next

- The engineering comparison of this storage model against the TMX CMS design (what we adopt,
  what we deliberately avoid, the gaps we found) is `CMS_IMPLEMENTATION_DOCUMENT.md §2.3`.
- The full target design is `ECM_MASTER_PLAN.md`; the signed business scope is the
  `ICBC - CMS Enhancements Requirement Specification V1.1`.
- If you want to see the mechanics with your own eyes, the single most instructive read is the
  `PR_CREATE_EVENT` procedure body in `FCCM_Oracle_Atomic_DDL.sql` — follow one MESSAGE_ID
  through §4.1's pipeline and every concept in this guide becomes concrete.
