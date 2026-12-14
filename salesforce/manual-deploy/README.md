# manual-deploy: Salesforce items that are NOT part of a normal deploy

CRTN-234/245 (Emburse expense import). These files are kept in git so the whole Salesforce side is visible, but they sit
outside `force-app/` on purpose: **never deploy this folder as a whole.** A metadata deploy of a profile or a permission
set replaces it, and the managed Certinia permission sets cannot be edited by deploy at all.

Everything in `../force-app` and `../manifest/package-*.xml` is the normal, deployable source (see
`../NAMED-CREDENTIAL-SETUP.md` for the Named and External Credential set-up).

| Item | What it is | How to use it |
|---|---|---|
| `profiles/Admin.profile-meta.xml` | Partial Admin profile stub from the project | Reference only. Do not deploy. |
| `manifest/admin-fls/` | Field-level access on the new `Emburse_*` fields for the Admin profile (partial profile) | Deploy only with a check-only run first, then re-retrieve the profile and diff. Needed after every new field. |
| `manifest/extcred-access/` | Principal access to the shared Mule credential (`Certinia_Invoice_API-NamedPrincipal`) on the two Mulesoft integration permission sets (the retired Emburse principal is removed) | Same rule: check-only, deploy, re-retrieve, diff. |
| `manifest/layout-action/` | Expense Report layout with the Import quick action | Same rule. |
| `manifest/milestone-layout/` | `pse__Milestone__c-FFX PSA Milestone Layout` (the layout of 39 profiles; the Lightning page `Coalfire_Milestone_Record_Page` follows it) with ONE added action: quick action `pse__Milestone__c.Emburse_Project_Sync` after RevertBilling (CRTN-265/246) | Deploy the quick action first (`manifest/package-crtn234-milestone.xml`). Then: re-retrieve the layout fresh right before the deploy (Ted Poulos edited it 2026-12-07), diff it against this file (only the one action and the two sort orders after it may differ), check-only, deploy, re-retrieve, diff again. |
| `manifest/destructive/` | Destructive manifests used to remove retired test components | Staging clean-up only. Never run against another org without review. |
| `manifest/security-2026-12-01.xml` | Manifest for the CRTN-327 security framework (not signed off) | Do not use until CRTN-327 is released. |
| `managed-permissionsets/FFX_FF_PSA_*` | Retrieved copies of Certinia managed permission sets | Reference only. Managed sets are edited in the org by hand (for example to add the console tab). |
| `forceignore.reference` | The `.forceignore` used locally | Not active here. Copy it to `salesforce/.forceignore` only if the team agrees. |

Order for a new org: normal manifest first (`../manifest/package-crtn234-all.xml`), then the items above that apply, each
check-only first. No secrets are stored in this repo: the integration secret lives in the External Credential.
