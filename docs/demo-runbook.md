# NetSuite integration demo runbook (Coalfire finance, Monday)

Prepared 6 Dec 2026. Sandbox only: NetSuite `1094088-sb1`, Salesforce `coalfire-staging`. Production access is pending.
Postman variables: `{{app}}` = the Mule host (`http://localhost:8081` for local Studio, the CloudHub URL otherwise), `{{apim}}` = the shared secret.
Every call below sends `X-APIM-ID: {{apim}}` and `Content-Type: application/json`. Paths are under `{{app}}`.

**Status legend.** "Run 6 Dec" means I ran it against the local app and the sandbox/staging reads (read-only, dry run) and the response shown is real. "Not run" means nothing was executed; the expected result is from the plans.

---

## 0. Pre-flight (10 lines, do on Monday morning)

1. App running (`GET {{app}}/prc-invoice-to-ledger/api/v1/health` returns 200 UP). The local app I tested runs with `mule.env=uat` and `SECURE_KEY_DEV`.
2. `{{apim}}` set in the Postman environment; Postman `{{app}}` points at the same host.
3. NetSuite sandbox login open in a browser: tabs for Invoices, Credit Memos, Journals (Transactions > Financial), Customer Payments, Projects.
4. Salesforce staging (`coalfire--staging.sandbox.my.salesforce.com`) logged in, with tabs: Sales Invoices list, Sales Credit Notes, Recognition Transactions, Projects, and the **NetSuite Invoice Sync** tab.
5. Run order-0 health check, then item 1 dry run of SIN000006 and record the result in the table at the end (memo, class and project warnings had not been confirmed when this was written).
6. If you demo the Salesforce screens (bulk screen, "Send to NetSuite" buttons): Salesforce calls Mule through the named credential `Mule_Integration_API`. It cannot reach `localhost`. Either point it at the CloudHub app or skip the screens and use Postman. Open question for you: what host is in that credential now? (I could not read it.)
7. NetSuite token: the app fetches its own. If any call returns 401 `NETSUITE_AUTH_FAILED`, restart the app (known issue: cached token never discarded after a 401).
8. Do the staging data resets in section 9 first (they are listed with the OK they need).
9. Keep `docs/demo-runbook.md` open next to Postman; every step has a fallback.
10. Do not show: section 10.

---

## 1. Dry run mode

**Talk track.** Before anything is written, finance can ask the integration "what would you do?" It reads the Certinia invoice, finds the NetSuite customer and subsidiary and reports problems (no class, no project, no ship-to) with nothing written to NetSuite or Certinia. Safe to run on any invoice, any time.

**Postman.** `POST {{app}}/prc-invoice-to-ledger/api/v1/invoice-exports`
```json
{ "trigger": "MANUAL", "documentType": "INVOICE", "dryRun": true,
  "documentIds": ["aEiiW00000000mPSAQ", "aEiiW00000000UfSAI"] }
```
Returns 202 with a `runId`. Then `GET {{app}}/prc-invoice-to-ledger/api/v1/invoice-exports/{{runId}}` (poll after about 5 seconds).
Records: SIN000017 (`aEiiW00000000mPSAQ`, RecordPoint, 4,000, never exported) and SIN000006 (`aEiiW00000000UfSAI`, RecordPoint, exported as NetSuite 4804564).

**Point at.** `outcome: SKIPPED`, `counts` all zero, the `warnings` list. In NetSuite: search the invoice, nothing new.

**Expected (run 6 Dec, 8 invoices in one run, COMPLETED in 5 seconds).** SIN000017: SKIPPED, certinia total 4,000, warnings `SHIP_TO_MISSING`, `NS_PROJECT_MISSING`. SIN000006: SKIPPED, warnings `CLASS_MISSING`, `NS_PROJECT_MISSING` (twice, two lines). Other invoices in that run: SIN000025 SHIP_TO_MISSING only (cleanest), SIN000016 and SIN000019 SHIP_TO_MISSING + NS_PROJECT_MISSING, SIN000024 HEADER_PROJECT_NOT_IN_NETSUITE + PROJECT_MISSING + SHIP_TO_MISSING.
Limits to say out loud: the dry run does **not** resolve items and does not say create vs update (test 19 in the test pack); `syncStatus` shows PENDING even for exported invoices.

