# coalfire-certinia-netsuite-integration

One Mule 4.13 app for the Certinia → NetSuite invoice export. The process APIs are served over HTTP; the system logic (`sys-certinia.xml`, `sys-netsuite.xml`, `sys-emburse.xml`) is sub-flows only, called in-process, with no HTTP route:

| Layer | Contract (`src/main/resources/api`) | Base path |
|---|---|---|
| Process | `prc-invoice-to-ledger.oas.yaml` | `/prc-invoice-to-ledger/api/v1` |
| Process | `prc-expense-import.oas.yaml` | `/prc-expense-import/api/v1` (Emburse to Certinia expense import, CRTN-234) |
| Process | `prc-project-feed.oas.yaml` | `/prc-project-feed/api/v1` (Certinia to Emburse project feed, CRTN-265/246; dry run only, see `docs/project-feed.md`) |
| Docs only | `sys-emburse-api.oas.yaml` | not routed: documents the upstream Emburse calls |

Auth on every route except `GET /prc-invoice-to-ledger/api/v1/health`: `X-APIM-ID` = `secure::apim.sharedSecret`.

**The OAS files are the contracts; `modules/RouteTable.dwl` does the routing.** The specs live in `src/main/resources/api` (the single source; `projectDocs/api-specs` only points here) and are no longer loaded at runtime. The gateway resolves each request against the route table (`api` + method + path), answers 404 (unknown path) or 405 (wrong method) itself, and checks POST bodies in `dwl/gateway-validate-body.dwl` (415 content type, 400 JSON syntax, required fields, unknown fields when the spec has `additionalProperties: false`). `tools/check-api-specs.py` checks that every spec operation has a route table entry and the reverse (method, path, body rule, required and allowed fields, sub-flow exists and has a dispatch branch; not field types). Any change to a route, request or response shape, error code or header must update the matching OAS file in the same change (see `CLAUDE.md`). Field-level rules beyond that stay in the sub-flows (`dwl/prc-*-request.dwl`).

## Flow budget (Integration Starter, 50 flows across prod + non-prod)

Usage-based licence: a flow counts if it has a Mule event source (HTTP listener, scheduler) **or routes an APIkit request**. Sub-flows do not. The app no longer uses APIkit routing, so it has no resource flows. Counted per deployment: **3** event-source flows (36 before the `sys-*` HTTP routes were removed, then 18 with 15 APIkit resource flows). Design:

- **One deployable, one HTTP listener.** `api-gateway-flow` listens on `/{api}/api/v1/*` and, after request init, authentication and id validation, resolves the route in `modules/RouteTable.dwl`, validates the body, sets `vars.route` and dispatches with a static `choice` of `flow-ref`s (one branch per sub-flow; a dynamic `flow-ref` cannot find sub-flows that nothing references literally). The two schedulers (FX rates, payment status) are the only other flows with an event source.
- **Route table instead of resource flows.** Each operation is one entry in `RouteTable.dwl` (`api`, `method`, `path`, `op`, `flow`, body rule). A new route costs no licensed flow. There are no routes for the `sys-*` layers: the sub-flows are called in-process.
- **Process calls system in-process** via `flow-ref`, so it needs no listeners, HTTP hops or extra flows.
- **Invoice and credit note share every subflow.** `vars.route.kind` selects the object/record type (`modules/CertiniaModel.dwl`, `modules/NetSuiteModel.dwl`).
- **Run worker is a sub-flow in an `async` scope**, not a message-source flow. No scheduler for the export: the hourly fallback is the existing Salesforce callout (spec trigger `FALLBACK`).

