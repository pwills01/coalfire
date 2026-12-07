# Sample payloads: `POST /prc-workday-skills/api/v1/skill-loads`

Headers: `X-APIM-ID: {{apimId}}`, `Content-Type: application/json`. Host from your Postman environment.
Values come from `coalfire-staging` (checked 2026-11-17). They will go stale if staging is refreshed.

| File | Expect |
|---|---|
| `01-dry-run-creates.json` | 200. `rowsReceived` 4, `ignored` 0, `toCreate` 4, `exceptions` 0. `written.creates.attempted` 0. Employee `000100853` matches `100853` after zeros are stripped. |
| `02-dry-run-diff.json` | 200. `rowsReceived` 5, `distinctWorkerSkillPairs` 4 (the two AI Governance rows collapse to level 5), `toCreate` 2, `toUpdate` 1, `unchanged` 1. `updatePreview` shows Cyber Risk Advisory `4 - Strong` to `5 - Expert`; `updatesEnabled` false. |
| `03-dry-run-exceptions-and-ignored.json` | 200. `rowsReceived` 8, `ignored` 5 (Language, Inactive, levels 1 and 0, category without `(PSA`), `eligible` 3, `toCreate` 1 (the padded lower-case name matches), `exceptions` 2: "No active Certinia resource for this Employee ID" and "Skill not in Certinia catalog". |
| `04a`, `04b`, `04c` | 400 `BAD_REQUEST` (empty `rows`, missing `level`, `level` 7). Not written. |
| `05-LIVE-single-create.json` | **Writes one record** (`dryRun: false`). Creates `2 - Some Familiarity` for employee 100917 on Age Assurance Laws. See below before sending. |
| `06-dry-run-update.json` | Needs `allowUpdate` true and a redeploy, and file 05 already sent. 200. `toUpdate` 1, `toCreate` 0. `updatePreview`: `2 - Some Familiarity` to `3 - Comfortable` for `Rating0000129`. `updatesEnabled` true. Nothing written. |
| `07-LIVE-update.json` | **Overwrites the test rating.** `written.updates`: 1 attempted, 1 succeeded. The rating becomes `3 - Comfortable`. |

To put it back, send `05-LIVE-single-create.json` again: with updates on it is now an update from level 3 to level 2.
| `08-dry-run-language-and-pm.json` | Two language rows (English 4, Spanish 1) and two PM rows (names end in a non-breaking space). Until those names exist in the Certinia catalog: `exceptions` 4, "Skill not in Certinia catalog". Once they exist: `toCreate` 4, with ratings `4 - Strong`, `1 - Limited Exposure`, `3 - Comfortable`, `5 - Expert`. |
| `09-LIVE-language-and-pm.json` | **Writes four ratings** for employee 100671 (same rows as `08`, `dryRun: false`). Needs the four test skills in staging. Expect `written.creates` 4 attempted, 4 succeeded, with `4 - Strong` (English), `1 - Limited Exposure` (Spanish), `3 - Comfortable` and `5 - Expert` (the PM rows). Send it again: `unchanged` 4. |

Also try: no `X-APIM-ID` header gives 401; a body with `dryRun` omitted behaves as a dry run.

## Before sending file 05

- Check `pse__Aspiration__c` and `pse__Certified__c` (required booleans) on `pse__Skill_Certification_Rating__c`. A create has never been run against staging, so it may be rejected: that shows up as `written.creates.failed: 1` with the Salesforce error text.
- Decide `workday.skills.approvalStatus` (blank means it is not sent).
- After it succeeds, send file 05 again: expect `unchanged` 1 and no new record (idempotency). Delete the test rating in Certinia afterwards if it should not stay.

Staging data used: resources 100671 Ali Columbia, 100853 Mukund Cadambi, 100901 Michi Everett, 100917 Joe Marta, 101051 Jacqueline Walker (no ratings yet), and 101019 Alexander Osuch (21 existing ratings, all `4 - Strong` in the rows checked).