**Fallback.** Run the same body for SIN000025 (`aEiiW00000000zJSAQ`). If the run stays QUEUED, wait 20 seconds; if the app is down, show the stored result from the 6 Dec run (this file).
**Reset.** None (no writes).

Also show the dry run for the other flows as you reach them (items 4, 5, 7, 8).

---

## 2. Invoice submission (Certinia sales invoice to NetSuite invoice)

**Talk track.** One click (or one call) turns an approved Certinia sales invoice into a NetSuite invoice: customer found by the Salesforce Account Id, items mapped, class and project from the practice, tax from Avalara, and the NetSuite id, number, total and tax written back to Certinia. A second send updates the same invoice instead of duplicating.

### 2a. CREATE (SIN000017, never exported)
`POST {{app}}/prc-invoice-to-ledger/api/v1/invoice-exports`
```json
{ "trigger": "MANUAL", "documentType": "INVOICE", "dryRun": false, "documentIds": ["aEiiW00000000mPSAQ"] }
```
Poll the `runId`. Expected (from earlier live runs, **not run 6 Dec**): `COMPLETED`, `created: 1`, `totalsMismatch: 0`, 30 to 105 seconds for a create (be ready to talk). Item resolves by its own external id to NetSuite item 1680 (Gap Analysis for NIS2).
**Point at.** Certinia SIN000017: `syncStatus` ACKNOWLEDGED, NetSuite id, number and total, Avalara tax. NetSuite: the new invoice, customer RecordPoint Software APAC Pty Ltd (4989), class (blank because of CLASS_MISSING; acknowledge it), line field `custcol_certinia_line_id`.

### 2b. UPDATE (SIN000006, already in NetSuite as 4804564)
Same body with `"documentIds": ["aEiiW00000000UfSAI"]`. Expected: `updated: 1`, same NetSuite id 4804564, total unchanged (lines replaced, not doubled). About 30 seconds.
Do this **after** the description is set (item 6) so the same call shows the memo.

### 2c. Bulk submission screen (Salesforce)
Deployed in staging on 6 Dec (Apex `CertiniaInvoiceBulkExport`, LWC `netsuiteInvoiceSync`, tab **NetSuite Invoice Sync**). Steps: open the tab, filter NetSuite sync status = blank/PENDING, tick SIN000017 (and SIN000025 for a two-invoice run), leave **Dry run** ticked first, Start, wait for the 5-second polling, show one row per invoice, then untick Dry run and run again for real.
Status: **not run** by me (needs a browser session and a reachable Mule host; see pre-flight 6). Dry-run it on Sunday.
**Fallback.** The same thing in Postman with up to 200 `documentIds` (it is one call underneath).

**Fallback for the whole item.** Show the existing NetSuite invoices already created by the integration: 4804564 (SIN000006), 4803463 (SIN000016), 4803663 (SIN000024), 4804764 (SIN000032). Tax evidence: earlier invoice SIN000008 showed Avalara 288.40, but its NetSuite record (4802362) **no longer exists in the sandbox**; do not use SIN000008.
**Reset.** To re-create SIN000017 from scratch: delete the NetSuite invoice (UI, or `DELETE https://1094088-sb1.suitetalk.api.netsuite.com/services/rest/record/v1/invoice/eid:aEiiW00000000mPSAQ`) and set Certinia `syncStatus__c` back to blank. (Writes: ask first, see section 9.)

---

## 3. Credit notes (Certinia credit note = NetSuite credit memo)

**Talk track.** Same pipeline, same endpoint. Certinia calls it a sales credit note, NetSuite calls it a credit memo. Different form (128), same checks.

**Postman.** Dry run first: `POST {{app}}/prc-invoice-to-ledger/api/v1/invoice-exports`
```json
{ "trigger": "MANUAL", "documentType": "CREDIT_NOTE", "dryRun": true,
  "documentIds": ["aEDiW00000000UfWAI", "aEDiW00000000hZWAQ"] }
```
**Run 6 Dec:** COMPLETED, SCR000000 (RecordPoint, 2,800) SKIPPED warnings CLASS_MISSING, SHIP_TO_MISSING, NS_PROJECT_MISSING; SCR000001 (Satori Cyber, 25,000) SKIPPED warnings SHIP_TO_MISSING, NS_PROJECT_MISSING.
Live: same body with `"dryRun": false` and one id, **SCR000000**. Expected (**not run**): `created: 1`, a NetSuite credit memo on form 128, number written back to `NetSuite_Credit_Note_Number__c`.

