# Project sync: Certinia project to NetSuite project (job) (design, approved 25 Nov 2026; option b built, dry run pending)

Creates the NetSuite project (job) for a Certinia project (`pse__Proj__c`), because SPP did it overnight and the Certinia replacement has no equivalent. Revenue journals (`prc-revenue-journal`), hours, expense reports and invoices need the job to exist in NetSuite first. Context: `projectDocs/analysis/netsuite/project-practice-class-call-analysis.md` (25 Nov call; the mechanism is outside the SOW and unowned, Paul decided to build it here). Style follows `docs/fx-rate-sync-design.md`. Status: discovery done on Certinia staging only; the NetSuite side is still to discover (section 2).

## 1. What discovery found on Certinia staging (read-only, `coalfire-staging`, 25 Nov 2026)

`pse__Proj__c`: 60 rows. Useful fields (API name, type):

| Need | Field |
|---|---|
| Key | `Id` (18 char), `pse__Project_ID__c` (auto number PR-000091, read-only), `Legacy_Project_Id__c` (text, the SPP/OpenAir id, e.g. 80727) |
| Name | `Name` |
| Customer | `pse__Account__c` (Salesforce Account Id; NetSuite customer found by `custentity_oa_sfa_id`) ; `Internal_id_customer_id__c` (text, empty in the rows seen, meaning unknown) |
| Company / subsidiary | `pse__Company__c` (lookup to `fferpcore__Company__c`; blank on most rows, set on Satori and Domo test projects). No `NetSuite_Project_Subsidiary_ID__c` exists. NOTE: `mappings/company-subsidiary.json` is keyed by the FFA company (`c2g__codaCompany__c`, prefix aEB), not by `fferpcore__Company__c` (prefix a3V): a second mapping or a lookup is needed |
| Practice / class | `pse__Practice__c` (-> `NetSuite_Class_ID__c`, already used by the invoice export), `NS_Practice_ID__c` (text, empty in all rows seen) |
| Cost center | `NS_Cost_Center_ID__c` (text, empty in all rows seen; used by the revenue journal as location) |
| Region | `pse__Region__c` (United States on the test rows) |
| Opportunity | `pse__Opportunity__c` (lookup), `Salesforce_Opportunity_ID__c` (text, set only on migrated projects), `Salesforce_Opportunity_Product_Line_ID__c` (text, the 00k id, empty everywhere) |
| Status, dates | `pse__Stage__c` (Planned 35, In Progress 9, Active 4, Completed 8, counts across the two billable groups below), `pse__Project_Status__c` (Green), `pse__Start_Date__c`, `pse__End_Date__c`, `pse__Is_Billable__c`, `pse__Billing_Type__c` (Fixed Price, Mixed, T&M) |
| People | `pse__Project_Manager__c` (lookup to Contact, not to a NetSuite employee) |
| PO | `Customer_PO__c` (text, empty; this could become `certinia.field.projectPurchaseOrder`) |
| Link back | `NetSuite_Project_ID__c` (text, empty on every row, including the test invoice projects) |
| Sync flag | `Export_To_NetSuite__c` (boolean): true on 9 migrated closed SPP projects (`SPP_Data__c` = "Closed Project - Dry Run 1"), false on the 4 + 27 + 4 billable open projects |

Observations: the migrated SPP projects already exist in NetSuite (SPP created them) and carry `Legacy_Project_Id__c`; creating them again would duplicate. Billable test projects (Satori, Domo, `PR-000077` to `PR-000091`) have no legacy id and no NetSuite id: these are the ones that need creating.

## 2. NetSuite side: to discover first (Postman, sandbox, Paul runs and pastes the output)

Nothing below was run (no NetSuite access offline). All against `https://{{host}}` with the usual bearer token.

