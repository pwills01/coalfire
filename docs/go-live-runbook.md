# Production go-live runbook (draft)

Started 2026-11-19. This collects what has to exist or be done in production that today exists only in the
staging Certinia org or the NetSuite sandbox. Items marked **confirm** were taken from the app's code or
earlier test notes and still need checking against the real production org. Add to this file as discoveries
are made; do not treat it as complete.

## 1. Certinia / Salesforce production org

Nothing below exists in production yet. Create or deploy it first, and read each field back with a describe call
before the first dry run.

- **Source of truth for deployment.** `salesforce/force-app/main/default` holds only part of the staging metadata
  (the `Item_Mapping__mdt` type and rows, and some payment and revenue journal fields). Fields created by hand in
  staging, such as `syncStatus__c` on the invoice, still have to be retrieved into this folder so the whole set can
  be deployed in one step (**confirm** what is missing with a retrieve from `coalfire-staging`).
- **Fields the app reads or writes** (names from the code and config; **confirm** the object for each):
  - Sales invoice (`c2g__codaInvoice__c`): `syncStatus__c`, `lastSyncTime__c`, `lastError__c`, `avalaraTaxTotal__c`,
    `NetSuite_Sales_Invoice_ID__c`, `NetSuite_Sales_Invoice_Number__c`, `NetSuite_Invoice_Total__c`,
    `Certinia_vs_NetSuite_Sales_Invoice_Total__c` (formula), `Certinia_Sales_Invoice_Approved__c`,
    `Purchase_Order_Number__c`, `Service_Order_Number__c`.
  - Sales credit note (`c2g__codaCreditNote__c`): `NetSuite_Credit_Note_ID__c`, `NetSuite_Credit_Note_Number__c`,
    `NetSuite_Credit_Note_Total__c`, `Certinia_Sales_Credit_Note_Approved__c`, plus the sync fields above.
  - Invoice and credit note lines: `lineTaxAmount__c`.
  - Payment status (design in progress): `NetSuite_Cash_Paid__c`, `NetSuite_Credits_Applied__c`,
    `NetSuite_Last_Payment_Date__c`, `NetSuite_Last_Payment_Number__c`, `NetSuite_Sales_Invoice_Outstanding__c`,
    `NetSuite_Sales_Invoice_Payment_Status__c`.
  - Revenue recognition (design in progress): `syncStatus__c`, `lastSyncTime__c`, `lastError__c` on
    `ffrr__RevenueRecognitionTransaction__c`, `NetSuite_Journal_Link__c` on the transaction line.
  - Product: `Offering_Component__c` on Product2 (the item lookup reads it through the invoice line product).
  - Custom metadata type `Item_Mapping__mdt` and its production rows. Never deploy the `TEST_ONLY_*` row.
- **Connected App** for the Mule app (OAuth client credentials) in the production org, with a run-as user that can
  read the invoice objects, write the fields above, and read `Item_Mapping__mdt`.
- **Company map.** Add the production Certinia company ids to `src/main/resources/mappings/company-subsidiary.json`.
  NetSuite subsidiary ids are confirmed the same as the sandbox: Inc 2, Controls 3, Systems Limited 6,
  Argentina 24. Ask whether Certinia has companies for Coalfire Support Services (25) and Veris Group (9).
- **Page layouts.** Add the new fields to the Lightning page layouts users work from.

## 2. NetSuite production

- **Integration record, M2M certificate and a dedicated role** for the app (REST Web Services plus the record
  permissions). Do not reuse a person's login. Note the certificate expiry date and set a rotation reminder.
- **Custom fields that do not exist in production** (confirmed by query, 2026-11-19):
  - `custcol_certinia_line_id`: create it (line level, free text). Needed to trace each line back to Certinia.
  - `custcol_spp_po` and `custcol_ava_item`: the app used to send both. They are now named by
    `netsuite.field.linePurchaseOrder` and `lineAvalaraItem` (blank = not sent). Leave both blank in
    `prod.config.yaml` unless the columns are created. Avalara in production probably does not need the item field.
    `custcol_ava_udf1` (exclude from tax) does exist in production.
- **Service order field.** `custbody_cfs_sosrvordernum` does not exist in production (SuiteQL: "Unknown identifier",
  2026-11-19). The production field is `custbodycustbody_inv_sonum`: 357 of 761 recent invoices have a value, mostly
  6-digit numbers such as `040558`, a few with a suffix (`019560 - CO`). Now configurable as `netsuite.field.serviceOrder`
  (sandbox also lacks the old id, so dev and uat now use `custbodycustbody_inv_sonum` too); set it the same in `prod.config.yaml`. **Confirm** that Certinia's
  `Service_Order_Number__c` uses the same numbering, and check the field's type and length in production.
