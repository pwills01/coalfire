# Revenue journal: Certinia to NetSuite (design, built)

Posts Certinia revenue recognition as NetSuite journal entries (credit revenue, debit deferred revenue, as SPP does today) and returns the journal references. Journals only: Coalfire does not use NetSuite ARM. Contract: `src/main/resources/api/prc-revenue-journal.oas.yaml` (1.0.0). Code: `src/main/mule/prc-revenue-journal.xml`, `src/main/resources/dwl/rj-*.dwl`, `src/main/resources/mappings/` files, properties `rj.*` in `dev|uat.config.yaml`. 

Built 24 Nov 2026, compiled only (not run). Spec `prc-revenue-journal.oas.yaml` 1.0.0, flows in `prc-revenue-journal.xml`, DataWeave `rj-*.dwl`, properties `rj.*` in dev and uat. Differences from the design below:
- **Account mapping is one row per Certinia revenue account**, holding both NetSuite ids (`NetSuite_Revenue_Account_Id__c`, `NetSuite_Deferred_Account_Id__c`), not a REVENUE and a DEFERRED row. Starter rows (Salesforce metadata, not deployed): Certinia `300` and `Revenue` to NetSuite revenue 54 (400000) and deferred 274 (250100). Coalfire's Certinia chart has only 200 Deferred Revenue and 300 Revenue, so Certinia cannot choose between the three NetSuite pairs; travel (450/277) and reseller (1404/1405) need a second key if they go through Certinia recognition (open question to Coalfire). A line whose account has no row is `MISSING_ACCOUNT_MAPPING` and its journal is not sent.
- **Reversals are built (2 Dec 2026, compiled, not yet run).** See "Reversals and reposts" below and `revenue-journal-reversal-test-plan.md`. Spec 1.1.0.
- **Class comes from the project's practice** (`pse__Practice__r.NetSuite_Class_ID__c`, as the invoice export does), with `NS_Practice_ID__c` as the fallback, not from `NS_Practice_ID__c` alone (26 Nov 2026, after the project sync discovery found `NS_Practice_ID__c` empty on all projects). Spec 1.0.1.
- **Verified on staging 26 Nov 2026 (31 recognition transactions exist, 25 Committed in Nov to Jan):** the line's lookup to the header is `ffrr__RevenueRecognitionMaster__c`; every transaction has two lines, `Revenue` / Income Statement and `Deferred Revenue` / Balance Sheet, equal and opposite, so only Income Statement lines are used (the mapping rows `Revenue` and `300` match the account text); `ffrr__OriginatingProcess__c` is blank on every header, so a blank process is eligible; `ffrr__Company__c` holds the company name (blank on some lines, then the project's company is used); milestone lines have `Milestone__c` and no `Project__c`, so the project is read through `Milestone__r.pse__Project__c`. Spec 1.0.2.
- **Missing in the staging org and must be deployed before a run:** header `syncStatus__c`, `lastSyncTime__c`, `lastError__c` and line `NetSuite_Journal_Link__c` (metadata files are in `salesforce/force-app/main/default/objects/ffrr__RevenueRecognitionTransaction*`), plus `GL_Account_Mapping__mdt`.
- **Amounts and company (checked on RT-000030, 26 Nov 2026):** `ffrr__AmountRecognizedHome__c` is blank on the lines; `ffrr__AmountRecognized__c` holds the amount (2,800 and 35,000 USD). The flow uses the home amount when present, else the document amount if the line currency is `rj.ns.homeCurrency` (USD), else `MISSING_HOME_AMOUNT`. `ffrr__Company__c` is blank on milestone lines; the project's company (`pse__Company__r.Name`, a Foundations company, not the c2g company) is matched to the c2g company by name. Spec 1.0.3.
- **Verified end to end 26 Nov 2026 (sandbox 1094088-sb1, staging):** dry run, live post and a safe re-run of RT-000030 (PR-000094, job 756224, class 191 from the project's practice Healthcare PL4, location 21, subsidiary 2): NetSuite journal 4803863 / number 1814969, credit 37,800 to account 54 and debit 37,800 to 274, dated 2026-11-30 in Nov 2026; both Income Statement lines carry the journal link; the header carries the journal date and period. Fixes found on the way: `indexBy` is not core DataWeave; stored run state must be JSON text, not a parsed object; `lastSyncTime__c` needs a real date-time, not text (Salesforce: "value not of required type"). Not yet tested: the negative milestone (-25,000, sides swap), a month with several projects and journals, `maxJournals` across calls, a NetSuite rejection, reversals (not built).
- **Journal id and number on the header (changed 8 Dec 2026, spec 1.2.0):** `NetSuite_Journal_ID__c` and `_Number__c` now hold every journal of the header, comma-separated in the same order (Text 255, was Text 30; metadata in `sf/coalfire`, not yet deployed). Journals posted in an earlier run are read back from NetSuite by external id (SuiteQL on `transaction`, batches of 200) before the header write, so a retry no longer loses the id. A journal that is not found, a failed lookup, or a list over 255 characters ends the list with `MULTIPLE`. Replaces the earlier limitation where RT-000030 showed `MULTIPLE` although it has one journal (4803863 / 1814969). Ask for it to be shown on the header page layout. Tests: `rj-journal-numbers-test-suite.xml`.
- **Reconciliation compares revenue effect, not credit totals** (26 Nov 2026): a negative recognition debits revenue, so the credit total no longer matched the Certinia amount. `journalRevenue` and `postedRevenue` are credits to revenue minus debits to revenue, signed like `certiniaRecognized`. Negative milestone verified in a dry run (RT-000031: debit account 54 and credit account 274, 25,000, Dec 2026). Spec 1.0.5.
- **Token retry (27 Nov 2026):** a stale cached NetSuite token (HTTP 401, once, cleared by a restart) now gets one retry. `sys-netsuite-refresh-token-subflow` (new, in `sys-netsuite.xml`) drops the cached token and fetches a new one; the SuiteQL query sub-flow (`prc-payment-status-ns-query-subflow`, used by payment status and the journal) and the journal post (`prc-revenue-journal-ns-write-subflow`) call it once and repeat the request. A second 401 is a real authentication failure and still stops the run (FAILED). Each retry logs a WARN `NetSuite answered 401: the cached token was dropped and a new one is requested` (category `com.coalfire.netsuite`). Also applied (27 Nov 2026) to the other NetSuite call sites by wrapping each entry sub-flow: `sys-netsuite-get-document`, `-upsert-document`, `-get-customer`, `-find-job`, `-upsert-job` (the item index and the invoice export and project sync that call them are covered through these) and `prc-fx-rates-read-netsuite`. Each now has a thin wrapper of the same name and a `-once-subflow` holding the original steps, so callers are unchanged; each wrapper keeps its own payload variable (`nsRetry…`) because wrappers nest. Not tested: a 401 cannot be forced on demand, so the first real one will show in the log; because the invoice export now runs through these wrappers, run one invoice export after the next deploy to confirm nothing else changed.
- The posting period is resolved for the requested month (one SuiteQL query), not per journal; `PERIOD_NOT_FOUND` is added.
- A journal is skipped as already posted when every one of its lines carries `NetSuite_Journal_Link__c`; this is what lets `maxJournals` work across calls. The journal groups are built from all lines of the eligible headers, so their amounts and external ids do not change between calls.
- `currency` and `exchangeRate` are not sent (NetSuite defaults to the subsidiary currency at rate 1); home-currency amounts only.
- No new ErrorMap entries: per-journal codes are rows in the result, the HTTP surface reuses CONFLICT, TOO_MANY_CANDIDATES (too many lines, `rj.run.maxLines`) and the NetSuite and Certinia codes.
- Unverified names (staging session expired when checked): the line's lookup to the header (`rj.certinia.line.field.header`, assumed `ffrr__RevenueRecognitionTransaction__c`) and the content of `ffrr__Account__c` (code or name; both starter rows exist).
- The lock for a live run is `Document_Lock_Store` (15 minutes). A run longer than that can overlap a second live run; journals are idempotent, so the effect is repeated work, not duplicates.

Sources: SDD v0.14, process flows v1.2 section 5, mapping workbook v0.3 (J-01 to J-31), workshops 9 and 10, and read-only SuiteQL and Salesforce queries on 18 Nov 2026 (sandbox 1094088-sb1, `coalfire-staging`).

## What discovery found

**Certinia (staging)**
- Header `ffrr__RevenueRecognitionTransaction__c`: `Name`, `ffrr__RecognizedDate__c`, `ffrr__Period__c` (text), `ffrr__Currency__c`, `ffrr__Status__c` (In Progress, Committed, Error, Generating, Committing, Discarding, Discarded, Replaced), `ffrr__OriginatingProcess__c` (Revenue Recognition, Deferred Revenue True-Up, Transfer Previously Recognized), `ffrr__RecognitionMethod__c`. One header is one recognition run with many lines.
- Line `ffrr__RevenueRecognitionTransactionLine__c`: `ffrr__Account__c` (GLA revenue, text), `ffrr__AccountType__c`, `ffrr__Company__c` (text, on the line only), `ffrr__AmountRecognized__c`, `...Home__c`, `...Dual__c`, `ffrr__RecognizedToDate__c`, rates, `Project__c`, `Milestone__c`, `ffrr__Template__c`, `ffrr__CostCenter__c`, analysis items 1 to 8, record-name fields for the milestone or timecard source.
- Return fields on the header exist as text(30): `NetSuite_Journal_ID__c`, `_Number__c`, `_Date__c`, `_Period__c`. The header does not show `syncStatus__c`, `lastSyncTime__c`, `lastError__c` in the describe I ran (the workbook says they were created on 18 Nov): to re-verify. The line link `NetSuite_Journal_Link__c` was not checked.
- Staging has **0** recognition transactions, 0 summary rows, 0 Certinia journals. The GL chart is a placeholder (200 Deferred Revenue, 300 Revenue, `c2g__ExternalId__c` empty).
- **Project already carries the dimension keys** (`pse__Proj__c`, 8 of 39 staging projects populated; this contradicts workbook line O-18, which says the project id is still open): `NetSuite_Project_ID__c` (e.g. 756224), `NS_Practice_ID__c` (e.g. 191), `NS_Cost_Center_ID__c` (21), `Service_Order__c`, `Export_To_NetSuite__c`. In NetSuite, 756224 is a job (with OpenAir id and service order number), 191, 248 and 483 are active leaf classes, and 21 is location "Ops Admin". So `NetSuite_Project_ID__c` = job internal id, `NS_Practice_ID__c` = class internal id, `NS_Cost_Center_ID__c` = location internal id.

**NetSuite sandbox (legacy feed, custom form 118, `custbody_oa_rev_rec_id` set)**
- Journals per posting period: 24,981 (Jun), 24,712 (Jul), 26,554 (Aug 2026). August has 53,108 lines: every journal has exactly one credit and one debit line.
- Every line: subsidiary 2 (Coalfire Systems, Inc.), location 21 (Ops Admin), no department, no memo, `entity` = job (3,193 distinct projects), class set (52 distinct classes).
- Account pairs (revenue credit / deferred debit): services 400000 TAAS Revenue (id 54) / 250100 Deferred Revenue - Services (274), 25,789 journals; reimbursed travel 400500 (450) / 250130 Deferred Revenue - Travel (277), 759; reseller 400605 Reseller - Product Revenue (1404) / 250160 Reseller - Deferred Revenue (1405), 6. Class varies independently of the account (400000 alone spans many classes).
- Journals are dated within the month and posted after month end (legacy journal 4797223 dated 11 Aug, created 2 Sep, `approved` true). A manual journal (4801454) has `approved` false, so approval routing exists on form 118.
- Periods: Jul 2026 (310) and Aug 2026 (311) are closed and locked; Sep (312), Oct (314), Nov (315), Dec (316), Jan 2027 (404) are open.
- Deferred-revenue accounts that exist but were not used in August: 250000, 250105 Federal, 250110 ERC, 250120 Qualys, 250140, 250150, 250161, 250170, 250171, 250222, 250223. Finance must say whether any apply.

## SuiteQL requests for the user (Postman)

All: `POST https://1094088-sb1.suitetalk.api.netsuite.com/services/rest/query/v1/suiteql?limit=1000`, headers `Authorization: Bearer <token from tools/netsuite-token.sh>`, `Content-Type: application/json`, `Prefer: transient`, body `{"q": "<query>"}`. Quirks: no `ORDER BY` on aliases, `subsidiary` is not on `transaction` (it is on `transactionline`), `EXISTS` subqueries and multi-way joins over journal lines return HTTP 500 here, dates compare as `'MM/DD/YYYY'`.

1. Accounts: `SELECT id, acctnumber, accountsearchdisplayname, accttype, isinactive, subsidiary FROM account WHERE accttype IN ('Income','DeferRevenue') ORDER BY acctnumber` (`subsidiary` is a list of ids).
2. Projects (jobs, about 80,000 rows, so always filter): `SELECT id, entityid, companyname, customer, custentity_cfs_oaid, custentity_cfs_serviceordernum FROM job WHERE id IN (756224, 669654)` or `WHERE datecreated >= '08/01/2026'` (767 rows). Projects used by a month's journals: `SELECT DISTINCT tl.entity FROM transactionline tl JOIN transaction t ON t.id = tl.transaction WHERE t.type = 'Journal' AND t.customform = 118 AND t.custbody_oa_rev_rec_id IS NOT NULL AND t.postingperiod = 311`.
3. Account usage per period: `SELECT tl.account, COUNT(*) n FROM transactionline tl JOIN transaction t ON t.id = tl.transaction WHERE t.type = 'Journal' AND t.customform = 118 AND t.custbody_oa_rev_rec_id IS NOT NULL AND t.postingperiod = 311 AND tl.account IN (54, 274, 277, 450, 1404, 1405) GROUP BY tl.account` (an ungrouped scan of all accounts returned HTTP 500; keep the `IN` list).
4. Class and location: `SELECT tl.class, COUNT(*) n FROM ... AND t.postingperiod = 311 GROUP BY tl.class` then `SELECT id, fullname FROM classification WHERE id IN (...)`; locations the same with `tl.location`.
5. Periods: `SELECT id, periodname, startdate, closed, alllocked, isadjust FROM accountingperiod WHERE isquarter = 'F' AND isyear = 'F' AND startdate >= '07/01/2026'`.

## Mapping rules proposed from the evidence

| NetSuite journal field | Rule | Source |
|---|---|---|
| `subsidiary` | Certinia company Id to subsidiary id, from `mappings/company-subsidiary.json` (add prod ids) | Line `ffrr__Company__c` (text): resolve to the company Id first; unknown company is an error |
| `customForm` | `rj.ns.customForm` = 118 | Legacy form |
| `approved` | `rj.ns.approved` = true (posts immediately); a dry run is reviewed before each live month | Accepted Q7 |
| `currency`, `exchangeRate` | Subsidiary home currency, exchange rate 1, **home amounts only** (`ffrr__AmountRecognizedHome__c`). No dual currency or multi-book | Avoids a dependency on the FX sync; multi-book is an open decision |
| `tranDate` | Header `ffrr__RecognizedDate__c` | Direct |
| `postingPeriod` | Resolved from `tranDate` by SuiteQL on `accountingperiod`, cached for the run; `closed` or `alllocked` is an error `PERIOD_CLOSED` | Accepted Q8: fail and alert |
| line `entity` | `Project__c` to `NetSuite_Project_ID__c` | Project fields (verified against NetSuite jobs) |
| line `class` | `Project__c` to `NS_Practice_ID__c` | Project fields (verified: class ids) |
| line `location` | `Project__c` to `NS_Cost_Center_ID__c` | Project fields (21 in every legacy line) |
| line `department` | not sent | None in legacy |
| line `account` | Mapping table, below | Needs finance |
| line `debit`/`credit` | Deferred revenue line is the debit, revenue line the credit; a negative recognition swaps the sides | Legacy sample |
| `memo` | `<header Name> / <period>` on the journal; project service order on lines is optional | Traceability |

Eligibility (Q6, Q10): `ffrr__Status__c = 'Committed'`, `ffrr__OriginatingProcess__c = 'Revenue Recognition'` only (configurable list `rj.eligible.processes`), recognized date in the requested period, not yet acknowledged. True-up and transfer transactions are listed in the result as `skipped` with the reason, never posted silently.

### Account mapping: what SuiteQL cannot give

SuiteQL gives the NetSuite side only (account id, number, type, subsidiaries). The Certinia key and the decision are missing: staging has a placeholder chart and no `c2g__ExternalId__c`, and there is no recognition data showing which GLA lands on a line (`ffrr__Account__c` is text, probably a name or code). Proposed format: Salesforce custom metadata `GL_Account_Mapping__mdt`, read like `Item_Mapping__mdt` (fields `Certinia_GLA_Code__c`, `NetSuite_Account_Id__c`, `NetSuite_Account_Number__c`, `Role__c` = REVENUE or DEFERRED, `Active__c`), so the finance admin maintains it without a deploy. Initial rows from the legacy evidence (three pairs, six rows): 400000 / 250100, 400500 / 250130, 400605 / 250160. Coalfire finance maintains it and confirms which Certinia GLA codes map to which NetSuite account; the NetSuite account internal id is used, not the number (the account external id test, O-22, is not needed). Missing mapping is `MISSING_ACCOUNT_MAPPING` (422) on that group only.

## Flow (summary posting, Q5)

No new scheduler (Q6): Coalfire kicks the month off by `POST /postings` after the first-business-day reconciliation, which the workshop describes as a manual 4 to 6 hour review followed by the integration run. Ad hoc runs are the same call. A scheduler can be added later for one more flow.

1. **Select:** read Committed, not-yet-acknowledged headers whose `ffrr__RecognizedDate__c` falls in `period`, then their lines in pages (about 53,000 lines in a legacy-sized month, so bulk or paged SOQL, `rj.run.pageSize`).
2. **Group in DataWeave** (`rj-plan.dwl`, not the native summary object, which has 0 rows and cannot be tested; the key is the same and can be switched later): one journal per **subsidiary x project x period**, one credit and one debit line per class and account pair, amounts summed and rounded to 2 places. About 3,200 journals for a legacy-sized August instead of 26,554.
3. **Validate** each journal: debits equal credits, every account, project and class resolved, subsidiary mapped, period open. Failing groups become `errors` rows and are not sent; the others still go.
4. **Dry run (default):** return the plan, nothing is written to NetSuite or Certinia.
5. **Live:** for each journal, `PUT /journalEntry/eid:<externalId>?replace=line` (upsert, the existing token sub-flow and `sys-netsuite` request pattern), then read back `id`, `tranId`, `tranDate`, `postingPeriod`.
6. **Return values to Certinia:** each contributing line gets `NetSuite_Journal_Link__c` (journal URL). The header gets `syncStatus__c` = ACKNOWLEDGED, `lastSyncTime__c`, `NetSuite_Period__c` and `NetSuite_Journal_Date__c`; a header produces many journals, so `NetSuite_Journal_ID__c` and `_Number__c` are filled only when the run produced exactly one journal, otherwise set to `MULTIPLE` (decision D1). Failures set `syncStatus__c` = ERROR and `lastError__c`.
7. The run is **asynchronous** (an `async` scope inside a resource flow, like `prc-invoice-to-ledger`): `POST` returns 202 with a `runId`, progress and the result are stored in `Run_State_Store` as `rj-<runId>` (7 days).

Reversals and reposts (Q9, built 2 Dec 2026, spec 1.1.0). **What Certinia does** (checked in staging on RT-000030, 2 Dec 2026): Discard on a Committed transaction runs a background process (Discard Transactions), the header becomes Discarded, its lines stay, and Certinia creates no reversing transaction; the NetSuite journal stays posted. A Replaced header is a different path and its behaviour after posting is untested (the two Replaced headers in staging were never posted and have no lines). **What the app does:** a request with `reversalPeriod` (YYYY-MM) also selects headers whose status is in `rj.reversal.statuses` (Discarded, Replaced) and whose sync status is ACKNOWLEDGED, in any month. The same Income Statement lines are planned in `rj-plan.dwl` again (mode `reversal`) with the amounts negated, one journal per header x subsidiary x project, dated the first day of `reversalPeriod` in that NetSuite period (PERIOD_CLOSED when closed; a closed original period does not matter). External id `CRJ-REV-<header>-<subsidiary>-<NetSuite project>`: per header, not per original journal, because one original journal can hold several headers and only the discarded one is reversed; a repeat replaces the same journal. Reversals are planned first and count against `maxJournals`. When all of a header's reversing journals are posted it gets sync status `REVERSED` (restricted picklist value to deploy) and the reversing journal id and number in `NetSuite_Reversal_Journal__c` (new text field to deploy); the original journal fields stay. A failure leaves the header ACKNOWLEDGED with `lastError__c` "REVERSAL: ..." so the next run retries. A header without Income Statement lines is listed under `reversals.skipped` with NO_LINES_TO_REVERSE and stays ACKNOWLEDGED. Assumptions to confirm with Coalfire: the reversal date (first day of the reversal period) and that the reversal period is the month the run is posted in (current month). Repost of an errored or unacknowledged group is unchanged: the same external id with `replace=line`.

## Idempotency

`externalId` = `CRJ-<yyyymm>-<subsidiaryId>-<NetSuite project id>-<lowest header Name in the group>`. A retried run with the same eligible set re-sends the same keys and `replace=line` makes the retry a no-op; acknowledgment is written only after NetSuite confirms. Once a header is ACKNOWLEDGED it is excluded, so later runs never touch posted journals. Assumption to test: the lowest-name part of the key stays stable if a failed run is repeated after new headers were committed; if not, the key should drop it and exclude already-posted lines in another way.

## Routes (new spec, router `prc-revenue-journal-config`, resource flows in `api-resources.xml`)

- `POST /prc-revenue-journal/api/v1/postings` body `{ "period": "2026-08", "dryRun": true, "subsidiaryIds": ["2"], "transactionNames": ["..."], "reversalPeriod": "2026-11", "maxJournals": 200 }`. Dry run is the default. `maxJournals` caps a live batch so the first live batch can be small (idempotent, the rest is taken by calling again). 202 with `runId`.
- `GET /prc-revenue-journal/api/v1/postings/{runId}` returns the stored plan or result (404 after 7 days).
- `X-APIM-ID` required.

Result: `runId`, `trigger`, `dryRun`, `period`, `summary` (headers, lines, journals, debitTotal, creditTotal, skipped, errors), `journals[]` (`externalId`, `subsidiary`, `projectId`, `lines`, totals, `action`, and on live runs `netsuite` { `id`, `tranId`, `tranDate`, `postingPeriod` }), `skipped[]`, `errors[]` (`externalId`, `code`, `message`), `reversals[]`.

## Errors

Existing `ErrorMap.dwl` codes apply (`NETSUITE_REJECTED` 422, `NETSUITE_UNAVAILABLE` 503, `NETSUITE_AUTH_FAILED`, `CERTINIA_UNAVAILABLE`). New per-journal codes (rows in the result, plus ErrorMap entries for the HTTP surface): `PERIOD_CLOSED`, `MISSING_ACCOUNT_MAPPING`, `MISSING_PROJECT_MAPPING` (project without `NetSuite_Project_ID__c` or class), `UNMAPPED_COMPANY`, `UNBALANCED_JOURNAL`. A request when a run for the same period is active returns 409 `CONFLICT` (lock in the object store, as the invoice export does).

## Reconciliation

Every result carries the Certinia total (home currency, per subsidiary) and the posted total from NetSuite so finance can compare. A read-only check: `GET /postings/{runId}` plus a Postman SuiteQL sum of the journals by `memo` or external id prefix. The monthly manual review stays as the backup control.

## Flow count

Adds **0** flows with an event source (no scheduler, no listener). Per deployment stays at what payment status leaves it: **3** of 50.

## What must exist before it can run

Certinia: Revenue Management configured and a recognition run committed in staging (none exist); Coalfire's real GL chart and the `GL_Account_Mapping__mdt` rows; `NetSuite_Project_ID__c`, `NS_Practice_ID__c`, `NS_Cost_Center_ID__c` populated on the projects (8 of 39 now; who populates them is open); the header sync fields (re-verify) and line link; company ids for production in `company-subsidiary.json`.
NetSuite: custom form 118 available to the integration role, open periods, an integration role with journal create rights. Nothing new to create.

## Decisions for the user and Coalfire finance

- D1: journal references on a header that spawns many journals (proposal above: `MULTIPLE`, link on the line). Alternative: granular posting, one journal per header, which makes CRTN-231 hold and returns one journal id.
- D2: the Certinia source of each GLA key (staging has no data), and whether the other deferred accounts (250105, 250110, 250120, ...) are ever used.
- D3: unbilled revenue and the manual monthly reclass: not posted by this flow (only deferred to revenue), as in the legacy feed.
- D4: UK (6), Controls (3) and Argentina (24) entities: supported by the subsidiary file, but untested and with no legacy journals.
- D5: revenue recognized to date, template and customer: not sent (no native field); add to the memo only if finance wants it.
- Not verified offline: DataWeave and connectors; `PUT ... eid ...?replace=line` creating a journal; whether the 3,200 journals fit a run window (about one second each assumed); the Certinia `ffrr__Account__c` content.

## Why RT-000030 showed Discarded in the 7 Dec 2026 review (story 3)

RT-000030 was created on 26 Nov 2026 (status Committed) and its journal was posted from it that day: NetSuite 4803863 / number 1814969. On 2 Dec 2026 (14:54 and 14:58 UTC) Paul Wills discarded it in Certinia as the reversal test case (field history: Committed, then Discarding, then Discarded). So the Discarded header with a journal that was already sent is a test record, not a posting error. Checked: a posting run selects headers with status Committed only (`rj-where.dwl`, `rj.eligible.status`), so a Discarded header is never posted again; Discarded and Replaced headers are only read by a reversal run (`rj-rev-where.dwl`) when `reversalPeriod` is sent. Its `MULTIPLE` journal fields are the old limitation fixed on 8 Dec 2026; because posting runs skip Discarded headers, it needs a one-off edit to show 4803863 / 1814969.

## Reversal is on hold (decision from the review call, 7 Dec 2026)

On the NetSuite integration review call on 7 Dec 2026 the Coalfire team (CF) said reversals are not a scenario to worry about for now: a corrected recognition is posted the same way as the original, with no reversal process. **Reversal is therefore on hold.** The reversal run (`reversalPeriod`, `NetSuite_Reversal_Journal__c`, the REVERSED sync status; spec 1.1.0, built 2 Dec 2026) stays in the code but is not part of the go-live scope, is not to be demonstrated or relied on, and its Salesforce field `NetSuite_Reversal_Journal__c` is not deployed to staging. Nothing was removed, so it can be resumed if the team changes its mind. See `docs/revenue-journal-reversal-test-plan.md` (untested).
