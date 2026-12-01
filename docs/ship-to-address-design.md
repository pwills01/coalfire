# Ship-to address: Project PO address to the NetSuite invoice line (design)

Gets the customer PO's ship-to address onto each NetSuite invoice line, so the Avalara call that NetSuite makes on save taxes the right address. Follows Ted Poulos's 23 Nov 2026 design (notes folder: `teds-design-nov23.md`; the paste ends mid-sentence at step 6). Status: **Mule side built and verified (28 Nov 2026: dry run, then a real sandbox export of SIN000021 taxed at the PO address). Salesforce flow changes are Ted's.** Contracts touched: `prc-invoice-to-ledger`, `sys-certinia-api`, `sys-netsuite-api` (versions below).

Ted's steps: (1) a user enters a PO Address on the Project; (2) a Flow maps it to the Milestones; (3) a user may edit the Milestone address; (4) the Milestone address maps to the Billing Event Item; (5) the Billing Event Item address maps to the Certinia invoice line address; (6) the invoice line address maps to the NetSuite invoice line. Fallback: no PO address, then the customer account's default shipping address.

## What discovery found (staging `cf-staging`, NetSuite sandbox, 28 Nov 2026)

Full evidence: `ship-to-discovery.md` in the session notes folder.

| Ted step | What exists today | Gap |
|---|---|---|
| 1 Project | `pse__Proj__c.PO_Address__c` (compound), `Customer_PO__c`. Formulas `Street/City/State/Zip/Country_Address_Formula__c` = PO address, else the Account shipping address. 2 of 61 projects have a PO address. | None. The Account fallback is already in the formulas. |
| 2 Project to Milestone | Flow `PSA_Milestone_Address_Update` (after save, **create only**) copies the five formulas to `pse__Milestone__c.Address__*`. | Fixed by Ted: version 8 (active 29 Nov 2026, 21:58 UTC) takes the state from `State_Address_Formula__c`; verified 30 Nov with a new test milestone (state NY). Milestones created before it (for example Milestone Address Test 2 to 5) still have no state. A later Project edit does not reach existing milestones (kept: step 3 lets users edit the Milestone). |
| 3 Milestone edit | `Address__*` is editable. | Field permission is a Salesforce admin decision. |
| 4 Milestone to Billing Event Item | `pse__Billing_Event_Item__c.Address__*` exists; `Address_Formula__c` reads the milestone. 1 of 33 items has an address. | **No flow fills it.** |
| 5 Billing Event Item to invoice line | Flow `Certinia_Sales_Invoice_Line_Item_Address_Update` (after save, create) fills `c2g__codaInvoiceLineItem__c.Address__*` from the **Milestone** (or the Timecard Split when there is no milestone). 4 of 27 lines have an address. | It skips the Billing Event Item, so it ignores step 4 and any address set on the item. |
| 5 credit note | `c2g__codaCreditNoteLineItem__c` has no address fields and no flow. | By design (below) the credit note takes the address of the invoice line it credits. |
| 6 NetSuite | App reads and sends no address (`CertiniaModel.dwl` queries none; `NetSuiteModel.dwl` sends none). The specs already define `shipTo` (document) and `shipToAddress` (line) but nothing fills them. | The Mule work. |

NetSuite findings (read and four throwaway sandbox invoices, all deleted):

- Form 150 is multi-ship. The line has `shipAddress` (a reference to an address record) and `shipGroup`. The ship group's `destinationAddress` is read only text.
- Today, with no address sent, NetSuite puts the customer's **default shipping address** on the line (SIN000016: BigID, New York, tax 8.88%).
- **Sending only the legacy OpenAir columns on the line is enough.** `custcol_pro_addr1`, `custcol_pro_addr2`, `custcol_pro_city`, `custcol_pro_state`, `custcol_pro_zip`, `custcol_pro_country` made NetSuite create a transaction-only "(Custom)" line address (like sample invoice 4478044) and Avalara taxed it: Bellevue WA 98006 gave 103.00 on 1,000.00 = 10.3% (the rate SIN000008 had; its NetSuite invoice has since been deleted, so that was not re-read). Nothing is created in the customer's address book and the customer record is not touched.
- **NetSuite never blocks or warns on a bad address.** Parts that are missing are filled silently from the customer default: street only ("345 Park Ave") saved and was taxed on a mixed address (New York 10011, 8.88%). A zip that does not exist (00000) saved and Avalara still used the city and state (10.3%).
- **Known limit:** the default address's second line leaks in when the PO address has none (BigID "5th Floor" appeared on a Bellevue street). Sending an empty string or a single space does not clear it (NetSuite treats both as empty). Tax is not affected (the rate comes from city, state and zip); the printed ship-to is. Accepted. The untested alternative is the header `shipOverride` or `shippingAddress`, which does not fit a per-line design.

