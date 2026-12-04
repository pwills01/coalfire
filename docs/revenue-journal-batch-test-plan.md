# Revenue journal: multi-journal live test plan (staging, sandbox 1094088-sb1)

Draft 27 Nov 2026. Nothing here has been run. Purpose: measure the real time per journal (RT-000030 took about 24 seconds for one journal; a legacy-sized month is about 3,200 journals), prove `maxJournals` across calls, and prove that one NetSuite rejection or one unmapped project does not stop the rest.

Uses the Committed recognition that is already in staging for November 2026. Nothing new has to be generated. RT-000030 is already acknowledged and drops out of the selection.

## November 2026 Committed recognition (Income Statement lines)

| Project | Headers | November total | Today |
|---|---|---|---|
| PR-000066 RecordPoint Revenue Project | RT-000001 to RT-000004 | 35,600.00 | has practice Cyber Risk Advisory (PL3), class 459; no job id |
| PR-000053 Phil's Donut Shop SFDC TEST ACCOUNT 2026 Project | RT-000000, RT-000005, RT-000006 | 23,727.27 | no practice, no job id |
| PR-000076 Domo Project - 2027 Project Details | RT-000014, RT-000017, RT-000018 | 22,500.00 | no practice, no job id |
| PR-000078 Domo Project Percentage of Completion | RT-000023, RT-000026 | 4,443.00 | no practice, no job id |
| PR-000079 Domo Equal Split/Ratable & Milestone | RT-000024, RT-000025, RT-000027 | 15,103.70 | no practice, no job id |
| PR-000020 Demo Estimate Nov 5 clone | RT-000009, RT-000011 to RT-000013 | 105,000.00 | no company, practice or job id: leave as is |
| PR-000024 Test Estimate Billing - Satori | RT-000028 | 12,908.92 | no company, practice or job id: leave as is |

December and January headers (RT-000007, 15, 16, 19, 20, 21 and RT-000031) are not part of a `2026-11` run.

## Step 1: map five projects (staging data)

Jobs below are active in the sandbox and their customers are in subsidiary 2. Class 191 and class 459 are active in NetSuite.

| Project | `NetSuite_Project_ID__c` | `NS_Practice_ID__c` | Cost center |
|---|---|---|---|
| PR-000066 | 781074 | leave blank (class 459 comes from the practice) | leave blank (falls back to 21) |
| PR-000053 | 775962 | 191 | leave blank |
| PR-000076 | 781980 | 191 | leave blank |
| PR-000078 | 778898 | 191 | leave blank |
| PR-000079 | 778499 | **9999999** (deliberately invalid, to force a NetSuite rejection) | leave blank |

PR-000020 and PR-000024 stay unmapped on purpose.

## Step 2: dry run for the whole month

`POST {{host}}/prc-revenue-journal/api/v1/postings` with `{ "period": "2026-11", "dryRun": true }`, then GET the run.

Expected: 7 journals, 5 `post` and 2 `error` (MISSING_PROJECT_MAPPING, and UNMAPPED_COMPANY where the line has no company). The 5 journals credit account 54 and debit account 274 for 35,600.00, 23,727.27, 22,500.00, 4,443.00 and 15,103.70, 101,373.97 in all. Reconciliation `certiniaRecognized` equals `journalRevenue` per subsidiary only for the five mapped journals (the two errors are excluded).

## Step 3: live batch 1, limited to 2 journals

`{ "period": "2026-11", "dryRun": false, "maxJournals": 2 }`