**Salesforce button (added 7 Dec, staging).** Open the Sales Credit Note, choose **Send to NetSuite**, then **Send** (flow `Send_Credit_Note_To_NetSuite`, Apex `CertiniaCreditNoteExport`, same call as the Postman body above with `dryRun` false). Refresh after about 35 s and read Sync Status and NetSuite Credit Note Number. The action must be added to the Sales Credit Note page layout in Setup before it shows (not deployed with the code). Not yet run end to end.
Reset for the button: same as below.

**Gap you must decide.** Neither credit note is linked to an invoice in Certinia (`c2g__Invoice__c` is empty), so the credit memo will not apply to an invoice in NetSuite (`createdFrom` link was "created, not read back" in the test results, and a real credit-note export has never been run, test 38). Option: link SCR000000 to SIN000006 (staging write, section 9) and run it once on Sunday.
**Fallback.** Show the credit memo created by the earlier sys-API test if still present, or the dry-run output above.
**Reset.** Delete the credit memo (`.../record/v1/creditMemo/eid:aEDiW00000000UfWAI`), clear Certinia `syncStatus__c`.

---

## 4. Journal entries (revenue journal, including the reversal)

**Talk track.** Certinia revenue recognition for a month becomes NetSuite journals, one per project/class, debit deferred revenue 274 and credit revenue 54 (the dry run lists the accounts). A discarded recognition is reversed with a mirror journal in the next period. A bad project mapping is reported without stopping the others.

### 4a. Month run: use **2026-12** (already staged, nothing to create)
`POST {{app}}/prc-revenue-journal/api/v1/postings` body `{ "period": "2026-12", "dryRun": true }`, then `GET {{app}}/prc-revenue-journal/api/v1/postings/{{runId}}`.
**Run 6 Dec:** COMPLETED. 9 headers, 6 journals: **3 to post** (debits 25,000.00 + 18,545.46 + 25,833.33 = **69,378.79**) and 3 errors.
- `CRJ-202612-2-756224-RT-000031` 25,000.00 (job 756224)
- `CRJ-202612-2-775962-RT-000007` 18,545.46 (job 775962)
- `CRJ-202612-2-781980-RT-000015` 25,833.33 (RT-000015 + RT-000019, job 781980)
- `CRJ-202612-NA-X-RT-000033`, `-RT-000035`, `-RT-000036` errors: `UNMAPPED_COMPANY, MISSING_PROJECT_MAPPING` (use these to show error isolation).
Live: same body with `"dryRun": false`. Expected (**not run**): 3 posted, 3 errors, about 5 seconds per journal. Check NetSuite journals by memo (e.g. "RT-000031 / 2026-12"), accounts 54 and 274, class and job.
`2026-11` is now mostly done: 1 journal to post (259.26, RT-000032, job 778499) and 3 errors (RT-000009, 28, 32); Nov journals already in NetSuite: 4803863, 4803963, 4803964, 4804063, 4804064, 4804163 (verified to exist). `2027-01` dry run: 2 to post, 1 error. Period check: Oct 2026 to Jan 2027 are open in NetSuite.
**Do not post 2026-12 live twice**: after a live run those headers are ACKNOWLEDGED and drop out.