1. `GET /services/rest/record/v1/metadata-catalog/job`, header `Accept: application/schema+json`. Look for: required fields, `customer`, `subsidiary`, `entityId`, `companyName`, `status`, `startDate`, `projectedEndDate`, `projectManager`, `jobType`, `parent`, `externalId`, and any `custentity_*` that carries the OpenAir/SPP id, the Salesforce project or opportunity id, or the 00k opportunity-product id.
2. SuiteQL `POST /services/rest/query/v1/suiteql` (header `Prefer: transient`, body `{"q": "..."}`):
   - `SELECT id, entityid, companyname, customer, subsidiary, status, startdate, projectedenddate, externalid FROM job FETCH FIRST 10 ROWS ONLY` (a sample of SPP-created jobs: naming pattern, which fields are filled)
   - `SELECT id, name FROM jobstatus` (status ids)
   - `SELECT status, subsidiary, COUNT(*) n FROM job GROUP BY status, subsidiary` (what exists)
   - after step 1, add the OpenAir/SPP id and opportunity-product columns to the first query.
3. `GET /services/rest/record/v1/job/<id of one SPP job>` and paste the whole body (all custentity values, the form, the parent/child shape).
4. Does a job created by REST fire the SuiteProjects Pro script (it may push the new job back to SPP or try to create an OpenAir project)? Ask Eddie or whoever owns the SPP connector before the live test.

### 2a. What job 756252 shows (an SPP-created job, sandbox, pasted 25 Nov 2026)

- **Name and id**: `entityId` = `companyName` = `2026 FedRAMP Advisory Support (T&M) -00kUR00000DICjBYAX`: the project name, ` -`, and the **opportunity product line id (00k...)**. `autoName` is true. So SPP names jobs `<project name> -<00k id>` and the 00k id lives only in the name; no separate field. In Certinia that id is `Salesforce_Opportunity_Product_Line_ID__c` (empty on staging today), so it must be populated before names can match SPP.
- **Customer is `parent`** (id 4976, "inContact Inc"), not a `customer` field. `subsidiary` 2, `currency` 1, `customForm` 105 "DCAA Project Form (Billing) - Updated", `startDate` 2026-07-01 (no end date set), `isInactive` false, `allowTime` and `allowExpenses` true. No `entityStatus` came back; the job metadata-catalog still has to say what is required.
- **Link to OpenAir**: `custentity_cfs_oaid` = "90485" is the OpenAir project id, which is `Legacy_Project_Id__c` in Certinia. This is the field for "link, don't create" (step 3 below).
- **Other custom fields SPP fills**: `custentity_cfs_serviceordernum`, `custentity_cfs_customerponum` ("tbd"; Certinia `Customer_PO__c`), `custentity_cfs_sfdcopportunityname` (the opportunity NAME, not the id), `custentity_cfs_sfdcclosedate`, `custentity_cfs_oaprojectmanager` (an employee, id 88049), `custentity_cfs_projectbudget`, `custentity_cfs_projectdivision` (custom list, "Corporate"), `custentity_oa_project_stage` (record list, "Active" = 2), `custentity_oa_project_currency`, `custentity_oa_export_to_openair` (true), `custentity_oa_epoch`.
- **Risk**: `custentity_oa_export_to_openair` is the SuiteProjects Pro push flag. A job we create with it true or defaulted may be pushed to OpenAir. Create with it false unless Coalfire wants the push.
- **No external id** is set on this job, so externalId is free for the Salesforce project Id.

### 2b. What the job metadata-catalog shows (sandbox, 25 Nov 2026)

