# Coalfire Certinia integration (Mule 4.9)

## Keep the API contracts in step with the code

The OAS contracts are in `src/main/resources/api` (the single source, loaded by the APIkit routers):
`prc-invoice-to-ledger.oas.yaml`, `prc-workday-skills.oas.yaml`, `prc-fx-rates.oas.yaml`, `prc-payment-status.oas.yaml`, `prc-revenue-journal.oas.yaml`, `prc-project-sync.oas.yaml`, `prc-expense-import.oas.yaml`, `sys-emburse-api.oas.yaml` (documentation of the upstream Emburse calls, not routed). There are no sys-* HTTP routes or specs.
They are hand-maintained and are the only written contract (Salesforce callouts and Anypoint Exchange
will be built from them). In the same change as any of these, update the matching spec:

- a route (path, method, new `prc-*` API): spec path plus its resource flow in `src/main/mule/api-resources.xml`
- a request or response field (`prc-*.dwl`, `modules/NetSuiteModel.dwl`, `modules/CertiniaModel.dwl`)
- an error code or HTTP status (`modules/ErrorMap.dwl`, `raise-error` in the flows)
- a header or auth rule
- item or customer lookup rules (`modules/ItemResolver.dwl`, `sys-netsuite.xml`)

APIkit validates request bodies, content type and query parameters against the spec, so a stricter
spec rejects requests the sub-flows would accept: relax the spec, not the app. Keep the `servers` url
path in step with the listener (`/{api}/api/v1`).

Bump `info.version` (minor for additions, major for breaking changes), and check the YAML still
parses. Run `python3 tools/check-api-specs.py` (needs PyYAML); it fails when a spec operation has no resource
flow or the reverse. It checks method and path only, not fields. Say in the final message which spec files changed. `prc-workday-skills.oas.yaml` is the inbound contract for the middleware's skill rows (`POST /skill-loads`).

## Flow budget

Integration Starter licence is usage-based: 50 flows across prod and non-prod, and a flow counts if it has an
event source (listener, scheduler) **or routes an APIkit request**. So the APIkit resource flows in
`api-resources.xml` count; sub-flows do not. Today: 1 listener flow (`api-gateway-flow`) + FX rate scheduler
+ payment status scheduler + 13 resource flows = 16 per deployment. Every new route (spec path plus resource
flow) costs one licensed flow in every deployment: add routes only when a caller needs them, put logic in
sub-flows, and never add new listeners or schedulers or `sys-*` HTTP routes (call sub-flows with `flow-ref`). See README.

Emburse expense import (`prc-expense-import.xml`, `sys-emburse.xml`, `modules/Expense*.dwl`, properties `emburse`, `import`, `certinia_expense`, `certinia_guard`, `coding`, `report`) was merged from Sudarshan's app (blocks marked `CRTN-234 - Sudarshan`). It uses the gateway like every other API: no extra listener or scheduler. `import.dryRun` defaults to true. Emburse secrets in the properties files are placeholders: encrypt them with `secure.key` before use.