Event-source flows per deployment: **3** (the listener flow, `prc-fx-rates-scheduler-flow`, the daily NetSuite to Certinia exchange rate sync, see `docs/fx-rate-sync-design.md`, and `prc-payment-status-scheduler-flow`, the hourly NetSuite to Certinia payment status sync, see `docs/payment-status-design.md`; the Workday scheduler was removed when the middleware took over the Workday extract). `prc-revenue-journal` (Certinia revenue recognition to NetSuite journals, see `docs/revenue-journal-design.md`) adds no flow with an event source: its run is an `async` scope. `prc-expense-import` (Emburse to Certinia expenses, merged in from Sudarshan's app, run on demand with `POST /prc-expense-import/api/v1/expense-imports`) also adds none: it is routed through the gateway like the others, so the merged app still has **3** event sources. `prc-project-feed` (Certinia to Emburse allocations, `POST /prc-project-feed/api/v1/feed-runs`) is routed the same way: sub-flows only, no listener or scheduler. Design notes: `docs/emburse-expense-import.md`, `docs/project-feed.md`. Adding a route means a spec path, a `RouteTable.dwl` entry and a dispatch branch in `api-gateway-flow`; it costs no licensed flow. Do not add `sys-*` HTTP routes (call the sub-flows with `flow-ref`) and no new listeners or schedulers. Add the next integrations (Ironclad, Workday certifications) as new routes and sub-flows in this same app rather than new apps.

## Layout

```
src/main/mule/
  global-config.xml          properties, secure props, HTTP listener, Salesforce + NetSuite configs, object stores, default error handler
  api-gateway.xml            the listener flow (route resolution, body validation, dispatch), request init/auth/health sub-flows
  (modules/RouteTable.dwl)   the route table: one entry per spec operation
  sys-certinia.xml           read documents, write integration status, write tax result
  sys-netsuite.xml           token, get document, upsert document, get customer
  prc-invoice-to-ledger.xml  start run, get run, background worker, per-document pipeline
  sys-emburse.xml            Emburse reads (reports, line items) and the allocation upsert (the feed's only Emburse write, off by default)
  prc-expense-import.xml     Emburse to Certinia expense import: start, run, per-page processing
  prc-project-feed.xml       Certinia to Emburse project feed: start, run
salesforce/
  force-app/main/default     Salesforce source: item and GL mapping CMDT, Emburse import console (Apex, LWC, objects, permission sets)
  manifest/                  package-*.xml deploy manifests
  manual-deploy/             items never deployed as a whole (profile, managed permission sets), see its README
src/main/resources/
  api/*.oas.yaml             the three OAS contracts
  properties/<env>.config.yaml  (dev / qa / prod; secrets inline as ![ciphertext])
  mappings/company-subsidiary.json
  modules/*.dwl, dwl/*.dwl
```

## Item mapping overrides (Salesforce custom metadata)

Overrides for the NetSuite item lookup live in the custom metadata type `Item_Mapping__mdt` (Setup > Custom Metadata Types > Item Mapping), not in the jar. `sys-netsuite-get-item-overrides-subflow` reads the active rows with `salesforce:query` and caches them 10 minutes (`NetSuite_Item_Override_Store`), so an edit is live within 10 minutes with no redeploy. Source: `salesforce/force-app/main/default`.

Fields: `Product_Id__c` (18-char Product2 Id), `Offering_Component__c`, `NetSuite_Item_Id__c` (internal id), `Active__c`, `Notes__c`. A row with a Product Id is a product override (its component is informational); a row with only a component is a component override (case, spacing, punctuation ignored). Resolution order: caller-supplied item id, product override, component override, NetSuite item whose external id is the product id, NetSuite item named like the component, else 422 `MISSING_ITEM_MAPPING`.

- **No fallback file.** `mappings/product-item.json` was removed: a stale bundled copy would silently resolve to wrong items while Salesforce is unreachable, so a failed read fails the call instead. The Mule connected app's run-as user needs read access to the type (custom metadata is readable via SOQL by any user with API access; confirm in each org).
- **Sandbox vs production.** Product2 Ids differ per org, Offering Component names do not. Prefer component rows; use product rows only for one-offs, and expect different rows per org. NetSuite item ids differ between sandbox and production too.
- **Promoting a change.** CMDT rows are metadata: edit in staging, then deploy the record file(s) to production (change set, `sf project deploy start --source-dir salesforce/force-app/main/default/customMetadata/<file>`, or a CI deploy), or add the row directly in production Setup. Never deploy the `TEST_ONLY_*` record to production.
- **Alternative considered: a NetSuite item field on `Product2`.** Simpler per-product admin (one place, shows on the product, data travels with the record) but it is per product id, so it needs re-entry in each org's products and cannot express component-level rules; it also takes a Product2 schema change and sees data edits as normal record changes rather than deployable metadata. Recommendation: keep the CMDT for overrides, and use a Product2 field only if business users must maintain per-product mappings without admin help.

## Connections to fill in

`<env>.config.yaml` (credentials encrypted as `![ciphertext]`, AES/CBC, 16 or 32 character key; runtime property `secure.key`, never committed, different per environment):

- `certinia.oauth.clientSecret` (encrypted) and `clientId` (plain): Salesforce Connected App, Client Credentials flow. Also set `certinia.oauth.tokenUrl` in `<env>.config.yaml`.
- `netsuite.oauth.privateKey` (encrypted); `clientId` and `certificateId` are plain identifiers: NetSuite Integration record (Client Credentials M2M) and the certificate mapped to it. Also set `netsuite.host` (`<account-with-dashes>.suitetalk.api.netsuite.com`).
- `apim.sharedSecret`.
- `emburse.apiKey` and `emburse.customerCode` (both encrypted, sent as `x-api-key` and `customer-code`) and `emburse.baseUrl` (QA host for dev and UAT; a production key does not work on QA). Details: `docs/emburse-expense-import.md`.

Line endings: the repo stores LF (`.gitattributes`), so Mac and Windows checkouts do not show phantom changes.

## Open items before this runs end to end

1. **NetSuite auth is OAuth 2.0 Client Credentials (M2M) with a signed JWT.** `sys-netsuite-get-token-subflow` calls `com.coalfire.auth.NetSuiteJwt.sign` (Java module, `src/main/java`) to build the client assertion, POSTs it to the token endpoint, and caches the access token for 50 minutes. No refresh token, so nothing expires weekly. Set-up in NetSuite:
   1. Generate a key pair and certificate (PS256 recommended; the key type must match `netsuite.oauth.signingAlgorithm`):
      `openssl req -new -x509 -newkey rsa:3072 -sha256 -nodes -keyout ns-m2m.key -out ns-m2m.pem -days 730 -subj "/CN=coalfire-mule"`
   2. On the Integration record tick **Client Credentials (Machine to Machine) Grant** (scope REST Web Services).
   3. Setup > Integration > **OAuth 2.0 Client Credentials (M2M) Setup**: map the integration, a role with REST Web Services + the record permissions, and upload `ns-m2m.pem`. Copy the **Certificate ID**.
   4. Convert the key to one-line PKCS#8 and encrypt it: `openssl pkcs8 -topk8 -nocrypt -in ns-m2m.key -outform DER | base64 | tr -d '\n'`.
   Certificates expire (NetSuite allows up to 2 years): set a reminder to rotate. The Integration's old Authorization Code consent is no longer used.
2. **Certinia write-back fields not in the org yet** (`certinia.field.*` in config, blank = skipped): sync status, last sync time, last error, Avalara tax total, line tax. A sweep (no `documentIds`) is rejected with 400 until `certinia.field.syncStatus` is set.
3. **Unverified Certinia names:** line child relationships (`certinia.relationship.*`) and the credit-note NetSuite write-back fields (`certinia.creditNote.field.*`). Check with `describe-sobject` on the Certinia staging org.
4. **NetSuite values to confirm:** `netsuite.defaults.location/class`, `netsuite.currency.*` internal ids, item reference (`item: {id}` vs external id), the line external-ID custom column (`netsuite.field.lineExternalId`).
5. **`mappings/company-subsidiary.json`** is a stub. Without an entry the customer's own subsidiary is used.
6. Run state is stored in a persistent object store. A restart mid-run leaves the run in `RUNNING` (locks expire after `prc.documentLockMinutes`).
7. Not compiled yet: the build needs Anypoint/EE repository credentials. XML is well-formed, but open it in Studio to resolve dependencies and let it validate.