Journals go in external id order, so the first two are `CRJ-202611-2-775962-RT-000000` (fine) and `CRJ-202611-2-778499-RT-000024` (the invalid class). Expected: 1 posted, 1 failed with `NETSUITE_REJECTED` (NetSuite's own message in `errors`), 3 deferred, 2 errors. A failed journal counts toward the limit and stays unposted. Write down `startedAt` and `finishedAt`.

## Step 4: live batch 2, the rest

`{ "period": "2026-11", "dryRun": false, "maxJournals": 5 }`

Expected: `…775962…` is `posted` (skipped, its lines carry the link); the other four journals are attempted: `…778898…`, `…781074…` and `…781980…` post, and `…778499…` fails again with `NETSUITE_REJECTED`. The three headers of the failing journal (RT-000024, RT-000025, RT-000027) are marked ERROR with the reason; the headers of the other four journals are ACKNOWLEDGED. Write down the time again.

## Step 5: fix the rejection and re-run

Set PR-000079 `NS_Practice_ID__c` to 191, then re-send step 4. Expected: only that journal posts; the other four are `posted`; its three headers move from ERROR to ACKNOWLEDGED.

## What to record

- Seconds per journal (steps 3 and 4), and whether it grows with the batch.
- Whether `maxJournals` skipped the already-posted journals correctly.
- That the rejection was reported without stopping the run, with NetSuite's own message.
- That ERROR headers carry a readable `lastError__c`.

## Side effects (sandbox and staging only)

- Five new posted journals on existing sandbox jobs (customers FIS, EnterpriseDB, Fujitsu, Okta, Fiserv). Finance can delete or reverse them afterwards.
- About 15 headers become ACKNOWLEDGED or ERROR and their lines get the journal link. To test again, set `syncStatus__c` back to PENDING and clear the line links.
- Project fields set in step 1 stay on the staging projects.

## If the time per journal is near 20 seconds

A month of about 3,200 journals would take over 15 hours posted one by one, and the 15-minute lock would expire. Options to design then, with approval: post in parallel with a concurrency limit (NetSuite allows limited concurrent requests per integration), send fewer and larger journals (for example one per subsidiary and class), or let the run continue in several calls with `maxJournals`.

## Results (27 Nov 2026)

- Dry run: 7 journals, 5 to post and 2 errors, 101,373.97, 3 seconds.
- Live batch 1 (`maxJournals: 2`): 27 seconds for one posted journal and one NetSuite rejection (`Invalid Field Value 9999999 for the following field: class`, nothing created in NetSuite), plus 3 line and 11 header updates. Journal 4803963 / 1814970 verified in NetSuite (accounts 54 and 274, class 191, job 775962, location 21, subsidiary 2). Headers RT-000000, 5 and 6 carry the journal id, number, date and period.
- Live batch 2 (`maxJournals: 5`): 17 seconds for three posted journals and the same rejection, plus 9 line and 17 header updates. Journals 4803964 / 1814971, 4804063 / 1814972 and 4804064 / 1814973 verified (classes 191, 459 and 191, locations 21, subsidiary 2). The first journal was not re-sent: its headers were already acknowledged, so it no longer appears in the run.
- Error isolation confirmed: the rejected journal and the two unmapped projects did not stop the rest, and their headers were marked ERROR.
- Speed: about 4 to 5 seconds per journal in batch 2 (the 24 to 27 seconds seen earlier was mostly the first call of the run). A month of about 3,200 journals would still take roughly 4 hours one by one.
- Still to do in this plan: step 5, fix PR-000079's class and re-run; only that journal should post.
- Noted: `reconciliation` covers only the headers still open in that run, so after a partial run it does not include journals posted earlier. A month-level reconciliation needs the earlier runs added or a separate check.
- Noted: the month lock uses `Document_Lock_Store`, whose entries expire after 15 minutes. A run longer than that loses its lock. Fixed 2 Dec 2026 (compiled, not run): the lock is renewed before every journal post and every Certinia write-back batch, so a long run keeps it.
- Live step 5 (after setting PR-000079's practice to Healthcare PL4, class 191, with the invalid `NS_Practice_ID__c` 9999999 left in place): one journal posted in 17 seconds, journal 4804163 / 1814974, 15,103.70, class 191, job 778499, location 21. This also proves the project's practice class wins over the `NS_Practice_ID__c` fallback. Headers RT-000024, RT-000025 and RT-000027 moved from ERROR to ACKNOWLEDGED and carry the journal values. The batch test is complete: five journals posted in NetSuite (`CRJ-202611-…`), the two unmapped projects still correctly reported as errors.
- Open after this test: a 401 from NetSuite (stale cached token) interrupted a run once and went away on an app restart; a retry that discards the cached token and tries once more should be added centrally in `sys-netsuite-get-token-subflow` before a full month run.