### 4b. Reversal (RT-000030, discarded in Certinia, posted as NetSuite journal 4803863 / 1814969, 37,800)
Dry run, `POST {{app}}/prc-revenue-journal/api/v1/postings`:
```json
{ "period": "2026-12", "dryRun": true, "reversalPeriod": "2026-12", "transactionNames": ["RT-000030"] }
```
**Run 6 Dec:** COMPLETED; `reversals.summary` 1 header, 1 journal `CRJ-REV-RT-000030-2-756224`, tran date 2026-12-01, debit 37,800 to account 54, credit 37,800 to account 274, NetSuite period Dec 2026 (id 316, open), header status Discarded, no problems. (`originalJournals` shows `MULTIPLE` rather than 4803863/1814969, so do not promise the original journal number in the dry run.)
**Update 7 Dec: the field and the `REVERSED` value are now deployed and the integration permission set has edit access (done). The live reversal itself has not been run.** Original note: staging did not have the field `NetSuite_Reversal_Journal__c` nor the `REVERSED` status value (confirmed by query on 6 Dec; the files are in `sf/coalfire` but not deployed), and the field is not in `Mulesoft_Integration_PS`. Needs: deploy both (staging metadata write, section 9), add the field to the permission set, then live `"dryRun": false`. If you skip this, demo the reversal as a dry run only and say so.
**Fallback.** Show NetSuite journal 4803863 and the dry-run output.
**Reset (after a live reversal).** In NetSuite delete or reverse the reversing journal; set RT-000030 `syncStatus__c` back to ACKNOWLEDGED and clear `NetSuite_Reversal_Journal__c`.

---

## 5. Payments (payment status, NetSuite to Certinia)

**Talk track.** Cash is applied in NetSuite. The sync reads it and updates Certinia: paid status, cash received, credits applied, outstanding, last payment date and number. Credit notes show as credits, not cash, and do not mark the invoice paid.

**Postman.** `POST {{app}}/prc-payment-status/api/v1/syncs` body below, then `GET .../syncs/{{runId}}`.
```json
{ "dryRun": true, "invoiceNames": ["SIN000024", "SIN000016", "SIN000006", "SIN000021"] }
```
(`dryRun: false` writes the Certinia fields. Dry run is the default; `"mode": "FULL"` reads every exported invoice.)

**Run 6 Dec (dry run, 5 invoices incl. SIN000008):** candidates 5, toUpdate 2, unchanged 2, errors 1.
- SIN000006 (4804564): update to status Open, outstanding 18,048.50, cash 0, credits 0.
- SIN000021 (4804266): update to Open, outstanding 27,575.00.
- SIN000024 and SIN000016: unchanged (already synced: SIN000024 Paid In Full, cash 1.09, last payment 27 Nov, number 100003912744, NetSuite payment 4804263; SIN000016 Open, 27,218.75).
- SIN000008: `NETSUITE_NOT_FOUND` (its NetSuite invoice 4802362 is gone). Exclude it.

**Staging data for the story.**
- Paid in full: **SIN000024** (no write needed). Point at Certinia fields and NetSuite payment 100003912744.
- Partial then full: **SIN000021** (NetSuite 4804266, 27,575.00, still no payment). Needs you in NetSuite: apply a customer payment of 10,000.00, run live sync (`dryRun:false`, `invoiceNames:["SIN000021"]`), expect outstanding 17,575.00, cash 10,000.00, status still Open; apply 17,575.00, sync, expect outstanding 0, Paid In Full. NetSuite only has Open / Paid In Full, so there is no "Part paid" text (see evidence plan).
- Credit note: **SIN000016** (NetSuite 4803463, 27,218.75): create a credit memo of 5,000.00 in NetSuite and apply it to the invoice; sync; expect credits 5,000.00, cash 0, outstanding 22,218.75, status Open.
All payment/credit steps are NetSuite sandbox writes (section 9). Aging is not built (Certinia formula owned by Coalfire): do not claim it.
Name caution: the Satori Cyber invoices (SIN000016, 21, 24) sit on NetSuite customer 441122, which is named **BigID** in the sandbox (known sandbox account mix-up). Say so before someone asks.
**Fallback.** SIN000024 plus the dry-run output above. **Reset.** Delete the test payments/credit memo in NetSuite; Certinia `NetSuite_*` fields are overwritten by the next sync (`FULL`).

---

## 6. Memos (description to NetSuite memo)

**Talk track.** The Certinia invoice or credit note description travels into the NetSuite memo, so what the account team wrote is what the customer statement team sees.