- The catalog does not mark required fields. Standard fields we would set: `companyName`, `entityId` (with `autoName` false to set our own, true copies the name), `parent`, `subsidiary`, `currency`, `customForm`, `entityStatus` (enum ids 1 to 5, names still unknown: `SELECT id, name FROM jobstatus`), `jobBillingType` (enum 1 to 5, names unknown; maps from Certinia `pse__Billing_Type__c` Fixed Price / T&M / Mixed), `startDate`, `projectedEndDate`, `endDate`, `projectManager` (employee), `externalId`, `isInactive`, `allowTime`, `allowExpenses`.
- Id fields on the job, all text unless noted: `custentity_cfs_oaid` ("OpenAir Internal ID"), `custentity_oa_project_id` ("SuiteProjects Pro: Project ID"), `custentity_oa_sfa_id` ("SuiteProjects Pro SFA ID"; on customers it holds the Salesforce Account Id, empty on job 756252), `custentity_cfs_qbexternalidproj` (QuickBooks id), and `custentity_oa_opportunity_id` which is a **record reference** (to a list or record we have not seen), not text. There is no text field for the Salesforce opportunity id or the 00k id; the 00k id exists only inside the name.
- Classification lists that look like Certinia practice and region: `custentity_cfs_projectpracticearea`, `custentity_cfs_projectregion`, `custentity_cfs_projectproduct`, `custentity_cfs_projectproducttype`, `custentity_cfs_servicecategory`, `custentity_cfs_businessunit`, `custentity_csf_regiondept`, `custentity_cfs_projectdivision`, `custentity_cfs_sfdcopptyp`, `custentity_cfs_sfdcoppcontracttype`. Each is a list; their values and a mapping from `pse__Practice__c` and `pse__Region__c` have to come from Eddie before we send them. Also `custentity_cfs_salesrep1/2`, `custentity_cfs_projectdirector`.
- `custentity_oa_export_err_msg` ("SuiteProjects Pro: Export Error") confirms an SPP export script runs on jobs; `custentity_oa_export_to_openair` controls it.
- To see the defaults and what NetSuite would require without saving: `POST /services/rest/record/v1/job` with header `Accept: application/vnd.oracle.resource+json; type=create-form` and body `{"parent": {"id": "<customer id>"}, "subsidiary": {"id": "2"}}` (returns a prefilled form, saves nothing).

### 2c. Job statuses and legacy jobs (sandbox, 25 Nov 2026)

- `entityStatus` ids: 1 Closed, 2 In Progress, 3 Not Awarded, 4 Pending, 5 Awarded. Map from `pse__Stage__c`: Completed to 1, In Progress and Active to 2, Planned to 5 (Awarded); 3 is never sent. Confirmed by Eddie Koman on 25 Nov 2026: NetSuite should get the project when the contract is signed, i.e. at Planned; Awarded is his first instinct since the contract is signed (Coalfire has not used job stages in NetSuite before, so Pending (4) is a one-property change, `netsuite.job.status.planned`). Job 756252 returned no `entityStatus`, so the field may be optional.
- Older SPP jobs (2014 to 2016) have no `externalId`, all sit in subsidiary 2, the `custentity_cfs_oaid` is filled, and `entityId` is `<name> -<n>` where `n` is a small number (1, 151, 174), so the suffix is not always a 00k id: the 00k suffix is a newer pattern and the suffix only has to make the name unique. Staging legacy ids (80727, 91372, 90922) have not been matched yet.

### 2d. Create-form defaults (POST job, Accept create-form, parent 4976, subsidiary 2; saves nothing)

- Defaults NetSuite fills: `customForm` 105, `currency` 1 (USA), `autoName` true (`entityId` "Copied From Name": with autoName true the entityId is copied from `companyName`, so we only send `companyName`), `startDate` today, `timeApproval` 1, `allowTime` and `allowExpenses` true, `isInactive` false, `language` en_US, and `custentity_oa_export_to_openair` **false** (so a REST-created job is not pushed to SPP unless we set it).
- Differences from SPP job 756252 that matter: `limitTimeToAssignees` defaults to **true** (756252 has false), which would stop people without an assignment from booking time and expenses to the job, so the build sends false. `currency` defaults to 1 (USD): a GBP or EUR project must send its own currency id (`netsuite.currency.*`).
- No `entityStatus` default and no `jobBillingType` default; the form does not say which fields are required, so the minimum body is a guess until a real save: `companyName`, `parent`, `subsidiary`, plus `externalId`, `startDate`, `currency`, `entityStatus`, `limitTimeToAssignees: false`. The first approved live create in the sandbox settles it.

## 3. Key and idempotency