## Decisions (Ted's design plus the assumptions in this document)

| Question | Decision | Source |
|---|---|---|
| Granularity | One address per **line**, copied Project to Milestone to Billing Event Item to line. A Milestone may differ from its Project (user edit, step 3). | Ted |
| Where does Mule read it | From the invoice line's `Address__*` fields (step 5). It does not look at the Project, Milestone or Billing Event Item. | Ted |
| NetSuite shape | The six `custcol_pro_*` line columns, an inline address, no address book, no `shipAddress` reference. | Sandbox test |
| Nothing or a partial address | Send **no** address columns at all, so NetSuite uses the customer default, and return a warning. Never send a partial address (it would be completed silently and taxed on a mixed address). | Test 2 |
| Complete means | Street, city, state, postal code, country all non-blank. Country defaults to `US` only when the state is a US state code. | Recommended |
| Warning, not reject | The export is never blocked by the ship-to. It is a document warning (the existing `warnings` array), also on a dry run. | Recommended (finance has not said otherwise) |
| Credit notes | A credit note line sends the address of the invoice line it credits (`ffpsai__SalesInvoiceLineItem__r.Address__*`, the path the project lookup already uses). No new credit note fields. | Recommended |
| Fallback who is told | Two layers. In Salesforce the Project formulas already fall back to the Account shipping address, so most lines carry an address. If a line still has none, NetSuite uses the customer default and the export result says so (`SHIP_TO_MISSING`). The result does not say whether an address came from the PO or the Account fallback, because the line does not record that. | Discovery |
| Flow fixes in scope | Yes: the new Billing Event Item flow (state bug already fixed by Ted), the line flow reading the Billing Event Item. Each deploy to `coalfire-staging` only after the user approves it. | Recommended |

## Data path, field by field

| Hop | Source field | Target field | Who fills it |
|---|---|---|---|
| Project | `PO_Address__Street/City/StateCode/PostalCode/CountryCode__s` | (same) | User |
| Project fallback | `*_Address_Formula__c` (PO address, else Account `Shipping*`) | formula | Salesforce formula (exists) |
| Project to Milestone | `*_Address_Formula__c` | `pse__Milestone__c.Address__Street/City/StateCode/PostalCode/CountryCode__s` | Flow `PSA_Milestone_Address_Update` (exists; state fixed in version 8) |
| Milestone edit | | the same Milestone fields | User with field permission |
| Milestone to Billing Event Item | `pse__Milestone__r.Address__*` | `pse__Billing_Event_Item__c.Address__*` | **New flow** (create) |
| Billing Event Item to line | `ffpsai__BillingEventItem__r.Address__*` (Timecard Split branch kept) | `c2g__codaInvoiceLineItem__c.Address__*` | Flow `Certinia_Sales_Invoice_Line_Item_Address_Update` (**change source**) |
| Line to canonical | `Address__Street/City/StateCode/PostalCode/CountryCode__s` | `lines[].shipToAddress {line1,line2,city,state,postalCode,country}` | Mule (`CertiniaModel.dwl`) |
| Canonical to NetSuite | `shipToAddress` | `custcol_pro_addr1`, `custcol_pro_addr2`, `custcol_pro_city`, `custcol_pro_state`, `custcol_pro_zip`, `custcol_pro_country` | Mule (`NetSuiteModel.dwl`) |
| Credit note line | credited invoice line's `Address__*` | same six columns | Mule |

The Street field is a multi-line textarea: the first line becomes `line1`, the remaining lines joined with a space become `line2`. `line2` is sent only when it is not blank (see the known limit above).

