# CRTN-69 GBP sales invoice: evidence plan (staging + NetSuite sandbox)

Drafted 2026-12-02 from read-only queries on `coalfire-staging`. Nothing below has been run.

## What staging holds today
- **No GBP data:** 0 invoices and 0 projects with a non-USD currency. Billing events were not checked (object name to confirm). A UK project, its milestone and a UK account must be created first.
- **Currency setup:** Systems Limited (UK company) has GBP as its home currency and USD as its dual currency. Inc and Controls have USD only (no GBP or EUR accounting currency), so a GBP invoice can only be raised from the Systems Limited company.
- **Rates:** `c2g__codaExchangeRate__c` already holds daily USD rates (for example 1.301795 on 2026-12-02, 1.308104 on 2026-12-01), loaded by the FX sync. Convention: USD per 1 GBP.
- **Existing invoices:** all USD, `c2g__InvoiceRate__c` null (not posted, and USD is home for those companies).
- **NetSuite:** GBP currency id 2; GBP forms exist (Controls GBP form 149, Systems Limited 103). Earlier test CERTTEST0006 (invoice 4802863) proved a GBP invoice for customer 308966 saves.
- **What we send:** `exchangeRate` = Certinia `c2g__InvoiceRate__c`; `currency` = GBP id 2. Nothing else about rates is sent.

## Steps and the evidence for each (Systems Limited, GBP)
1. **Billing Event Generation** (Certinia UI): choose milestones on a UK project whose currency is GBP. Evidence: screenshot of the billing event (currency GBP, amounts).
2. **Release the billing event, create the Sales Invoice** (button). Evidence: invoice currency GBP and the rate fields (Invoice Rate, Dual rate, Dual currency USD) on the invoice. Keep the billing event In Progress.
3. **Export** (Postman): dry run, then real. `POST /prc-invoice-to-ledger/api/v1/invoice-exports` with `{"invoiceIds": ["<invoice id>"], "dryRun": true}`, then `false`. Evidence: the dry-run response (check `exchangeRate`, currency GBP) and NetSuite invoice currency, exchange rate, subsidiary, form and amounts.
4. **Post in NetSuite**: approve the invoice so it posts to the GL. Evidence: GL impact showing GBP amounts at the invoice rate.
5. **Sync back** (the export's write-back): Certinia shows NetSuite id, number, total, `Certinia vs NetSuite Total` ticked.
6. **Complete**: see item 2 below.

## Where a test is invalid or weak
1. **The rate comparison is trivial for Systems Limited.** Invoice currency GBP equals the company home currency GBP, and the NetSuite subsidiary base is GBP, so both sides show rate 1. The meaningful rate is the USD dual rate, which we do not send (NetSuite derives it from its own `currencyrate`, which the FX sync copies from). A nontrivial comparison needs a GBP invoice for a USD-base company (Controls), which would need a GBP accounting currency record, GBP rates and a GBP-capable customer in Certinia. Decide with Coalfire which rate the criterion means.
2. **"Mark the Sales Invoice as Complete":** Certinia invoice status is set by Certinia's own posting; the integration cannot write it. The write-back sets the NetSuite fields and Sync Status (ACKNOWLEDGED). Treat Complete as a manual Certinia post, or drop it from the evidence.
3. **Rate source differs:** Certinia takes the invoice rate from its rate table for the invoice date; NetSuite takes its own `currencyrate` for the transaction date unless we send `exchangeRate`. They match only if the FX sync has run for that date. Run the FX sync (dry run first) before the test.
4. **Unposted rate:** `c2g__InvoiceRate__c` may be null until the invoice is posted or the rate is resolved; if null, NetSuite uses its own rate and the comparison is not like for like.

## Needed from you
- Systems Limited UK account, GBP project and milestone (or tell me which exist; I can search by name).
- Confirmation which rate the criterion means (item 1) and whether Controls GBP is in scope.
- The Mule app running and `X-APIM-ID`; approval before the real export (writes a NetSuite invoice and the Certinia write-back).
