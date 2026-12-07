# Workday skills to Certinia: middleware integration guide

This document describes the 'Hybrid' approach to the Workday to Certinia Integration. Specifically, the existing middleware component will be modified so that, instead of sending skills, ratings and so on to SPP, it sends them to Certinia via the MuleSoft iPaaS.

The middleware keeps its Snowflake extract and the Workday-to-SPP skill mapping, then sends the rows to a MuleSoft API. MuleSoft matches workers and skills to Certinia, maps ratings, and creates or updates `pse__Skill_Certification_Rating__c`.

Contract: [prc-workday-skills.oas.yaml](prc-workday-skills.oas.yaml) (OpenAPI 3.0.3, version 1.0.0). Import it into
Postman or any OpenAPI tool. Where this guide and the spec differ, the spec wins; tell us about the difference.

## What is in this package

| File | Purpose |
|---|---|
| `README.pdf` | This guide |
| `prc-workday-skills.oas.yaml` | The API contract |
| `example_client.py` | Reference Python client (standard library only): batching, retries, totals |
| `samples/` | Request bodies to try, `01` to `08` (see "Sample payloads") |

## The call

`POST https://<host>/prc-workday-skills/api/v1/skill-loads`

| Header | Value |
|---|---|
| `X-APIM-ID` | Shared secret for the environment. Sent to you separately. Keep it out of source control. |
| `Content-Type` | `application/json` |
| `X-Correlation-ID` | Optional. Echoed in logs and error bodies; quote it when asking us about a call. |

The host and the secret differ per environment (dev, UAT, prod). Start with UAT.

### Request body

```json
{
  "runId": "snowflake-20261130T060000",
  "dryRun": true,
  "batch": { "number": 1, "of": 3 },
  "rows": [
    { "employeeId": "000134", "category": "(PSA)Technical Skill", "skillName": "Cloud - Microsoft Azure",
      "workdaySkillName": "Cloud - Microsoft Azure", "level": 4, "sourceKey": "REMOTE_SKILL-1-1001" }
  ]
}
```

| Field | Required | Notes |
|---|---|---|
| `rows` | yes | 1 to 1000 rows per call |
| `dryRun` | no | **Defaults to true.** Only an explicit `false` writes to Certinia. |
| `runId` | no | Your id for the whole snapshot, up to 100 characters. Echoed back; use it to tie batches together. |
| `batch` | no | `{number, of}`, echoed back only |
| `rows[].employeeId` | yes | Workday Employee ID as a **string**. Leading zeros are fine; Mule strips them. |
| `rows[].category` | yes | `WORKDAY_SKILL_CATEGORY`, for example `(PSA)Technical Skill` |
| `rows[].skillName` | yes | `SPP_SKILL_NAME`, the name after your Workday-to-SPP map. Matched to the Certinia skill name, ignoring case and surrounding spaces. |
| `rows[].level` | yes | Raw Workday level as a JSON **number** (`4` or `4.0`), 0 to 5. For a Language row it is the SPP language level, 1 to 4. A string such as `"4.0"` is rejected with a 400. |
| `rows[].workdaySkillName` | no | Raw `SKILL_ITEM`. Only echoed in exceptions. |
| `rows[].sourceKey` | no | Your own row key. Only echoed in exceptions and update previews. |

### Where the fields come from

Use the rows the SPP job reads from `CFS_OPENAIR.INTEGRATIONS.WORKDAY_SKILLS`:

| API field | View column |
|---|---|
| `employeeId` | `EMPLOYEE_ID` |
| `category` | `WORKDAY_SKILL_CATEGORY` |
| `skillName` | `SPP_SKILL_NAME` |
| `workdaySkillName` | `SKILL_ITEM` |
| `level` | `SKILL_LEVEL` (cast to a number) |

**Do not send** `USER_ID`, `SPP_ID`, `DERIVED_ATTRIBUTE_ID`, `RESOURCE_PROFILE_ID`, `ATTRIBUTE_*` or `API_METHOD`. They
describe OpenAir state and mean nothing in Certinia. Unknown properties are not needed and are best left out.

Three things differ from the SPP job:

1. **Send the full snapshot.** Do not filter on `API_METHOD`, and do not apply `limit 100`. `API_METHOD` is a diff against
   OpenAir; Mule makes its own diff against Certinia.
2. **Skills, PM categories and Language.** Send the skill rows, the PM categories (they are ordinary skills) and the Language rows, with the language level as sent to SPP (1 to 4). Leave out Work Experience, Government Clearance and Location for now: they are still being decided. Work Experience rows (level 1) would be ignored anyway, but Government Clearance and Location rows would come back as exceptions.
3. **Mule applies the same filters again.** It ignores categories that do not start with `(PSA` or that contain `Inactive`, and
   levels below 2. In a Language category it keeps levels 1 to 4 and ignores only level 0. These rows are counted as `ignored`, not
   treated as errors.

`example_client.py` has a query that applies these points.

## How a snapshot is sent

- Split the snapshot into batches of at most 1000 rows (the example uses 500).
- Send batches **one at a time**. Do not send two in parallel: each call reads Certinia and writes the difference, so two
  parallel calls could create the same rating twice.
- Use the same `runId` on every batch of one snapshot.
- Order does not matter. Mule has no "end of snapshot" call; it only sees batches.
- **Nothing is removed.** A rating that is missing from a snapshot is left alone in Certinia.

A worker and skill repeated within one call keeps the highest level. Across calls, the last call wins when updates are on.

## What Mule does with each row