**Staging data.** Today every invoice and credit note has an empty description (`c2g__InvoiceDescription__c`, `c2g__CreditNoteDescription__c`; checked 6 Dec). Set one on SIN000006 (e.g. "Demo memo: SOC 2 readiness, Dec 2026"; section 9, needs OK).
**Steps.** Re-send SIN000006 (item 2b). In NetSuite open invoice 4804564 and read the **Memo** field. Optionally the same for a credit note.
**Expected.** Memo equals the Certinia description. **Not run**: this mapping has never been executed and the dry run does not show the memo. Run it on Sunday; if the memo is blank, the fallback is to say it is configured and show the field in the mapping (`docs/SIN000008-field-comparison.csv`).
**Reset.** Clear the description in Certinia and re-send.

---

## 7. Project sync (Certinia project to NetSuite project/job)

**Talk track.** A project in Certinia gets its NetSuite project (job) so hours, journals and invoices tie to the same project. The integration finds an existing one, links it, or creates it, and writes the NetSuite id back to Certinia. It never creates a duplicate.

**Postman.** `POST {{app}}/prc-project-sync/api/v1/project-syncs` (synchronous 200)
```json
{ "dryRun": true, "projectIds": ["aHRiW00000001ybWAA", "aHRiW000000028HWAQ"] }
```
**Run 6 Dec (dry run):**
- PR-000091 `aHRiW00000001ybWAA` "Test Bill Estimate001": `UNCHANGED`, NetSuite 782889 (job exists in sandbox, external id = Salesforce project id).
- PR-000097 `aHRiW000000028HWAQ` "Test Netsuite001" (Adobe): `CREATED` (would create), customer found NetSuite 4805, subsidiary 2, with the job body returned.
- (Spare: PR-000099 `aHRiW00000002BVWAY` "Satori Project": would create, customer 441122 = "BigID".)
**Live.** Same body for PR-000097 only with `"dryRun": false`. Expected (**not run**): `CREATED`, new job id, written to `NetSuite_Project_ID__c`; about 10 to 30 seconds. Then the same call again returns `UNCHANGED`.
**Salesforce button.** The quick action "Send to NetSuite" exists on Project in staging, and the three result fields (`NetSuite_Sync_Status__c`, `NetSuite_Sync_Error__c`, `NetSuite_Last_Sync__c`) exist (7 Dec deploy reported them unchanged; my 6 Dec query only failed because my API user cannot see them). Not clicked yet; see pre-flight 6 for the host.
**Fallback.** Show PR-000091 / job 782889 and the UNCHANGED dry run. **Reset.** Clear `NetSuite_Project_ID__c` on PR-000097 and delete the NetSuite job (`DELETE .../record/v1/job/eid:aHRiW000000028HWAQ`); a re-run then links the job (LINKED) if you leave it in NetSuite.
Customer auto-create (`netsuite.customer.autoCreate`) is off by default and not run; do not show.

---

## 8. Extra: FX rate sync (NetSuite to Certinia, every 2 hours)

**Talk track.** Exchange rates loaded into NetSuite (Xignite) are copied into Certinia so both ledgers use the same rate. One scheduled job; manual run for the demo.
**Postman.** `POST {{app}}/prc-fx-rates/api/v1/syncs` body `{ "dryRun": true, "sinceDate": "2026-12-01" }`.
**Run 6 Dec:** `toCreate 4`, `unchanged 2`, `netsuiteRowsRead 6`, one target (Coalfire Systems Limited, base GBP, USD), max NetSuite rate id 198298; no failures. Live (`dryRun:false`, **not run**) writes the 4 new rates; the earlier live sync loaded 15 rates (18 Nov to 2 Dec).
Cadence: the design doc says daily 06:00; "every 2 hours" is the target, confirm the cron before saying it. Schedulers are stopped in dev.
**Reset.** Delete the `c2g__codaExchangeRate__c` rows whose external id starts `NS-`; re-run.

**Built, not demoed:** expense import (Emburse to Certinia, merged from Sudarshan, `prc-expense-import`) and Workday skills (middleware posts skill rows to `prc-workday-skills`).

---

## 9. Reference validation, staged data and what needs your OK

### 9.1 Reference validation (read-only, 6 Dec; SuiteQL on the sandbox + SOQL on staging)