- **Key: the Salesforce `pse__Proj__c` Id as the NetSuite job `externalId`**: `PUT /services/rest/record/v1/job/eid:<Salesforce project id>` upserts (200 existing, 201 created), as the invoice export does with its Certinia Id. One NetSuite job per Certinia project (to confirm with Eddie, section 8).
- **Resolution order per project (never create when a job can be linked):**
  1. `NetSuite_Project_ID__c` already set: nothing to do (report `UNCHANGED`; optionally verify with `GET job/<id>`).
  2. A job with `externalid = <Salesforce id>` exists (SuiteQL `SELECT id FROM job WHERE externalid = '...'`): write its id back, `LINKED`.
  3. `Legacy_Project_Id__c` set and a job has `custentity_cfs_oaid` equal to it (`SELECT id FROM job WHERE custentity_cfs_oaid = '...'`): write its id back (and set the external id on it so step 2 works next time), `LINKED_LEGACY`. This prevents duplicating SPP-created jobs.
  4. Otherwise create (`PUT eid:`), write the internal id back, `CREATED`.
  More than one match at step 2 or 3 is `AMBIGUOUS_PROJECT_MAPPING`, nothing written.
- **Write back**: `pse__Proj__c.NetSuite_Project_ID__c` = NetSuite internal id, through the existing sys-certinia write path (a new `PATCH /sys-certinia/api/v1/projects/{id}`, same pattern as the status write). The write-back is the commit point; a rerun after a failed write-back finds the job at step 2 and links it, so a retry never creates a second job.
- Optional second field to write: a project sync status/last error on `pse__Proj__c` (does not exist; see section 7).

## 4. Which projects (open question, default proposed)

Proposed selection (property-driven SOQL, blank means off): `NetSuite_Project_ID__c = null AND pse__Is_Billable__c = true AND pse__Stage__c IN ('Planned','In Progress','Active')`, plus any project with `Export_To_NetSuite__c = true` and no NetSuite id. Needs Eddie's answer: should Planned projects (not started, not yet billing) get a job already? Explicit `projectIds` in a request ignore the selection. Completed projects are only created when flagged (migration).

## 5. Job body (to confirm against metadata-catalog/job)

`parent` (the customer, resolved by the existing customer lookup from `pse__Account__c`, subsidiary-aware), `subsidiary`, `currency`, `customForm` (105 unless Coalfire says otherwise), `companyName` and `entityId` (proposed `<Name> -<00k id>` as SPP does, falling back to `<Name> -<pse__Project_ID__c>` when the 00k id is blank; names must be unique), `startDate`, `projectedEndDate`, `status` (map from `pse__Stage__c`, ids from `jobstatus`), `custentity_cfs_oaid` (from `Legacy_Project_Id__c`), `custentity_cfs_serviceordernum`, `custentity_cfs_customerponum` (from `Customer_PO__c`), `custentity_cfs_sfdcopportunityname`, `custentity_cfs_sfdcclosedate`, `custentity_cfs_projectbudget`, `custentity_cfs_projectdivision`, `custentity_oa_project_stage` (each a blank-means-not-sent property), with `custentity_oa_export_to_openair` false, `externalId`. Project manager (`custentity_cfs_oaprojectmanager`, an employee): not sent unless Eddie wants it, because the Certinia manager is a Contact and would need a name or email match to a NetSuite employee.
Subsidiary: from the project company if a mapping exists, else the customer's subsidiary. Currency, class and cost center are on the invoice/journal, not the job, unless the job form requires them.

## 6. Trigger options and flow cost

Current licence use: CLAUDE.md says 3 flows with an event source per deployment (listener, FX scheduler, payment-status scheduler; the brief said 2). A scheduler adds one.

| Option | Flow cost | Pros | Cons |
|---|---|---|---|
| (a) Lazy, inside the invoice export (when the project has no NetSuite id, create it first) | 0 | Nothing extra to schedule | Too late for revenue journals, hours and expenses, which need the job before any invoice; makes the already slow export slower; the invoice then needs a second Certinia read for the project fields |
| (b) On-demand route `POST /prc-project-sync/api/v1/project-syncs` (APIkit spec, like the other prc-* APIs); Salesforce can call it on a schedule or button, as it does for the hourly invoice fallback | 0 (resource flow plus sub-flows) | Runs before activity starts; dry run; no scheduler; callable per project or as a sweep; easy to test in Postman | Something outside Mule must call it (Salesforce scheduled callout or a person) |
| (c) Nightly scheduler in Mule | +1 | Like SPP, no caller needed | Costs a flow; worse than (b) with a Salesforce schedule |

