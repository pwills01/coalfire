# Emburse to Certinia expense import (CRTN-234/245)

Imports Emburse expense lines into Certinia as Expenses and Expense Reports (project actuals and billing). It replaces the
OpenAir feed. Inside this app: `prc-expense-import.xml` (process), `sys-emburse.xml` (Emburse reads), the generic
upsert and query sub-flows in `sys-certinia.xml`, and the rules in `modules/Expense*.dwl`, `CertiniaLookup.dwl`,
`CertiniaWrite.dwl`. No extra listener or scheduler (see the flow budget in the README).

**Status.** Built and tested in dev and Certinia staging. Production go-live waits for client confirmations
(milestone coding, go-live cutoff date, report reopen permissions). `import.dryRun` defaults to `true`.

## How a run starts
- `POST /prc-expense-import/api/v1/expense-imports` (202 + `Location`), poll `GET .../expense-imports/{runId}`. Contract:
  `src/main/resources/api/prc-expense-import.oas.yaml`. One run at a time (409 otherwise).
- Scheduled and manual runs come from Salesforce: `EmburseImportScheduler` (10:00 AM Eastern) and the console LWC
  (Run now, Dry run, Import by Report Id). Source: `salesforce/force-app/main/default`; set-up: `salesforce/NAMED-CREDENTIAL-SETUP.md`.
- There is no `sys-emburse` HTTP route (removed to save licensed flows): the Emburse calls are sub-flows in `sys-emburse.xml`, called in-process with `flow-ref`.

## What it does
1. Reads Emburse reports day by day by submit date, `import.lookbackDays` (90) back, then the lines of each report. No watermark.
2. Keeps lines whose status is in `emburse.importLineStatuses` (Approved, Exported, Paid, Partially Paid; the Salesforce
   setting sent with the run overrides it). Unknown rules hold the line with a reason code, never a guess.
3. Resolves Resource (`Contact.Employee_ID__c`), Project (`pse__Proj__c.Legacy_Project_Id__c`, Emburse `allocations[].number`)
   and the Assignment; with `import.ownerFromResource` the Expense and Report are owned by the Resource's Salesforce user.
4. Upserts one Certinia report per Emburse report and project (`Emburse_Report_ID__c`; Certinia allows one Project per
   Expense Report, so a report with several projects is split, the extra projects keyed `<report id>-<project key>`) and the
   Expenses on `Emburse_Line_ID__c` (`<lineItemId>-<emburse.lineKeyField>`). The report `Name` is
   `<report number>-<report name>-<project key>`, for example `PR2222-Chicago Kinetic Workshop-91924` (80 characters at most).
   Replays create no duplicates. Recipe `import.recipe=REOPEN_ADD_REAPPROVE`.
   Personal and zero-amount expenses are excluded (`import.excludePersonal`, `import.excludeZeroAmount`).
5. Amount and currency follow `import.currencyMode`. Mule does no FX math.

Every line ends as `CREATED`, `UPDATED`, `SKIPPED_DUPLICATE`, `EXCLUDED`, `REJECTED` or `FAILED`; received = the sum of
these. Reject reasons include `TYPE_UNMAPPED`, `RESOURCE_NOT_FOUND`, `PROJECT_NOT_FOUND`, `SALESFORCE_USER_NOT_FOUND`,
`ASSIGNMENT_REQUIRED_NOT_FOUND`, `CURRENCY_UNSUPPORTED`. The run report keeps the reason per line.

## Safety
- Certinia writes need `import.dryRun=false` and a token URL matching `certinia_guard.allowedWriteHostPattern` (sandbox only).
- Emburse calls are GET only. Secrets (`emburse.apiKey`, `emburse.customerCode`) are `![ciphertext]` (Secure Properties,
  runtime key `secure.key`); never commit plaintext.
- Config: `emburse.*`, `import.*`, `report.*`, `coding.*`, `certinia_expense.*`, `certinia_guard.*` in `<env>.config.yaml`.
- Tests: `src/test/munit/{expense-modules,prc-expense-import,certinia-expense,sys-emburse}-test-suite.xml`.

## Salesforce side
Objects `Emburse_Import_Run__c` (audit log) and `Emburse_Import_Setting__mdt`, Apex (scheduler, callout, poller, service,
daily purge), LWC console, permission sets, quick action on the Expense Report. Items that must not be deployed as a whole
(profile, managed permission sets, by-hand manifests) are in `salesforce/manual-deploy/` with a README.