| Demo record | Salesforce Account | NetSuite customer (`custentity_oa_sfa_id`) | Product2 (item tier) | NetSuite item, subsidiary 2 | Result |
|---|---|---|---|---|---|
| SIN000017 (create) | RecordPoint `0013200001De2IkAAJ` | 4989 "RecordPoint Software APAC Pty Ltd", sub 2 | `01tiW000000jx4JQAQ` (own external id) | 1680, active | Pass |
| SIN000006 (update, NS 4804564) | RecordPoint | 4989 | not re-checked per line | exists, open, 18,048.50 | Pass for customer; items not read |
| SIN000025 (spare) | Satori Cyber `001UR00000elQckYAE` | 441122 "BigID", sub 2 (name wrong) | `01tiW000000jxKAQAY`: CMDT product row, **item 429** (TEST ONLY row; own item 1507 exists) | 429 active sub 2 | Pass, with name and item caveats |
| SIN000016 / 021 / 024 | Satori Cyber | 441122 "BigID" | `01tiW000000jwCbQAI`: CMDT TEST_ONLY row, **item 429** (own item 1035 exists) | 429 | Pass, same caveats |
| SIN000020 (spare) | Phil's Donut Shop `00160000010RfHvAAK` | 4510, sub 2 | `01tiW000000jxKAQAY` -> 429 | 429 | Pass |
| SIN000026 (spare) | RecordPoint | 4989 | `01tiW000000jv5yQAA` (own external id) | 1383 | Pass |
| SCR000000 | RecordPoint | 4989 | `01tiW000000jxKAQAY` -> 429 | 429 | Pass |
| SCR000001 | Satori Cyber | 441122 | `01tiW000000jwCbQAI` -> 429 | 429 | Pass |
| SIN000008 | RecordPoint | 4989 | -> 429 | n/a | **Fail: NetSuite invoice 4802362 deleted**, Certinia still says ACKNOWLEDGED. Do not use. |
| Project PR-000091 | Satori Cyber | parent 441122 | n/a | job 782889 active, sub 2 | Pass |
| Project PR-000097 | Adobe | 4805, sub 2 | n/a | no job yet | Pass (create) |
| Journals: jobs 756224, 775962, 781980, 778898, 778499, 781074 | n/a | n/a | n/a | all active, sub 2 | Pass |
| Revenue period | n/a | n/a | n/a | Oct 2026 to Jan 2027 open | Pass |

Mapping tiers resolved: provided id (none supplied), `Item_Mapping__mdt` by product (3 rows: `jxKAQAY`->429, `jxK9QAI`->429, `jwCbQAI`->429), by component (`HITRUST Control Re-Testing`->517), own external id, name. Caveat: the three product rows send those products to item 429 "Business Impact Analysis", not their own matching items (1507, 1035). Two are labelled test-only. If finance looks at line items, it shows the wrong item name. Fix (needs OK): delete or deactivate those rows in staging so the own-external-id tier applies, wait up to 10 minutes for the cache. Item-by-line resolution is **not** exercised by the dry run, so the first real item check is the live send.

Gaps found:
1. SIN000008 and SIN000019 (NetSuite 4803162) no longer exist in NetSuite; Certinia holds stale ids. Also SIN000043 shows ERROR in Certinia while NetSuite has 4805064.
2. Satori Cyber maps to a NetSuite customer named BigID.
3. `NetSuite_Reversal_Journal__c`, status `REVERSED`, and the three project sync fields are not deployed in staging.
4. Credit notes are not linked to invoices.
5. No invoice description exists anywhere (memo untested).
6. Every demo invoice returns CLASS_MISSING, NS_PROJECT_MISSING or SHIP_TO_MISSING warnings (the practice class id is loaded on few projects).

### 9.2 Writes needed (none done; each needs your explicit OK)

