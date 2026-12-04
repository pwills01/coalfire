# Coalfire Certinia integration (Mule 4.9)

## Keep the API contracts in step with the code

The OAS contracts are in `src/main/resources/api` (the contracts; routing is table-driven, see `modules/RouteTable.dwl`, so the specs are not loaded at runtime):
`prc-invoice-to-ledger.oas.yaml`, `prc-workday-skills.oas.yaml`, `prc-fx-rates.oas.yaml`, `prc-payment-status.oas.yaml`, `prc-revenue-journal.oas.yaml`, `prc-project-sync.oas.yaml`, `prc-expense-import.oas.yaml`, `sys-emburse-api.oas.yaml` (documentation of the upstream Emburse calls, not routed). There are no sys-* HTTP routes or specs.
They are hand-maintained and are the only written contract (Salesforce callouts and Anypoint Exchange
will be built from them). In the same change as any of these, update the matching spec:

- a route (path, method, new `prc-*` API): spec path, its entry in `src/main/resources/modules/RouteTable.dwl`, and a dispatch branch for its sub-flow in `api-gateway-flow` (`src/main/mule/api-gateway.xml`); a new API also goes in the gateway's `Known API?` list
- a request or response field (`prc-*.dwl`, `modules/NetSuiteModel.dwl`, `modules/CertiniaModel.dwl`)
- an error code or HTTP status (`modules/ErrorMap.dwl`, `raise-error` in the flows)
- a header or auth rule
- item or customer lookup rules (`modules/ItemResolver.dwl`, `sys-netsuite.xml`)

The gateway checks content type, JSON syntax, the spec's `required` fields and (only when the spec has `additionalProperties: false`)
unknown fields, using the route table entry (`required`, `allowed`). It does not validate field types or query parameters: keep those
rules in the sub-flows (`dwl/prc-*-request.dwl`) and describe them in the spec. A request body rule in the spec (`required`, `additionalProperties: false`) must match the table entry. Keep the `servers` url
path in step with the listener (`/{api}/api/v1`).

Bump `info.version` (minor for additions, major for breaking changes), and check the YAML still
parses. Run `python3 tools/check-api-specs.py` (needs PyYAML); it fails when a spec operation has no route table
entry or the reverse, when a body rule, `required` list or `allowed` list differs, or when a sub-flow is missing or has no dispatch branch. It does not check response fields or types. Say in the final message which spec files changed. `prc-workday-skills.oas.yaml` is the inbound contract for the middleware's skill rows (`POST /skill-loads`).

## Flow budget

Integration Starter licence is usage-based: 50 flows across prod and non-prod, and a flow counts if it has an
event source (listener, scheduler) **or routes an APIkit request**. The app does not use APIkit routing any more
(`api-resources.xml` is gone), so only event sources count. Today: 1 listener flow (`api-gateway-flow`) + FX rate
scheduler + payment status scheduler = 3 per deployment. A new route is a spec path, a `RouteTable.dwl` entry and a dispatch
branch in the gateway: it costs no licensed flow. Never add APIkit routers or resource flows, new listeners or schedulers or
`sys-*` HTTP routes (call sub-flows with `flow-ref`). Do not call a sub-flow with a dynamic `flow-ref`: Mule only finds sub-flows that a
`flow-ref` names literally, so every sub-flow the gateway dispatches to needs its branch in `api-gateway-flow`. See README.

## Local testing

`mvn test -Dmule.env=local -Dsecure.key=0123456789abcdef` runs every MUnit suite. `local` selects `src/test/resources/properties/local.config.yaml`
(dev values, encrypted secrets replaced by placeholders), so no real `secure.key` is needed. `gateway-http-test-suite.xml` calls the real
listener on `http.listener.port` (X-APIM-ID check mocked), so it needs that port free. `workday-props-test` fails against the dev
`allowUpdate: "true"` value and did before the gateway change.

Emburse expense import (`prc-expense-import.xml`, `sys-emburse.xml`, `modules/Expense*.dwl`, properties `emburse`, `import`, `certinia_expense`, `certinia_guard`, `coding`, `report`) was merged from Sudarshan's app (blocks marked `CRTN-234 - Sudarshan`). It uses the gateway like every other API: no extra listener or scheduler. `import.dryRun` defaults to true. Emburse secrets in the properties files are placeholders: encrypt them with `secure.key` before use.
