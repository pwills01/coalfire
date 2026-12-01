# Payment status: NetSuite to Certinia (design, built)

Built 18 Nov 2026, compiled only (not run). Differences from the first draft of this design: no `NetSuite_Payment_Checked_At__c` field (the recheck window uses the invoice's `LastModifiedDate`, which only changes when this flow writes); the applied documents are read with a separate `transaction` query instead of a join; a row whose applied amounts (cash + credits + other) do not equal NetSuite total minus unpaid gets the action `review` and is not written; both schedulers start `stopped` in dev and uat; a deleted payment resets cash paid but leaves the last payment date and number as they were. Spec: `prc-payment-status.oas.yaml` 1.0.0.

Returns the NetSuite payment state of each exported invoice to summary fields on the Certinia Sales Invoice (SDD "Option 2"). Cash, credit notes and journals are not recreated in Certinia. Contract to add: `src/main/resources/api/prc-payment-status.oas.yaml` (1.0.0). Code to add: `src/main/mule/prc-payment-status.xml`, `src/main/resources/dwl/ps-*.dwl`, properties `ps.*` in `dev|uat.config.yaml`. Nothing is built yet.

Sources: SDD v0.14, process flows v1.2 section 3, mapping workbook v0.3 (P-01 to P-13), workshop 10, and read-only queries on the sandbox and `coalfire-staging` on 18 Nov 2026.

## What discovery found

- NetSuite is the book of record for AR and cash. Only invoice statuses A (Open, 1,441 in the sandbox) and B (Paid In Full) are in use.
- A credit memo counts as a payment in NetSuite. Invoice AUG260578 is Paid In Full with 9,526.57 applied, all of it a credit memo and no cash. So `amountPaid` must not be used as cash.
- SuiteQL `nextTransactionLineLink` links an invoice (`previousdoc`) to its payment, credit memo or deposit application (`nextdoc`, `nexttype` CustPymt, CustCred, DepAppl) with `foreignamount` and `linktype = 'Payment'`. The credit memo above also has `SaleRet` rows with no amount: only rows with an amount count.
- Applying a payment does not change the invoice's last-modified date, and SuiteQL dates are date-only strings (M/D/YYYY). A watermark on modified dates is therefore unreliable, and a deleted payment leaves no new row.
- Certinia `c2g__PaymentStatus__c` and `c2g__OutstandingValue__c` are calculated and not writable, and they only fill after an invoice is posted. All staging invoices are In Progress (payment status "Not Applicable"). Only SIN000008 is linked to NetSuite (invoice 4802362, Open, 2,800 unpaid): it is the natural test record.
- Target fields on `c2g__codaInvoice__c`: `NetSuite_Sales_Invoice_Payment_Status__c` (text) and `NetSuite_Sales_Invoice_Outstanding__c` exist; `NetSuite_Cash_Paid__c`, `NetSuite_Credits_Applied__c`, `NetSuite_Last_Payment_Date__c`, `NetSuite_Last_Payment_Number__c` were created on 18 Nov. All are createable and updateable.

## Decisions (accepted by the user)

| Question | Answer |
|---|---|
| Book of record | NetSuite. Certinia cash matching stays unused; the integration writes only the custom summary fields |
| Schedule | Hourly, a configurable cron with an overlap window |
| Which payment | The last cash payment's date and number; cash paid and credits applied are totals |
| Aging, Credited label, revenue-release | Certinia formulas owned by Coalfire (aging as days past due); the integration returns the inputs only |

## Flow

One scheduler flow `prc-payment-status-scheduler-flow`: cron `ps.sync.cron` (default `0 0 * * * ?`, hourly) in `ps.sync.timeZone`, `initialState` from `ps.sync.scheduler.initialState` (`stopped` in dev, `started` in uat), `ps.sync.scheduler.dryRun` (`true` until the user approves live writes). It calls `prc-payment-status-sync-subflow`, as does `POST /syncs`, so manual and scheduled runs are identical.

Change detection is state-based, driven from Certinia, not a modified-date sweep. It covers the SDD's reconciliation sweep (P-12) in the same mechanism, and it copes with date-only SuiteQL dates and deleted payments.

1. Candidates from Certinia: `c2g__codaInvoice__c` with `NetSuite_Sales_Invoice_ID__c` not null and either `NetSuite_Sales_Invoice_Payment_Status__c` not `B`/`Paid In Full`, or checked within `ps.sync.recheckDays` (7) of last change. Mode `FULL` (a weekly manual or scheduled run) takes every exported invoice.
2. Read NetSuite in chunks of `ps.sync.chunkSize` (200 ids): invoice `status`, `foreigntotal`, `foreignamountunpaid`; then the link rows for those invoices joined to the applied transaction (`tranid`, `trandate`, `nexttype`, amount).
3. Plan in DataWeave (`ps-plan.dwl`): cash paid = sum of link amounts with types in `ps.ns.cashTypes` (`CustPymt,DepAppl`); credits applied = types in `ps.ns.creditTypes` (`CustCred`); anything else (for example a journal application) is reported as `otherApplied` and in neither. Last payment = the cash row with the latest `trandate` (ties: highest id). Amounts are in the document currency (`foreign*`), rounded to 2 places. Dates are converted to ISO.
4. Classify each invoice as `update` (any target field differs), `unchanged`, or `error`. Only `update` rows are written.
5. Unless `dryRun`: `salesforce:update` by Id in batches of 200. Written fields: status, outstanding, cash paid, credits applied, last payment date and number.
6. Store the result in `Run_State_Store` as `ps-<runId>` (7 days) and return it. No watermark is needed. The run is idempotent because it writes only differences.

Names (objects, fields, link types, chunk size) are `ps.*` properties or DataWeave, not hard-coded.

## Routes (new spec `prc-payment-status.oas.yaml`, mounted in `api-gateway.xml` through a new router `prc-payment-status-config`, resource flows in `api-resources.xml`)

- `POST /prc-payment-status/api/v1/syncs` body `{ "dryRun": true, "mode": "DELTA|FULL", "invoiceNames": ["SIN000008"] }` (dry run is the default; `invoiceNames` limits the run to named invoices for testing). Synchronous, returns 200 with the result (the candidate set is small); a `FULL` run with more than `ps.sync.maxInvoices` candidates is rejected with 422 `TOO_MANY_CANDIDATES` and must be narrowed.
- `GET /prc-payment-status/api/v1/syncs/{runId}` returns a stored result (404 after 7 days).
- Both need `X-APIM-ID`, like the others.

Result shape (same style as the FX result): `runId`, `trigger`, `dryRun`, `mode`, `summary` (`candidates`, `update`, `unchanged`, `errors`, `otherApplied`), `invoices[]` (`name`, `id`, `nsId`, `before`, `after`, `action`), `written` (`updated`, `errors[]` with id, code, message).

## Idempotency and failure handling

- Replays, overlapping scheduled and manual runs, and retried batches are harmless: the planner compares NetSuite to the current Certinia values and writes differences only.
- Per-row Salesforce failures go to `written.errors` and are logged at WARN; the other rows are still written and the failed rows are candidates again next run. An invoice missing in NetSuite is an `error` row (`NETSUITE_NOT_FOUND`), not a failure of the run.
- Error codes use the existing `ErrorMap.dwl` (`NETSUITE_UNAVAILABLE` 503 retryable, `NETSUITE_AUTH_FAILED`, `NETSUITE_REJECTED`, `CERTINIA_UNAVAILABLE`). New: `TOO_MANY_CANDIDATES` 422 (and a `NETSUITE_NOT_FOUND` row code). The scheduler flow logs the error body at ERROR (category `com.coalfire.ps`) and waits for the next tick.
- One INFO line per run: runId, trigger, counts.

## Flow count

Adds **1** flow with an event source (`prc-payment-status-scheduler-flow`); the two routes are APIkit resource flows and the rest are sub-flows (free). Per deployment: listener + FX scheduler + this = **3** of the 50 (9 if dev, uat and prod are all deployed). A `stopped` scheduler may still count.

## What must exist before it can run

Certinia (staging has the first five already):
- the six summary fields above, writable by the integration user (check field-level security);
- Certinia formulas for days outstanding, Credited label and revenue-release flag (Coalfire's rules, not created, do not block the integration);
- a posted staging invoice to test against. All staging invoices are In Progress, so first confirm that custom fields can still be updated on a posted invoice (the SDD says a posted invoice cannot be changed; this is expected to apply to standard fields only, to be seen on the first test).

NetSuite: nothing new. For a live test, one payment applied to invoice 4802362 (SIN000008) by Coalfire finance or Accordion in the sandbox, which is a write to NetSuite and needs the user's approval first.

## Open and not verified offline

- DataWeave and connectors have not been run offline; the Postman dry run is the first real execution.
- `foreignamount` sign and the `DepAppl` treatment on real data (payment link rows were positive in the samples read).
- Whether a posted Certinia invoice accepts updates to the custom fields.
- Partial payment and several payments on one invoice are covered by the planner but untested until a second payment is applied in the sandbox.
- Credit notes (Certinia Sales Credit Note) are not covered by this flow.
- SDD open items that stay with Coalfire: aging definition, "payment number" meaning (assumed the payment `tranid`), credited-not-paid mechanism, void and rebill.