| # | Write | Why | Undo |
|---|---|---|---|
| W1 | Set `c2g__InvoiceDescription__c` on SIN000006 | memo demo | clear the field |
| W2 | Live export of SIN000017 and SIN000006, SCR000000 (NetSuite + Certinia write-back), preferably as a Sunday rehearsal | item 2, 3, 6 | delete NetSuite docs (paths above), clear `syncStatus__c` |
| W3 | Set `c2g__Invoice__c` on SCR000000 to SIN000006 | credit memo applies to an invoice | clear the field |
| W4 | Deploy `NetSuite_Reversal_Journal__c`, `REVERSED`, add to `Mulesoft_Integration_PS` | live reversal | remove the field/permission |
| W5 | Deploy `NetSuite_Sync_Status__c`, `NetSuite_Sync_Error__c`, `NetSuite_Last_Sync__c` on Project | Send to NetSuite button | remove fields |
| W6 | NetSuite: two payments on 4804266 (10,000.00 and 17,575.00); credit memo 5,000.00 applied to 4803463 | item 5 | delete the transactions |
| W7 | Live project sync of PR-000097; live revenue posting 2026-12; live FX sync | items 7, 4, 8 | see each Reset |
| W8 | Deactivate the three product rows in `Item_Mapping__mdt` | correct item names | reactivate |

---

## 10. Known gaps: do not show

- NetSuite field names for opportunity, billing event and milestone are still needed from Ted: these are read from Certinia but not sent to NetSuite.
- Dimension 1 vs 2 for practice (class) is undecided; project creation Part 2 approval is open.
- Customer id backfill (`custentity_oa_sfa_id`) is a separate project: only 409 of 1,152 customers invoiced in 2026 hold a usable id in production, so many production invoices would be rejected `MISSING_CUSTOMER_MAPPING` until it is done. The sandbox demo does not show this.
- Production access is pending: the demo is sandbox only. Do not say "live".
- Memo, class, milestone reads: not executed when this was written (memo still untested; class warnings seen above).
- Aging is not built. "Part paid" text does not exist in NetSuite.
- A real credit-note export, the Salesforce bulk screen, the project button and the live reversal had not been run when this was written.
- Customer auto-create, expense import, Workday skills: built, not demoed.

---

## 11. Rehearsal log (fill in Sunday)

| Step | Run 6 Dec | Sunday result |
|---|---|---|
| Health | 200 | |
| Invoice dry run (SIN000017, SIN000006) | real, see item 1 | |
| Invoice create SIN000017 | not run | |
| Invoice update SIN000006 with memo | not run | |
| Bulk screen dry run + live | not run | |
| Credit note dry run | real | |
| Credit note live SCR000000 | not run | |
| Revenue 2026-12 dry run | real | |
| Revenue 2026-12 live | not run | |
| Reversal dry run | real | |
| Reversal live | not run (fields missing) | |
| Payment dry run | real | |
| Payment partial/full/credit | not run | |
| Project sync dry run | real | |
| Project live PR-000097 | not run | |
| Salesforce project button | not run | |
| FX dry run | real | |


## 12. Writes done on 7 Dec (staging only)

- W1 done: SIN000006 `c2g__InvoiceDescription__c` = "Demo memo: SOC 2 readiness, Dec 2026" (undo: clear it).
- W3 done: SCR000000 `c2g__Invoice__c` = SIN000006 (undo: clear it).
- W4 done: deployed `NetSuite_Reversal_Journal__c` and `REVERSED` (deploy 0AfiW000000GLi2SAG) and added the field to `Mulesoft_Integration_PS` by a FieldPermissions insert (undo: delete that permission row, delete the field).
- W5: the three project fields already existed; nothing changed.
- W8 done: the three `Item_Mapping__mdt` product rows (ADD_ON BIA, BIA up to 5, TEST_ONLY NIST CSF) are `Active__c = false`; local files in `sf/coalfire` now carry the false value. Mule caches the rows 10 minutes, so wait or restart before the first live invoice.
- W2, W6, W7 **not done**: the local app on port 8081 was not running on 7 Dec, and these all need it.

## 13. Live rehearsal on CloudHub UAT, 7 Dec (real results)

Host `https://coalfire-certinia-netsuite-uat-g3bjn8.o2ufww.usa-e2.cloudhub.io` (the build from `main` after PR 8). Note: the 6 Dec deploy came from a stale clone and had no reversal code; the redeploy fixed it.

