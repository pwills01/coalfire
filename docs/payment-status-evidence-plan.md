# CRTJ-2 payment status: evidence plan (sandbox + staging)

Drafted 2026-12-02. Staging read on 2026-12-02; nothing below has been run yet except where marked "already in staging".

Acceptance criteria (Jira CRTJ-2):
1. Cash applied in NetSuite, sync runs, Certinia shows updated outstanding amount, payment status and aging.
2. Partial then full payment: status moves unpaid to part paid to paid.
3. Credit note applied: invoice shows the credit and remaining balance and is not marked paid.
4. Matched invoice number: totals agree across systems.

## Invoices available in staging (linked to NetSuite)

| Invoice | NetSuite id | Total | State in staging now | Use |
|---|---|---|---|---|
| SIN000024 | 4803663 | 1.09 | Paid In Full, cash 1.09, last payment 2026-11-27, number 100003912744 | **Already evidence** for "paid" (criterion 1 and the end state of 2) |
| SIN000016 | 4803463 | 27,218.75 | Open, outstanding 27,218.75, cash 0, credits 0 | Baseline "unpaid" row; credit note scenario (3) |
| SIN000008 | 4802362 | 2,800.00 | Payment fields empty (never synced) | Partial then full payment (2) |
| SIN000006 | 4804564 | 18,048.50 | Payment fields empty | Spare |
| SIN000019 | 4803162 | 25,000.00 | Payment fields empty | Spare |
| SIN000021 | 4804266 | 27,575.00 | Payment fields empty | Spare |

All six are In Progress in Certinia (not posted), so the standard fields `c2g__PaymentStatus__c` ("Not Applicable") and `c2g__OutstandingValue__c` (0) never change. Evidence therefore comes from the custom `NetSuite_*` fields.

## Scenarios

Every scenario is: (a) create the NetSuite document (sandbox write, needs your OK), (b) Postman `POST /prc-payment-status/api/v1/syncs` with `{"dryRun": true, "invoiceNames": ["<name>"]}` and screenshot the plan, (c) the same with `"dryRun": false`, (d) screenshot the Certinia record (or the SOQL result) and the NetSuite invoice.

### A. Cash applied (criterion 1)
- Invoice: SIN000024 (already done). Capture: NetSuite invoice 4803663 showing payment 100003912744 applied; Certinia fields (Paid In Full, outstanding 0, cash 1.09, 2026-11-27); a `GET /syncs/{runId}` result if the run is still within 7 days.
- Optional fresh run on SIN000016: apply a payment to NetSuite invoice 4803463, then sync.

### B. Partial then full (criterion 2) on SIN000008
1. Baseline sync: status Open, outstanding 2,800.00, cash 0.
2. NetSuite: apply a customer payment of 1,000.00 to invoice 4802362. Sync: expect outstanding 1,800.00, cash 1,000.00, last payment date and number set. NetSuite status stays Open, so the status text does not change to "part paid" (see "Where a test is invalid", item 2).
3. NetSuite: apply a second payment of 1,800.00. Sync: expect outstanding 0, cash 2,800.00, status Paid In Full, last payment = the second payment.

### C. Credit note (criterion 3) on SIN000016
1. NetSuite: create a credit memo of 5,000.00 for the same customer and apply it to invoice 4803463 (no cash).
2. Sync: expect credits applied 5,000.00, cash 0, outstanding 22,218.75, status Open (not Paid In Full).
3. Evidence: Certinia fields plus the NetSuite invoice showing the applied credit memo.
Note: NetSuite counts a credit memo as a payment on the invoice, so a credit memo equal to the full total would show Paid In Full. That is NetSuite's rule, so use a partial credit for this test.

### D. Totals agree (criterion 4)
Compare for each invoice above: Certinia `c2g__InvoiceTotal__c` against the NetSuite total (the sync result shows `nsTotal` and `nsUnpaid`), and check cash + credits = total - outstanding. A `review` row means they do not agree. One SOQL against staging plus one dry run covers all six invoices (`invoiceNames` takes up to 200).

## Where a test is invalid or cannot be shown as written

1. **Aging (criterion 1):** not built. Aging is a Certinia formula owned by Coalfire (days past due); the integration only supplies the inputs (outstanding, due date). No aging value exists to show until Coalfire defines the formula. Evidence: the outstanding value and the invoice due date, with a note in the ticket.
2. **"Part paid" status (criterion 2):** NetSuite only has Open and Paid In Full, so the text field never says "Part paid". The partial state is shown by outstanding below total plus cash above 0 with status Open. Ask the Jira owner whether that satisfies the criterion, or whether a Certinia formula should derive "Part paid".
3. **Standard Certinia payment status and outstanding (criteria 1 and 3):** the standard fields are calculated, not writable, and stay "Not Applicable" and 0 on unposted invoices (SDD Option 2, custom fields instead). Posting an invoice in staging would not make them follow NetSuite either.
4. **Credit note "viewed on the invoice":** the credit is shown as `NetSuite_Credits_Applied__c`; Certinia Sales Credit Notes are not covered by this flow (they are not marked or applied from NetSuite).
5. **Scheduled runs:** the schedulers are stopped in dev and the scheduled run only reports while `ps.sync.scheduler.dryRun` is true. The evidence uses manual `POST /syncs`, which runs the same code. State this in the ticket.
6. **Dates:** payment dates are NetSuite transaction dates (date only), so two payments on one day tie on date and the highest internal id decides which is "last".

## What I need from you
- OK to write to the NetSuite sandbox: two payments on invoice 4802362 (1,000.00 and 1,800.00) and one credit memo of 5,000.00 applied to invoice 4803463. I have no NetSuite write path in this session except the Mule app, so these are likely done in the NetSuite UI by you or Coalfire finance; say if you want me to try through the app instead.
- The app running (local or CloudHub dev) and `X-APIM-ID`, with `ps.sync.scheduler.dryRun` irrelevant for `POST /syncs` (only an explicit `"dryRun": false` writes).
- Cleanup afterwards: these payments and the credit memo remain in the sandbox; tell Coalfire so they are not mistaken for real data.