**Recommendation: (b) as the mechanism, plus (a) as an off-by-default safety net** (`netsuite.project.autoCreate=false`) that reuses the same sub-flow, so an invoice for a project nobody synced can still go out once Coalfire turns it on. A Salesforce scheduled job (or Flow) calls (b) nightly: same behaviour as (c), zero charged flows. Build (b) first; (a) is a small additive step after.

## 7. Contract, errors and prerequisites

New spec `prc-project-sync.oas.yaml` (1.0.0), path `/prc-project-sync/api/v1`: `POST /project-syncs` body `{ projectIds?: [id], maxProjects?: 1..100 (default 25), dryRun?: boolean (default true) }`; synchronous `200` with `{ dryRun, results: [{ projectId, projectName, action: CREATED|LINKED|LINKED_LEGACY|UNCHANGED|SKIPPED|REJECTED, netsuiteProjectId, customerNetsuiteId, subsidiary, body (dry run: the job body), error? }] }` (a run is bounded by `maxProjects`, because NetSuite saves are slow; if timeouts appear, switch to the 202 plus poll pattern of `prc-invoice-to-ledger`). `dryRun` defaults to true, as the export's other writers do. Also `PUT /sys-netsuite/api/v1/projects/{externalId}` (upsert job), `GET /sys-netsuite/api/v1/projects/{externalId}`, `GET /sys-certinia/api/v1/projects`, `PATCH /sys-certinia/api/v1/projects/{id}`; each with a resource flow, `tools/check-api-specs.py`, and `info.version` bumps.