- **Invoice form by subsidiary** (2026 usage): Inc 150; Controls 132, or 149 for GBP; Systems Limited 103;
  Argentina 103. Credit memos 128. Implemented 2026-11-19 in `mappings/subsidiary-form.json`; switched on with
  `netsuite.formBySubsidiary.enabled: "true"` (off in dev and uat, so the sandbox still uses 150). Set it to true
  in `prod.config.yaml`. **Confirm** the UK and Argentina forms with finance; volumes are tiny. Retest the Controls
  forms (132, 149) in the sandbox before go-live; the app has never used them.
- **Controls required header fields** (found in the sandbox retest, 2026-11-19): form 132 rejects an invoice without
  End User and Order Type. `mappings/subsidiary-header.json` now sends `custbody_end_user` = the customer itself
  (7,506 of 7,508 production invoices) and `custbody_order_type` = 1 "Contract - New" (7,506; 2 = Renewal and 3 = Upsell
  are used once each) for subsidiary 3. Open: whether order type should come from Certinia (new vs renewal), and
  `custbody_end_user_email_address` (an invoices mailbox such as invoicesmb@coalfire.com, not required) is not sent.
- **Class and project on every invoice and credit note line.** Production lines all carry a NetSuite class (a 5-level
  path under "Commercial Services"); the app now sends it from the Practice. The class tree mirrors the Certinia PSA
  Practice hierarchy: 125 of 126 staging practices match an active NetSuite class by full path, and 44 of the 45 classes
  used on November 2026 lines are reachable that way (`practice-to-class-proposal.csv` in the user data folder). Class
  varies by line inside one invoice (75 of 340 invoices), so it is read per line:
  invoice line -> `ffpsai__BillingEventItem__c` -> `pse__Billing_Event_Item__c.pse__Project__c` -> `pse__Proj__c.pse__Practice__c`
  -> the class id field on `pse__Practice__c`. A credit note line uses the same path, else the invoice line it credits
  (`ffpsai__SalesInvoiceLineItem__c`). The invoice line's own `Project__c` is only the project name (a formula), and
  Dimension 1 to 4 are not used.
  - **Certinia team must create and load:** (1) a text field on `pse__Practice__c` for the NetSuite class internal id
    (`NetSuite_Class_ID__c`, Text 18, created in staging 2026-11-25; the name is set in `certinia.field.practiceClassId`, blank = not queried);
    (2) the values, from `practice-to-class-proposal.csv` (125 rows; ThreadFix maps to inactive class 305, and the
    Controls class 7 has no practice); (3) `pse__Practice__c` set on every Project that is billed (staging: 9 of 50
    projects); (4) `NetSuite_Project_ID__c` on every billed Project (staging: 8 of 50).
  - **Gaps never block the export.** A line with no project, no Practice or no class id is sent without a class, and the
    run result lists it under `warnings` (`PROJECT_MISSING`, `CLASS_MISSING`, `NS_PROJECT_MISSING`), also on a dry run.
    If NetSuite later requires a class on every line, add a reject code then (decision for finance).
  - **Project in NetSuite.** The NetSuite project is the header Project (`job`, one per invoice). `netsuite.project.header`
    (default false) sends it when all lines share one Certinia project (blank when the lines span several projects, which is the
    combined-invoice rule from the 7 Dec 2026 review call; the Certinia header `Project__c` is used when no line has a project);
    NetSuite rejects a job that does not belong to the invoice customer, so test it on a sandbox invoice first. Turned on in
    `uat.config.yaml` on 8 Dec 2026: SIN000024 re-exported with header job 782889 (Test Bill Estimate001) and NetSuite accepted it
    (UPDATED, totals match). Not yet exercised on a real multi-project invoice. A per-line project needs a custom column named
    in `netsuite.field.lineProject` (blank = not sent; the column is unconfirmed).
  - **Purchase order.** Certinia holds the customer PO only on the invoice (`Purchase_Order_Number__c`, sent as `otherRefNum`).
    There is no PO field on the Project, billing event item or line. `netsuite.po.lineFallbackToHeader` (default false)
    copies the invoice PO onto each line's `netsuite.field.linePurchaseOrder` column, which must exist in the account (it
    does not exist in production). A per-project PO needs a new Project field named in `certinia.field.projectPurchaseOrder`.