| Step | Result | Time |
|---|---|---|
| Project sync PR-000097 live | CREATED, NetSuite job **782989**, customer 4805 FOUND, sub 2 | 27 s |
| Invoice CREATE SIN000017 | CREATED, NetSuite **4805564**, ACKNOWLEDGED, net 4,000 + tax 412 = 4,412, totals match, item 1680, class 459, location 21 | 35 s |
| Invoice UPDATE SIN000006 | UPDATED, same NetSuite **4804564**, total 17,800 (tax 0), totals match, **memo = "Demo memo: SOC 2 readiness, Dec 2026"** (memo mapping works), lines items 1507 and 429 (the deactivated rows no longer force 429) | 28 s |
| Credit note SCR000000 | CREATED, credit memo **4805664**, 2,800 + tax 288.40 = 3,088.40, totals match | 32 s |
| Reversal RT-000030 | Posted journal **4805665 / 1814975**, 37,800, Dec 2026 period 316, memo "Reversal of RT-000030 (Discarded) / 2026-12"; RT-000030 now REVERSED, `NetSuite_Reversal_Journal__c` = "4805665 / 1814975" | 21 s |
| Revenue 2026-12, `maxJournals:1` | RT-000031 posted, journal **4805764 / 1814976**, 25,000 (dated 2026-12-31); RT-000007 and RT-000015/19 deferred (2 left to post live on Monday); 3 errors | 9 s |
| Payment on SIN000021 | NetSuite payment **100003912745** (id 4805765, external id `DEMO-PMT-SIN000021-1`) 10,000 applied to invoice 4804266; sync live: Open, outstanding 17,575, cash 10,000, last payment 2026-12-07 | quick |

Findings to know before Monday:
- The credit memo 4805664 has **no link to SIN000006** (no `createdFrom`, nothing applied) even though SCR000000 is linked to it in Certinia. Say "created as a credit memo"; do not claim it was applied to the invoice.
- SIN000006 is now 17,800 in NetSuite with tax 0; earlier it showed 18,048.50 (248.50 tax). Do not quote the old figure.
- Project sync created job 782989 for PR-000097, and the revenue run now sees RT-000033 with that project (`CRJ-202612-NA-782989-RT-000033`) but it still errors (company/mapping), so it stays in the "error isolation" example.
- Create takes 35 s on CloudHub, not 100 s.

Left for Monday (live, not yet run): the other two December journals (`maxJournals` 5 or no cap), the second payment of 17,575 on 4804266, the 5,000 credit memo on SIN000016, the live FX sync, the bulk screen and the project button in Salesforce.

### Reset (DONE 7 Dec, verified by dry runs; steps kept for the next rehearsal)

Rerun 2.a/CREATE: delete NetSuite invoice 4805564 (`DELETE .../record/v1/invoice/4805564`), clear `syncStatus__c`, the NetSuite id/number/total fields on SIN000017. Credit note: delete credit memo 4805664 and clear SCR000000 sync fields. Reversal: delete journal 4805665, set RT-000030 back to ACKNOWLEDGED and clear the reversal field. Revenue: delete journal 4805764 and set RT-000031 and its lines back to PENDING. Project: delete job 782989 and clear `NetSuite_Project_ID__c` on PR-000097. Payment: delete payment 4805765, then run a payment sync (`FULL`) so Certinia returns to 27,575 outstanding.

**Reset done 7 Dec.** Deleted in NetSuite: payment 4805765, credit memo 4805664, invoice 4805564, journals 4805665 and 4805764, job 782989; cleared the memo on 4804564. Certinia: SIN000017, SCR000000, their lines' `lineTaxAmount__c`, RT-000030 (back to ACKNOWLEDGED), RT-000031 (PENDING) and its line link, PR-000097 `NetSuite_Project_ID__c`; SIN000021 re-synced to Open, outstanding 27,575, cash 0. The SCR000000 to SIN000006 link and the description on SIN000006 were kept. Verified afterwards: revenue dry run 3 to post (69,378.79) and 3 errors, reversal dry run 37,800, SIN000017 dry run SKIPPED, PR-000097 dry run CREATED.
Not reset (could not or should not): the standard Certinia tax fields on SIN000017 (`c2g__TaxValue1__c` 412) and SCR000000 (288.40, document total now 3,088.40) were filled during the export and are not custom fields, so SIN000017 will show 4,412 in Certinia before the demo. The project status fields (`NetSuite_Sync_*`) are invisible to the API user used here, so they were not cleared.
