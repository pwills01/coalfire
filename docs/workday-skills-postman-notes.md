# Workday skills load: Postman test notes

Contract: `src/main/resources/api/prc-workday-skills.oas.yaml` (v1.0.0). Mule no longer calls Workday; the
Coalfire middleware (Snowflake extract and Workday-to-SPP mapping) posts rows and Mule maps them to Certinia.

**Request:** `POST {{host}}/prc-workday-skills/api/v1/skill-loads`
Headers: `X-APIM-ID: {{apimId}}`, `Content-Type: application/json`, optional `X-Correlation-ID`.

## Row fields (from the WORKDAY_SKILLS view)

| Body field | View column | Notes |
|---|---|---|
| `employeeId` | `EMPLOYEE_ID` | string; leading zeros allowed |
| `category` | `WORKDAY_SKILL_CATEGORY` | `(PSA)...`; Inactive and Language ignored |
| `skillName` | `SPP_SKILL_NAME` | matched to `pse__Skill__c.Name` (record type Skill) |
| `level` | `SKILL_LEVEL` | number 2 to 5; 0 and 1 ignored |
| `workdaySkillName` | `SKILL_ITEM` | optional, echoed in exceptions |
| `sourceKey` | any row key | optional, echoed |

Not sent: `USER_ID`, `SPP_ID`, `DERIVED_ATTRIBUTE_ID`, `RESOURCE_PROFILE_ID`, `API_METHOD` (OpenAir state).

## Test sequence (staging, dry run first)

1. `dryRun: true`, one row for a known resource (staging has 16 active resources with `Employee_ID__c`) and a skill that exists in `pse__Skill__c`.
   Expect 200, `summary.toCreate: 1`, `written.creates.attempted: 0`.
2. Same row with a made-up skill: expect `exceptions[0].reason: "Skill not in Certinia catalog"`.
3. Unknown employee ID: `"No active Certinia resource for this Employee ID"`.
4. A resource and skill that already have a rating (staging has 128): expect `unchanged` or `updatePreview` (`updatesEnabled: false`).
5. Bad bodies, each a 400: `rows: []`, a row without `level`, `level: 7`, more than 1000 rows. No `X-APIM-ID`: 401.
6. Before the first `dryRun: false`: check `pse__Aspiration__c` and `pse__Certified__c` (required booleans, never tested on create) and decide `workday.skills.approvalStatus`. Then a single-row live call, and verify the record in Certinia.
7. Replay the same live call: expect `unchanged: 1`, no new record (idempotency by resource plus skill).

Send batches one at a time; do not run two live batches in parallel.