- **Customer link.** Production customers are matched by `custentity_oa_sfa_id` (the Salesforce Account Id). Of the
  1,152 customers invoiced since January 2026, only 409 hold a usable (15 or 18 character) id; 743 do not: 514 Inc,
  228 Controls (all of them, as separate "(CC)" records) and 1 Systems Limited. Backfill those 743 before go-live
  and rely on the rejected-document report for the long tail of customers not invoiced this year. Ten stored values
  are 15 or 18 characters but do not start with 001 (not Account ids); the lookup can never match them.
  A backfill (and a rule for which customer record to use per subsidiary) is required before go-live. See the
  open questions below.
- **Items are subsidiary-scoped.** Sandbox active items: 341 sold to Topco (15) with children included, 272 to Inc (2) only,
  16 to subsidiary 9 with children, 8 to Inc with children, 1 to Controls and Systems Limited ("3, 6": item 82
  "Coalfire Controls", which all Controls invoices use) and 1 to Parent (1). The app now rejects an invoice whose
  resolved item is not available to its subsidiary (`ITEM_SUBSIDIARY_MISMATCH`, 422; reads the item list and subsidiary
  tree, cached 60 minutes). Decide how Controls products reach item 82 (Item_Mapping__mdt rows) before go-live.
- **Items.** 702 active items, 333 with an external id. Rerun the item coverage analysis against production
  Certinia products, and seed the production `Item_Mapping__mdt` rows.
- **Invoice numbers.** Production numbers are MONYY plus a sequence, plus the `CC26…` and `RAMPCon26…` series.
  Decide whether statements show Certinia numbers (`SIN…`) or the old format.
- **Large invoices.** 2026 maximum is 223 lines. A one-line create took up to 104 seconds in the sandbox. Time a
  25, 100 and 225 line create in the sandbox before go-live; the app timeout is 180 seconds.

## 3. Mule app

- `prod.config.yaml` (not written yet): hosts, client ids, certificate id, all secrets as `![ciphertext]`,
  encrypted with `--use-random-iv`. Different `secure.key` per environment, set masked in Runtime Manager.
- `gateway.sysRoutes.enabled=false` in UAT and production.
- Flow budget: 3 flows with an event source per deployment today (gateway listener, FX scheduler, payment status scheduler).
- Deploy through Runtime Manager (Maven publish to Exchange is blocked; see `docs/cloudhub-uat-deployment-plan.md`).

## 4. Validation, in order

1. Health check, then a dry run for one production invoice (reads only).
2. One real export for one low-risk invoice, read back in NetSuite and Certinia (tax, totals, line ids).
3. A credit note, then a payment status read, then the FX sync dry run.
4. Only then enable the sweep / scheduler.

## Open questions

- Why are 741 billed customers missing the Salesforce Account Id, and does Salesforce hold a NetSuite customer id
  on the Account that could be used instead? Findings so far (production queries, 2026-11-19): 514 of the 741 are
  Inc (subsidiary 2) customers, 228 are Controls (subsidiary 3), and 227 carry the "(CC)" suffix. So the Controls
  customers are separate records that almost all lack the id. Only 8 Account Id values are shared by two or more
  customers, and two of them are junk ("123" on 5 customers, "TBD Federal" on 11).
- Customer lookup rules (implemented 2026-11-19 in `sys-netsuite-get-customer-subflow`, sandbox retest pending; the 24 to 26 character values are placeholders and are ignored): match on the first 15 characters of the Account Id (some stored
  ids are 15-character, Certinia returns 18), pick the customer whose subsidiary equals the invoice subsidiary, and
  ignore values that are not Salesforce ids. Confirm the 15/18-character split first.
- Placeholder values in `custentity_oa_sfa_id` (production, 2026-11-19): 150 customers hold "Salesforce Customer ID <n>"
  (n = 1 to 150, low internal ids, looks like an old import), plus "TBD Coalfire Federal", a 20-digit number on
  "Veris Projects_", "TBD Federal" (11), "123" (5) and a few other short strings. About 180 customers in all. Clear
  them in the backfill. They are counted in the 411 "billed customers that have the id", so the real matched figure
  may be lower; check how many billed customers hold a 15 or 18 character value that starts with 001.
- Match result (staging Accounts as of 2026-09-01, `tools/match-ns-customers.py`, 2026-11-19): of the 743 customers, 674
  high confidence (exact name), 23 medium (domain or phone), 26 low (22 ambiguous because Salesforce holds duplicate
  Accounts, 4 fuzzy) and 20 none (4 created after the snapshot, 1 internal, about 9 with an obvious but differently
  named Account, about 6 not found). Proposals are in `ns-customer-proposals-743.csv` (user data folder). Rerun
  against production Accounts before loading anything.
- Backfill plan: export production Accounts, match to NetSuite customers by name (strip the "(CC)" suffix for
  Controls), produce a reviewed CSV, load `custentity_oa_sfa_id` into NetSuite. Needs production Certinia access.
