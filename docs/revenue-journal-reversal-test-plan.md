> **On hold (7 Dec 2026):** the Coalfire team said on the NetSuite integration review call of 7 Dec 2026 that reversals are not a scenario to worry about for now. This plan was never run; do not run it unless the team resumes reversal.

# Revenue journal: reversal test plan (staging, sandbox 1094088-sb1)

Draft 2 Dec 2026. The code is built and compiled, nothing here has been run.

## Test case

RT-000030 (project PR-000094, job 756224, class 191, location 21, subsidiary 2) was posted as NetSuite journal 4803863 / 1814969 (37,800, accounts 54 and 274) and was discarded in Certinia on 2 Dec 2026. Its header is Discarded and still has its four lines (Income Statement 2,800 and 35,000, Balance Sheet -2,800 and -35,000).

## Before the first live reversal (once)

1. Deploy to staging, from `sf/coalfire`: `ffrr__RevenueRecognitionTransaction__c.syncStatus__c` (new picklist value `REVERSED`, the field is a restricted picklist) and the new text field `ffrr__RevenueRecognitionTransaction__c.NetSuite_Reversal_Journal__c`.
2. Give the integration user edit access to `NetSuite_Reversal_Journal__c` (add the field to the permission set `Mulesoft_Integration_PS`, or the one that holds the other header sync fields).
3. Deploy the new jar.

## Steps

1. Dry run: `POST /prc-revenue-journal/api/v1/postings` with `{ "period": "2026-11", "dryRun": true, "reversalPeriod": "2026-12", "transactionNames": ["RT-000030"] }`, then GET the run. Expected: `reversals.summary.headers` 1, one journal `CRJ-REV-RT-000030-2-756224` with a debit of 37,800 to account 54 and a credit of 37,800 to account 274, dated 2026-12-01, `originalJournals` showing 4803863 and 1814969, action `post`. The normal part of the run finds nothing for RT-000030 (it is not Committed).
2. Live: the same body with `"dryRun": false`. Expected: one reversing journal posted in the December 2026 period, RT-000030 sync status REVERSED and `NetSuite_Reversal_Journal__c` = "<id> / <number>"; the original journal fields unchanged.
3. Repeat step 2: nothing to do (RT-000030 is no longer ACKNOWLEDGED).
4. Check in NetSuite: the reversing journal exists, December 2026, memo "Reversal of RT-000030 (Discarded) / 2026-12", and together with journal 4803863 it nets to zero in accounts 54 and 274.

## Other cases to try

- `reversalPeriod` set to a closed NetSuite period: the journal is an error PERIOD_CLOSED and the header stays ACKNOWLEDGED.
- Replace an acknowledged transaction in Certinia (not tested yet): see whether the header keeps its lines. If it has none, it is listed under `reversals.skipped` as NO_LINES_TO_REVERSE and nothing is reversed; the design then needs another way to find what was posted (the header's journal id, or the NetSuite external id).
- A discarded header whose original journal also held other headers: only the discarded header's amounts are reversed.
