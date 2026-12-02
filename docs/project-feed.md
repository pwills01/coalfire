# Certinia to Emburse project feed (CRTN-265/246), phase 1

Sends Certinia projects (or milestones, `feed.granularity`) to Emburse as allocations, and closes the allocation when the
project or milestone is closed. Inside this app: `prc-project-feed.xml`, `sys-emburse-upsert-allocations-subflow` (in
`sys-emburse.xml`), `sys-certinia-query-feed-records-subflow` (in `sys-certinia.xml`), `modules/Allocation*.dwl`.
Contract: `src/main/resources/api/prc-project-feed.oas.yaml` (draft 0.1.0).

**Status.** Built and tested in dry run only. Nothing is sent to Emburse. The Salesforce scheduler and triggers, person
validation and an Emburse filter are not built.

## Routes (no new listener or scheduler)
- `POST /prc-project-feed/api/v1/feed-runs` (202 + `Location`). `mode` `ALL` re-evaluates every project in scope (the
  daily reconcile), `BY_ID` re-evaluates the given record ids. The open or closed state is always recomputed from
  current Certinia data.
- `GET /prc-project-feed/api/v1/feed-runs/{runId}` returns the run report (same run-state store as the other runs).

## Safety
Nothing is sent unless the request has `dryRun=false`, `feed.writeEnabled` is `true` and `emburse.baseUrl` matches
`feed.allowedHostPattern`. Defaults: `feed.dryRun=true`, `feed.writeEnabled=false`. The only Emburse write is
`POST /v3/allocations`; the Person API is read only and never written. A closed allocation that is open again is held for
a person (`feed.reopenPolicy=HOLD`). Unconfirmed behaviour is a `feed.*` property, blank meaning not sent.

## Config and tests
`feed:` block in `<env>.config.yaml` (source fields, lifecycle rules, constants). Tests:
`src/test/munit/{project-feed-modules,prc-project-feed,sys-emburse-allocations}-test-suite.xml`.
