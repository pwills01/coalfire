# FX rate sync: NetSuite to Certinia (design)

Copies currency exchange rates from NetSuite (Xignite loads them) into Certinia so GBP and EUR invoices use the same rates. Contract: `src/main/resources/api/prc-fx-rates.oas.yaml` (1.0.0). Code: `src/main/mule/prc-fx-rates.xml`, `src/main/resources/dwl/fx-*.dwl`, properties `fx.*` in `dev|uat.config.yaml`.

## What discovery found (sandbox and staging, 17 Nov 2026)

- NetSuite SuiteQL table `currencyrate`: `id`, `basecurrency`, `transactioncurrency`, `effectivedate`, `exchangerate`, `rateprovider` (XGNITE), `lastmodifieddate`. About 196,300 rows. One row per base, transaction currency and day, for every currency against three bases (USD 1, GBP 2, ARS 12). About 48 rows per pair since 1 October, so daily. Ids confirmed: USD 1, GBP 2, EUR 4.
- `exchangerate` = base units per 1 transaction unit (base USD, transaction GBP: 1.3188).
- New rows are detected by `id` (increasing). `lastmodifieddate` has no time of day and rows are never edited after load, so it is no use as a watermark. Old rows contain a few duplicate (base, transaction, date) pairs.
- Certinia `c2g__codaExchangeRate__c` is a master-detail child of `c2g__codaAccountingCurrency__c`, which belongs to one company. So rates are per company. Fields: `c2g__Rate__c`, `c2g__StartDate__c`, `c2g__ExternalId__c` (unique, 32 characters), `c2g__OwnerCompany__c`. There is no rate type field. Staging has 0 rate rows.
- Staging accounting currencies: Systems Inc USD (home), Controls USD (home), Systems Limited GBP (home) and USD, Argentina none. No company has EUR.

## Decisions (from the business questions)

| Question | Answer |
|---|---|
| Pairs | USD, GBP, EUR, with bases USD and GBP (the Certinia home currencies) |
| Companies | all four; a company is a target only through its Accounting Currency records |
| Book of record | NetSuite wins: a changed rate for a loaded date overwrites Certinia (upsert), reported as an update |
| Direction | invert (Certinia = foreign units per 1 home unit), 6 decimal places |

Consequence worth knowing: with today's staging setup only one target exists (Systems Limited: base GBP, USD). Inc and Controls have only a home currency, and EUR needs an Accounting Currency record per company (see `missingAccountingCurrencies` in every result). Create those in Certinia and the next run picks them up with no code change.

## Flow

One scheduler flow `prc-fx-rates-scheduler-flow`: cron `fx.sync.cron` (default `0 0 6 * * ?`, daily 06:00) in `fx.sync.timeZone` (UTC), `initialState` from `fx.sync.scheduler.initialState` (`stopped` in dev, `started` in uat), and `fx.sync.scheduler.dryRun` (`true` in both until the user approves live writes). It calls `prc-fx-rates-sync-subflow`, as does `POST /syncs`, so manual and scheduled runs are identical.

1. Query the company accounting currencies from Certinia. Targets: each non-home currency whose company home currency is allowed, with NetSuite pair (base = home currency id, transaction = currency id). Allowed ids come from `fx.netsuite.currencies` (`1=USD,2=GBP,4=EUR`).
2. Watermark: `os:retrieve lastRateId` from `FX_Watermark_Store` (persistent, no TTL), with `try` and `OS:KEY_NOT_FOUND` giving null. Query `currencyrate` with `id > watermark`, bases and transactions limited to the targets, `ORDER BY id`, limit `fx.sync.maxRows` (1000). No watermark: `effectivedate >=` today minus `fx.sync.initialLookbackDays` (7). A full page logs a WARN and the remainder is taken next run, in id order, so nothing is skipped.
3. Query the existing Certinia rates whose external id starts with `NS-` from the oldest date read.
4. Plan in DataWeave (`fx-plan.dwl`): invert, round, build `c2g__ExternalId__c` = `NS-<accounting currency id>-<yyyymmdd>` (30 characters), collapse duplicates (highest NetSuite id wins), classify create, update or unchanged.
5. Unless `dryRun`: `salesforce:upsert` on `c2g__ExternalId__c`, in batches of 200 (`foreach batchSize`). Only create and update rows are sent. Unchanged rows are never written.
6. Move the watermark to the highest id read, only when the run was real, had no `sinceId` or `sinceDate` override, and no row failed.
7. Store the result in `Run_State_Store` as `fx-<runId>` (7 days) and return it.

All names (objects, fields, query shape, prefix, scale) are `fx.*` properties or DataWeave, not hard-coded in the flow.

## Idempotency and failure handling

- The external id makes a replay, an overlapping scheduled and manual run, and a retried batch harmless.
- Partial failure: Salesforce reports per row. Failed rows are listed in `written.errors` (external id, code, message) and logged at WARN; the other rows in the batch are still written. The watermark stays put, so the failed rows are retried next run. A rate that is zero or negative in NetSuite goes to `rejected` and is never sent.
- Errors use the existing error shape (`modules/ErrorMap.dwl`): NetSuite failures map to `NETSUITE_REJECTED` (422), `NETSUITE_UNAVAILABLE` (503, retryable) and `NETSUITE_AUTH_FAILED`; Certinia connection failures to `CERTINIA_UNAVAILABLE`. No new ErrorMap entries were needed. The scheduler flow logs the error body at ERROR (category `com.coalfire.fx`) and waits for the next tick.
- Logging: one INFO line per run with the summary and write counts, `runId` and trigger; a WARN for failed rows or a full page.

## Manual trigger and dry run

`POST /prc-fx-rates/api/v1/syncs` with `{ "dryRun": true, "sinceDate": "2026-11-10" }` (dry run is the default; `sinceId` and `sinceDate` override the watermark for that run and leave it alone). `GET /prc-fx-rates/api/v1/syncs/{runId}` returns a stored result (404 after 7 days). Both need `X-APIM-ID`. They are routed by `api-gateway.xml` through a new `apikit:router` (`prc-fx-rates-config`) to resource flows in `api-resources.xml`.

## Flow count

Adds **1** flow with an event source (`prc-fx-rates-scheduler-flow`). The two new routes are APIkit resource flows and the rest are sub-flows, which are free. Per deployment: listener flow + scheduler = **2** of the 50 (so 6 if dev, uat and prod are all deployed). A `stopped` scheduler may still count as a deployed flow: confirm with MuleSoft if the limit gets tight.

## Not verified offline, assumptions to test

- DataWeave and the connector were not run offline; the build only compiles and packages. The dry run in Postman is the first real execution.
- Certinia convention (inverse of NetSuite) is the standard FinancialForce meaning but staging has no existing rate to confirm it against.
- Upsert sends the master-detail `c2g__ExchangeRateCurrency__c` on update (same value): expected to be accepted, to be seen on the first live batch.
- Certinia may reject a second rate for the same company, currency and date if one was entered by hand with another external id.