## Salesforce changes (owned by Ted, not by this project)

Decision 28 Nov 2026: the Flow work is Ted's responsibility and he will facilitate it. This project makes no Salesforce metadata changes and deploys nothing. What Ted needs to know (verified in staging, 28 Nov):

- Milestone flow `PSA Milestone Address Update`: version 8 (29 Nov) fixed the state, which used to be copied from the Milestone's own empty `Address__StateCode__s`. Milestones created earlier (for example Milestone Address Test 2 to 5) still have no state and give `SHIP_TO_INCOMPLETE` until edited or recreated. The Timecard Split flow `PSA Timecard Split Address Update` (version 2) already took the state from the Project formula.
- Step 4 (Milestone to Billing Event Item) has no flow: `pse__Billing_Event_Item__c.Address__*` stays empty.
- Step 5 flow `Certinia Sales Invoice Line Item Address Update` copies from the Milestone, not from the Billing Event Item (it ignores step 4).
- The app only reads the invoice line's `Address__*`. Until the flows deliver all five parts (street, city, state, zip, country) to the line, lines go to NetSuite with the customer's default shipping address and a warning.

Original proposal, kept for reference:


1. ~~Fix `PSA_Milestone_Address_Update` state~~ Done by Ted (version 8, 29 Nov 2026). Remaining: the new Billing Event Item flow and the line flow reading the Billing Event Item (per Ted's 23 Nov list only; his Jira text does not need them, see Risks).
2. New record-triggered flow on `pse__Billing_Event_Item__c` (after save, create, and when `pse__Milestone__c` changes): when `pse__Milestone__c` is not null, copy the five `Address__*` fields from the Milestone. Retrieve the existing flows into the SFDX project first so changes are reviewed as a diff; the flow metadata in the project is not currently there (only `Send_Invoice_To_NetSuite` and `Send_Project_To_NetSuite`).
3. Change `Certinia_Sales_Invoice_Line_Item_Address_Update`: the milestone branch reads `ffpsai__BillingEventItem__r.Address__*` (step 5). If the item has none, fall back to the milestone address so lines of items created before the new flow still work. The Timecard Split branch is unchanged.
4. No new fields. No credit note line fields. No Account fields (there is no default-shipping flag; the Account fallback is `ShippingStreet` and the related Shipping fields, already used by the Project formulas).
5. Permission: `Mulesoft_Integration_PS` must read the line `Address__*` fields (and the credited invoice line's, same object). Add them in the SFDX project if the permission set does not have them.
6. Existing staging data is not back-filled. Test records are created or edited by hand.

## Mule changes (small, additive; each file re-read right before editing)

- `modules/CertiniaModel.dwl`: add the five `Address__*` fields to `lineFields` (invoice lines directly, and for credit note lines `ffpsai__SalesInvoiceLineItem__r.Address__*`, the existing credit note base); `toLine` builds `shipToAddress`. A new property `certinia.field.lineAddressPrefix` (default `Address__`, blank = not read) keeps the field name out of the code.
- `dwl/prc-to-netsuite.dwl`: pass `shipToAddress` through as `lines[].shipToAddress`.
- `modules/NetSuiteModel.dwl` `toLine`: add `opt(...)` entries for the six `custcol_pro_*` columns, only when the address is complete. New props `lineShipAddr1`, `lineShipAddr2`, `lineShipCity`, `lineShipState`, `lineShipZip`, `lineShipCountry` (blank = not sent, like the other line columns; `netsuite-props.dwl` and `NetSuiteModel.dwl` header comment).
- `modules/LineWarnings.dwl`: `SHIP_TO_MISSING` (the line has no address, NetSuite will use the customer default) and `SHIP_TO_INCOMPLETE` (some parts are present; the address is not sent). Both are line-level entries in the existing `warnings` array, so `ErrorMap.dwl` does not change (no new error or HTTP status). Both appear on a dry run.
- Config (`dev.config.yaml`, `uat.config.yaml`): `certinia.field.lineAddressPrefix: "Address__"`; `netsuite.field.lineShipAddr1: "custcol_pro_addr1"` and the other five; `netsuite.shipTo.enabled: true` (a kill switch for sending; the warnings follow `certinia.field.lineAddressPrefix`, blank = addresses not read and no warnings). Production does not have these OpenAir columns checked yet: confirm `custcol_pro_*` exist in production before go-live, as was done for `custcol_spp_po` (the production go-live runbook gets one line).
- `prc-invoice-to-ledger.xml` and the flows: no change. Warnings already travel in the document result and the dry run output.
- The existing exports do not change except for the six line columns. Document-level `shipTo` stays unused (the multi-ship invoice has no header ship-to).

## Spec updates (same change as the code; `python3 tools/check-api-specs.py` after)

| Spec | Change | `info.version` |
|---|---|---|
| `sys-certinia-api.oas.yaml` | `SalesDocumentLine.shipToAddress` with `x-certinia-field` (invoice line `Address__*`, credit note line via the credited invoice line); note that document-level `shipTo` is not read. | minor |
| `sys-netsuite-api.oas.yaml` | `shipToAddress` gets the six `custcol_pro_*` as `x-netsuite-field`, the complete-or-nothing rule, the second-line limit, and the finding that NetSuite never rejects an address. | minor |
| `prc-invoice-to-ledger.oas.yaml` | `SHIP_TO_MISSING` and `SHIP_TO_INCOMPLETE` in the `warnings` description. | minor |

No route, header or error code changes, so `api-resources.xml` and `ErrorMap.dwl` are not touched.

## Test plan

1. **Salesforce (staging, after each approved deploy):** edit a Project PO address, create a Milestone, check the Milestone state equals the Project's; create a Billing Event Item, check it copies; generate an invoice line, check it copies from the item. A Project with no PO address gives the Account shipping address. A hand-edited Milestone address (step 3) reaches the line.
2. **Dry run** (`dryRun` default) of existing staging data, in Postman: SIN000021 and SIN000022 (Satori, 100 Main Street, New York City, NY 10001) send the six columns; SIN000027 and SIN000028 (Domo, Miami FL 94000: the zip is a test value) send them; a line with no address returns `SHIP_TO_MISSING` and no columns; a street-only address (Test Milestone, "345 Park Ave") returns `SHIP_TO_INCOMPLETE` and no columns. A credit note (SCR000000 or SCR000001) shows the credited invoice line's address.
3. **Review point:** the user reviews the dry run output and approves before any write.
4. **One real export** to the sandbox of an unsent invoice with a PO address (for example SIN000021), then a read-back of the NetSuite invoice: the six `custcol_pro_*` values, line `shipAddress` "(Custom)", `shipGroup` destination, tax rate against the same address taxed on its own, `custbody_avalara_status` Processed. Compare with the tax the customer default would have given.
5. **Regression:** an invoice with no addresses anywhere exports exactly as SIN000016 did (customer default, same tax); warnings only.

## Risks and open items

- **Second line leak** (above): documented limitation.
- **Production columns:** `custcol_pro_*` exist in the sandbox; production unverified (blank properties would stop them being sent, so a missing column cannot break an export).
- **Address quality:** the Salesforce data is test data (for example Miami with zip 94000). Avalara uses the city and state when the zip is wrong, so tax can be right with a bad zip; the warning logic only checks that the parts are present, not that they are valid.
- **The two sources of truth:** NetSuite users can still edit the line address by hand; a re-export is not designed here.
- **Not verified offline:** DataWeave was not run offline. The dry run in Postman is the first real execution.
- **Two descriptions from Ted:** his 23 Nov list maps the Milestone address into a Billing Event Item address field and then to the line; his Jira text says the Milestone or Timecard Split is carried through the Billing Event Item (which is what the line flow does today). The Mule app reads only the line, so either works; Ted decides whether the Billing Event Item flow is needed.
- **Different addresses on one invoice:** the Jira expects one Avalara call per address. Tested with one line only; a two-line invoice with different addresses is untested.
- **Credit notes:** not in the Jira; this design uses the credited invoice line's address. To be confirmed with Ted.
- **Fallback source:** the Jira falls back to the Salesforce Account shipping address; a line with no address falls back in NetSuite to the customer default shipping address, which matches only while the account sync keeps it current.