1. Strips leading zeros from `employeeId` and matches `Contact.Employee_ID__c` on active Certinia Resources.
2. Matches `skillName` to a Certinia Skill (record type Skill).
3. Maps `level` to the Certinia rating (a Mule setting, so a change to the map needs no change on your side).
   Proposed map, not yet confirmed by the business: 2 to `2 - Some Familiarity`, 3 to `3 - Comfortable`, 4 to `4 - Strong`,
   5 to `5 - Expert`.
4. Compares with the existing rating for that worker and skill, and labels it create, update or unchanged.
   Language rows use their own map, from the level SPP uses: 1 (Beginner) to `1 - Limited Exposure`, 2 (Intermediate) to
   `2 - Some Familiarity`, 3 (Expert, Fluent) to `3 - Comfortable`, 4 (Native) to `4 - Strong`. Also proposed, not yet confirmed.
   A language level with no mapping comes back as an exception. The language and PM names must exist as Certinia skills; the
   Certinia admin is adding them.
5. On a live run, creates the new ratings. Existing ratings are changed only where Mule's `allowUpdate` setting is on
   for that environment; otherwise the change is listed in `updatePreview` and left alone. The response shows which
   (`updatesEnabled`).

Replaying a batch is safe: a rating that already exists is reported as `unchanged` and not created again.

## The response

HTTP 200 with a body like this (see `SkillLoadResult` in the spec):

```json
{
  "runId": "snowflake-20261130T060000", "batch": { "number": 1, "of": 3 },
  "dryRun": true, "updatesEnabled": false,
  "summary": { "rowsReceived": 4, "ignored": 0, "eligible": 4, "distinctWorkerSkillPairs": 4,
               "toCreate": 4, "toUpdate": 0, "unchanged": 0, "exceptions": 0 },
  "written": { "creates": { "attempted": 0, "succeeded": 0, "failed": 0, "errors": [] },
               "updates": { "attempted": 0, "succeeded": 0, "failed": 0, "errors": [] } },
  "updatePreview": [], "exceptions": []
}
```

**A 200 does not mean every row was written.** Check these on every response:

- `summary.exceptions` and `exceptions[]`: rows Mule could not place. Each has a `reason`:
  - `No active Certinia resource for this Employee ID`
  - `Skill not in Certinia catalog`
  - `No Certinia rating mapped for Workday rating N`
  These are data problems, not call failures. Expect many at first, because the Certinia catalog does not yet hold most
  Workday skills. Collect them into a report for the practice leads; do not retry them.
- `written.creates.failed` and `written.updates.failed` (live runs): Salesforce rejected a record. The text is in `errors[]`.
  Log it and report it.

### Error responses

All errors have the body `{ "code", "message", "retryable", "correlationId" }`.

| Status | `code` | What to do |
|---|---|---|
| 400 | `BAD_REQUEST` | The body does not match the contract (the message names the field, for example `/rows/0 required key [level] not found`). Fix the data. Do not retry. |
| 401 | `UNAUTHORIZED` | Missing or wrong `X-APIM-ID`. Do not retry. |
| 503 | `CERTINIA_UNAVAILABLE` | Certinia is unreachable or timed out. Retry with backoff; the example retries 5 times. Safe because replays are idempotent. |
| 500 | `INTERNAL_ERROR` | Report it to us with the `correlationId`. |

Also handle network errors and timeouts as retryable. The call is synchronous: allow a client timeout of about 120 seconds.

## Suggested rollout

1. **Dry run against dev.** Send the whole snapshot with `dryRun: true` (the default). Review `summary` and the
   exceptions list. Nothing is written.
2. **Compare** `toCreate` with what you expect from the view, and send the exceptions to the practice leads.
3. **A small live test.** Send a few rows with `dryRun: false` and check the records in Certinia.
4. **Full live run** in dev, then UAT, then prod, each with its own host and `X-APIM-ID`.

Keep `dryRun` false only when the run is meant to write.

## Sample payloads

`samples/` holds request bodies that were run against the Coalfire staging Certinia org, with the results they gave.
They use real staging employee IDs and skill names, so they only match in that org.

| File | Expected result |
|---|---|
| `01-dry-run-creates.json` | 4 to create, 0 exceptions |
| `02-dry-run-diff.json` | 2 to create, 1 to update, 1 unchanged; the duplicate pair keeps the higher level |
| `03-dry-run-exceptions-and-ignored.json` | 5 ignored, 1 to create, 2 exceptions |
| `04a`, `04b`, `04c` | 400 for an empty `rows`, a missing `level`, a `level` of 7 |
| `05-LIVE-single-create.json` | **Writes** one rating |
| `08-dry-run-language-and-pm.json` | Two language rows and two PM rows. Until the language and PM names are added to the Certinia catalog, all four come back as exceptions ("Skill not in Certinia catalog"). Once they exist: 4 to create. |
| `06-dry-run-update.json`, `07-LIVE-update.json` | Update path; needs `allowUpdate` on. `07` **writes** |

## Known limits and open items

- Skills, PM categories and Language. Certifications will be a second operation, once their data carries the Employee ID, issuer and expiration date. Onboarded Accounts (Work Experience), Government Clearance and Location are decided or pending and will follow.
- No removals, and no dates or years of experience: only the rating is written. Approval Status is not written yet.
- The rating map is a proposal and still needs the practice leads' sign-off. It does not affect your payload.
- Skill names must match the Certinia catalog. Names the middleware's SPP map produces that Certinia does not have come
  back as exceptions. Whether those get an alias in your map or in Mule is not yet decided.
- Skill names are matched on the name only, not the category. A name that appears in two categories (for example
  Compliance Management) can match the wrong skill until that is resolved.
- Active Certinia Resources need `Employee_ID__c` populated. Only some are in the sandbox. Workers with no match
  show up as exceptions.