Error codes (per project in the result, not retryable unless stated): `MISSING_CUSTOMER_MAPPING` (no NetSuite customer for the Account in the subsidiary; the message says to run the account sync, which is handled elsewhere and is not built here), `AMBIGUOUS_CUSTOMER_MAPPING`, `AMBIGUOUS_PROJECT_MAPPING` (new, 422), `PROJECT_INCOMPLETE` (new, 422: no account, name, start date or subsidiary), `UNMAPPED_COMPANY` (the existing revenue-journal code, 422: company has no subsidiary and the customer's cannot be used), `NETSUITE_REJECTED` (422), `NETSUITE_UNAVAILABLE` (503, retryable), `NETSUITE_AUTH_FAILED`, `CERTINIA_UNAVAILABLE` (503, retryable). Write-back failure after a successful create: `WRITEBACK_FAILED` (new, 500 in the result, retryable; the next run links the job at step 2).

Must exist in Salesforce first: `NetSuite_Project_ID__c` writable by the Mule connected-app user (field-level security), the Account has a NetSuite customer (`custentity_oa_sfa_id`), a company-to-subsidiary mapping for `pse__Company__c` (or rely on the customer's subsidiary), and optionally a sync status/error field on `pse__Proj__c`.
Must exist in NetSuite first: the customer, a role for the M2M integration with create permission on Projects (jobs), the custom entity fields from section 2, the job status ids, the project form (required fields, numbering of Project ID), and a decision on the SPP script behaviour (2.4).

## 8. Questions for Eddie and Ted (start from the call's 8; these are the project-sync ones)

1. One NetSuite project per Certinia project, always? (The call said nothing against it; SPP projects belong to an opportunity product line.)
2. Naming: what should NetSuite Project ID and name look like (SPP pattern, PR-number, or project name)?
3. Which projects get a NetSuite project: billable only? At Planned, or when they start? Closed migrated ones only if flagged?
4. Customer: the NetSuite customer of the Account on the project, in the subsidiary of the project company: correct? Which subsidiary when the project has no company?
5. Status: mapping from Planned / In Progress / Active / Completed to NetSuite project statuses; project manager sent or not.
6. Who owns the OpenAir/SPP id on the NetSuite job and the 00k opportunity-product id: which custentity fields, and should Mule fill them?
7. Does creating a job by REST trigger the SPP integration, and must it?
8. Is lazy creation inside the invoice export acceptable as a safety net (option a), or must an invoice fail without a project (`netsuite.project.required`)?

## 9. Build status (25 Nov 2026)

Built: `prc-project-sync.oas.yaml` 1.0.0 (`POST /project-syncs`), `prc-project-sync.xml`, sys-certinia `GET /projects` and `PATCH /projects/{id}`, sys-netsuite `GET` and `PUT /projects/{externalId}`, `modules/ProjectModel.dwl`, `dwl/pj-*.dwl`, properties `pj.*`, `netsuite.job.*`, `certinia.field.projectLegacyId` and `projectCustomerPo`. Changes to the design while building: a job found by the OpenAir id (LINKED_LEGACY) is linked by writing its id to Certinia only, the NetSuite job is not edited (no external id set on SPP jobs); option (a), lazy creation in the invoice export, is NOT built yet; the project-to-subsidiary map covers only the two staging companies with projects (`mappings/project-company-subsidiary.json`), otherwise the customer's subsidiary is used. Not run: DataWeave, the SOQL, the SuiteQL lookup, the job PUT.

### 9b. Sandbox test results (25 Nov 2026, PR-000091 aHRiW00000001ybWAA, local Studio run)

- Dry run: CREATED with the expected job body. Live run: CREATED, NetSuite job 782889 (external id = Salesforce project Id, parent 441122, subsidiary 2, status 5, start 11/23/2026, end 1/15/2027, currency 1, form 105, limitTimeToAssignees F, custentity_oa_export_to_openair F, custentity_oa_export_err_msg empty). The minimum body was accepted. `NetSuite_Project_ID__c` read back as 782889.
- Rerun with the id set: UNCHANGED. Rerun with the id cleared: LINKED to 782889; one job only (`SELECT id FROM job WHERE externalid = ...` returns one row).
- One 401 (NETSUITE_AUTH_FAILED) on a SuiteQL call, cleared by restarting the app: the cached NetSuite token (50 minute TTL, never discarded after a 401) is the likely cause; not changed.
- Customer 441122 is named "BigID" in NetSuite (job fullname "BigID : Test Bill Estimate001 -PR-000091") although it carries Satori Cyber's Salesforce Account Id: the sandbox Salesforce Account ids on customers are known to be wrong (account re-seed is a separate task).
- Fields the job did not get, because no source or no property: `custentity_oa_project_stage` (SPP jobs use Active), `custentity_cfs_serviceordernum`, `custentity_cfs_sfdcopportunityname`, `custentity_cfs_oaid` and `custentity_cfs_customerponum` (the project has no legacy id or customer PO). Not tested: LINKED_LEGACY, a GBP project, a project with a 00k id.

### 9c. Salesforce button (in /Users/pwills/Documents/CoalFire/sf/coalfire, not deployed when written)

Quick action "Send to NetSuite" on `pse__Proj__c` -> screen flow `Send_Project_To_NetSuite` -> Apex `CertiniaProjectSync` (POST /project-syncs, dryRun false, one project) -> named credential `Mule_Integration_API` (host-only URL, set after deploy; the API path is in each Apex endpoint; the invoice export class `CertiniaInvoiceExport` uses it too; same external credential `Certinia_Invoice_API` and shared secret as before). The result is synchronous and shown on the last screen; the outcome is also written to the new project fields `NetSuite_Sync_Status__c` (Synced / Error), `NetSuite_Sync_Error__c`, `NetSuite_Last_Sync__c`. Permission set `Certinia_Project_Sync` gives the class, flow, external credential principal and the field access. Not built: the nightly sweep and an on-save trigger.

## 9a. Original build plan

Sys-netsuite job lookup and upsert sub-flows (reusing the customer lookup and token), sys-certinia project read and write-back, `prc-project-sync.xml` (resource flow plus sub-flows, no new event source), `dwl/pj-*.dwl`, `ErrorMap.dwl` codes, specs, `pj.*` and `netsuite.field.job*` properties in dev and uat, dry run in Postman, then a small approved live creation in the sandbox (for example PR-000091 and PR-000079) with SuiteQL and Salesforce read-back.

## Not verified offline

Everything about the NetSuite job (fields, required fields, status ids, SPP scripts), whether a REST created job needs a form, and whether the staging customers for these projects exist in the NetSuite sandbox.

## 10. Creating a missing NetSuite customer (drafted 4 Dec 2026, not yet run)

**Why.** OpenAir/SPP exports its customers to NetSuite (the SPP opportunity sync creates the OpenAir customer with `export_customer_to_ns__c=1`). With SPP retired nothing else creates them, so a project whose Account has no NetSuite customer would stay `REJECTED` with `MISSING_CUSTOMER_MAPPING` for ever. The project sync is the first place that needs the customer (the job `parent`), so it creates it.

**Behaviour.** `prc-customer-ensure-subflow` (`prc-customer-ensure.xml`, no event source, called with `flow-ref`) looks the customer up exactly as before (`custentity_oa_sfa_id`, 15 character prefix, subsidiary-aware). Only when **no customer in any subsidiary** carries the Account Id, and `netsuite.customer.autoCreate` is `true`, it:
1. reads the Salesforce Account (`sys-certinia-read-account-subflow`: Name, billing street/city/postal code, state and country codes, Phone, optional email field);
2. builds the NetSuite customer (`modules/CustomerModel.dwl`, `dwl/netsuite-customer-body.dwl`): `companyName`, `isPerson` false, `subsidiary` (project company mapping, else `netsuite.customer.defaultSubsidiary`), `currency` (the project's), the Salesforce Account Id in `custentity_oa_sfa_id`, a default billing and shipping address, and the optional `customForm`, `category`, `terms`, `entityStatus` (blank = not sent);
3. upserts it with `PUT /customer/eid:<Salesforce Account Id>` (`sys-netsuite-upsert-customer-subflow`, one retry after a 401), reads it back, and uses its id as the job `parent`.
The result shows `customerAction` FOUND / CREATED / WOULD_CREATE; a dry run creates nothing and returns the body in `customerBody`. A customer that exists only in **another** subsidiary is still rejected (Coalfire Controls has its own "(CC)" customer records; whether to add one per subsidiary, and how to name it, is a business decision, not built).

**Safety.** `autoCreate` defaults to `false` in every environment, so nothing changes until it is switched on. The external id makes a repeat create harmless (same Account, same record). New error: `CUSTOMER_INCOMPLETE` (422: no Account name, no subsidiary, or Account not found); NetSuite refusals come back as `NETSUITE_REJECTED` with NetSuite's detail.

**Before switching it on (sandbox, in this order).**
1. SuiteQL a handful of customers that OpenAir exported (for example `SELECT id, companyname, subsidiary, currency, terms, category, entitystatus, custentity_oa_sfa_id FROM customer WHERE custentity_oa_sfa_id IS NOT NULL FETCH FIRST 10 ROWS ONLY`) and copy their form, category, terms and status ids into `netsuite.customer.*`.
2. `GET /services/rest/record/v1/customer` with `Accept: application/vnd.oracle.resource+json; type=create-form` for the required fields (saves nothing).
3. Confirm with Eddie: does anything else (an SPP script, a workflow) fire on a REST-created customer; which Account email field replaces the opportunity's `Bill_To_Email__c` (`certinia.field.accountEmail`); is the Account Id a safe external id (Coalfire's existing external ids are QuickBooks-style).
4. Dry run a project whose Account has no customer, then one live create on a throwaway Account.

**Invoice export.** Not wired. `prc-customer-ensure-subflow` takes `customerLookupId`, `customerSubsidiaryId`, `customerCurrency` and `customerDryRun`, so the invoice export can call it later behind its own switch. See the recommendation in the 4 Dec 2026 thread: the project sync creates, the invoice export keeps rejecting unless the Account has no project.

**What customer 4795 shows (sandbox, 4 Dec 2026; a 2016 record, so it is a hint, not the template).** `custentity_oa_sfa_id` holds the 18 character Salesforce Account Id (so the Certinia lookup key is right for it), `custentity_cfs_oaid` the OpenAir customer id, `custentity_cfs_qbexternalidcust` a QuickBooks id (this record predates SPP), `custentity_oa_export_to_openair` is true, `customForm` 72 "CFS Customer Form - Contract Renewals", `entityStatus` 13 "CUSTOMER-Closed Won", `terms` 7 "Net 45" (set per client, so not a default), no `category`, `taxable` true, `taxItem` 418 AVATAX, `currency` 1, `subsidiary` 2. A new customer is created with `custentity_oa_export_to_openair` false (property `netsuite.customer.openAirExportField`) so NetSuite does not push it to a retired OpenAir. Still to learn from recently created customers: the usual form, terms and status, and any custom field the form requires.

**What the create form shows (POST /customer, `Accept: application/vnd.oracle.resource+json; type=create-form`, subsidiary 2, 4 Dec 2026).** NetSuite already defaults: `customForm` 72 (CFS Customer Form - Contract Renewals), `entityStatus` 13 (CUSTOMER-Closed Won), `currency` 1, `taxable` true, `autoName` true (entityId copied from `companyName`), `custentity_oa_export_to_openair` false, language en_US, `monthlyClosing` 31. So the minimum body is `companyName` and `subsidiary`; `customForm` and `entityStatus` stay blank in config. **Not defaulted:** `terms` (set per client; undecided), `taxItem` (existing customers carry 418 AVATAX; sent from `netsuite.customer.taxItem`), `category`. **To clear with Eddie:** the new fields `custentity_sw_awa_created_by` (set to the API user) and `custentity_sw_awa_approval_status` (default "Not Submitted") belong to an approval workflow: does a new customer need approval before it can be invoiced, and who approves? **Name collisions:** `entityId` is copied from the company name; customers without `custentity_oa_sfa_id` (about 26%) and the Controls "(CC)" records show that same-name customers matter. Before creating, check for an existing customer with the same name and no Account Id and reject it as a probable match for `tools/match-ns-customers.py` rather than create a duplicate (not built).

### 10b. SPP customer fields added to the create (15 Dec 2026, not run against the sandbox)

The NetSuite customers SPP synced carry these fields (SPP "Clients (Customers)" mapping), so a customer created by Mule gets them too. Each is sent only when its `netsuite.customer.*` field name is set and the Account holds a value; the code is `modules/CustomerModel.dwl`.

| NetSuite field | Salesforce source (staging, 2026-12-15) | Notes |
|---|---|---|
| `companyName`, `addressbook` addr1, city, state, zip, country, `currency`, `subsidiary`, `custentity_oa_sfa_id`, `email` | Account Name, Billing address, project company, Account Id | Already built. |
| addr2 | `BillingStreet` lines after the first (joined with a space) | New. |
| `terms` | `NEO_Terms__c` (Net 15, 30, 45, 60; set on 3,249 of 23,526 Accounts) | New. `netsuite.customer.termIds` maps the label to the NetSuite term id (Net 45 = 7); `netsuite.customer.terms` is the fallback. |
| `custentity_cfs_clientindustry` | `Client_Industry__c` (13,006 Accounts) | New. The NetSuite field holds 25 characters (existing values are cut: "Software Products & Servi"), so the value is cut to 25. |
| `custentity_cust_phone` | `Phone` | New, in addition to the standard phone. |
| `custentity_oa_export_to_openair` | constant | SPP sent true. OpenAir is retired, so Mule sends **false**. |
| `custentity_cfs_qbexternalidcust` (QuickBooks id) | none found | Property `certinia.field.accountQbExternalId` is blank; set it when a source exists. |
| `custentity_cfs_oaid` (OpenAir customer id) | none found (`Account_Number__c` holds the Account Id, `OA_Client_Owner_ID__c` is the owner) | Property `certinia.field.accountOpenAirId` is blank. A new customer has no OpenAir id. |
| `customForm` (72) | none | `netsuite.customer.customForm` is blank = the NetSuite default (72 in the sandbox). |
