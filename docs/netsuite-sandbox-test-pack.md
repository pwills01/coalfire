# NetSuite sandbox test pack

Everything here runs against the **sandbox** (`1094088-sb1`). `{{host}}` = `https://1094088-sb1.suitetalk.api.netsuite.com`,
`{{app}}` = `http://localhost:8081`. NetSuite calls use the bearer token from `tools/netsuite-token.sh`;
app calls use header `X-APIM-ID`.

SuiteQL: `POST {{host}}/services/rest/query/v1/suiteql`, header `Prefer: transient`, body `{ "q": "..." }`.

## A. Read-only checks (safe, run first)

1. **Customer link (done).** NetSuite customer external IDs are QuickBooks-style (`QBE002`), not Salesforce Account Ids.
   The Salesforce Account Id is in the custom field `custentity_oa_sfa_id` (5,503 customers; customer 4795 holds
   `0013000000C2ASiAAN`, the Salesforce.com, Inc. Account in staging). The app now finds customers with
   `SELECT id FROM customer WHERE custentity_oa_sfa_id = '<account id>'`.
   Optional: `SELECT COUNT(*) FROM customer WHERE isinactive = 'F'` to compare coverage.
   **Test the new lookup through the app (restart it first):**
   `GET {{app}}/sys-netsuite/api/v1/customers/0013000000C2ASiAAN` with `X-APIM-ID`. Expect `netsuiteCustomerId` 4795, subsidiary 2.
   An unknown id such as `0013000000AAAAAAAA` should return 404 NOT_FOUND.

2. **Item coverage for the Certinia test products** (staging invoice lines use these 7):
   `SELECT id, itemid, externalid FROM item WHERE externalid IN ('01tiW000000jxKAQAY','01tiW000000jxK9QAI','01tiW000000jwCeQAI','01t32000004XmqfAAC','01tiW000000jxB7QAI','01tiW000000jwRIQAY','01tiW000000jxB8QAI')`
   Overall: `SELECT COUNT(*) FROM item WHERE externalid IS NOT NULL` versus `SELECT COUNT(*) FROM item WHERE isinactive = 'F'`.

3. **Currency ids** (our GBP=2, EUR=4 are guesses): `SELECT id, symbol, name FROM currency`

4. **Terms ids** (we send terms by name; NetSuite wants an id; Net 60 is 3): `SELECT id, name FROM term`

5. **Fields we send that were not visible on the sample invoice** (empty custom fields are omitted from reads):
   `GET {{host}}/services/rest/record/v1/metadata-catalog/invoice`, header `Accept: application/schema+json`.
   Search the result for `custbody_cfs_sosrvordernum`, `custcol_spp_po`, `custcol_ava_udf1`, `custcol_certinia_line_id`.
   Anything missing there will make the upsert fail with an unknown-field error.

## B. First real upsert, through the app (writes to the sandbox only)

Use the Salesforce Account Id of customer 4795 (below) and one of the item external IDs from the A2/earlier list
(`01tUR00000AGPsjYAH` is NetSuite item 428). Use a number that cannot collide with SPP's MONYY#### numbers.

`PUT {{app}}/sys-netsuite/api/v1/invoices/CERTTEST-INV-0001` with `X-APIM-ID`:

```json
{
  "documentNumber": "CERTTEST0001",
  "customerExternalId": "0013000000C2ASiAAN",
  "subsidiary": "2",
  "currency": "USD",
  "tranDate": "2026-11-13",
  "dueDate": "2027-01-12",
  "purchaseOrderNumber": "CERT-TEST-PO",
  "memo": "Certinia integration sandbox test",
  "totalAmount": 100.00,
  "lines": [
    {
      "externalLineId": "CERTTEST-L1",
      "description": "Sandbox test line",
      "productId": "01tUR00000AGPsjYAH",
      "productName": "AI Security Engineering",
      "quantity": 1,
      "rate": 100.00,
      "amount": 100.00,
      "class": "428",
      "location": "21",
      "taxCode": "418"
    }
  ]
}
```

Expected: **201** with the NetSuite id, `tranId` and totals. Send the same request again: expect **200** (update) with the **same** totals and exactly one line in `tax.lines` (the app sends `replace=item` on updates; without it NetSuite appends lines and the total doubles).
If it fails, send the response. The likely first failures, and what each means:
- *ship-to / shipGroup errors*: form 150 is multi-ship and needs ship-to data. Fallback: a simpler invoice form id.
- *invalid reference* on `entity` or `item`: the customer lookup (A1) or the item external id (A2) is wrong.
- *class required*: pass `class` per line (included above).
- *unknown field* `custcol_certinia_line_id`, `custbody_cfs_sosrvordernum`, `custcol_spp_po`, `custcol_ava_udf1`: create the field or drop it from the mapping.

Credit memo: same body to `PUT {{app}}/sys-netsuite/api/v1/credit-notes/CERTTEST-CN-0001` (form 128), optionally with
`"appliesToInvoiceExternalId": "CERTTEST-INV-0001"`.

## B2. Item lookup tests (through the app, restart first)

The app resolves each line's NetSuite item in this order: `netsuiteItemId` if supplied, the Salesforce custom metadata type `Item_Mapping__mdt`
(active rows: product id first, then component), the product's own external id, then the Offering Component name equal to a NetSuite item name.
Nothing matched rejects the document with **422 MISSING_ITEM_MAPPING** and a message naming the lines.
Use the B body and change only the line's `productId` / `productComponent`:

| Test | productId | productComponent | Expect |
|---|---|---|---|
| Own external id | `01tUR00000AGPsjYAH` | (none) | resolves to item 428 (AI Security Engineering) |
| Component name | `01tiW000000FAKE000` | `SOC 2 Type 2 Examination` | resolves to item 617 |
| Override table | `01tiW000000FAKE000` | `HITRUST Control Re-Testing` | resolves to item 517 (from the `HITRUST Control Re-Testing` Item Mapping row) |
| Product override | `01tiW000000jxKAQAY` | `Business Impact Planning Services` | resolves to item 428 (from the TEST ONLY Item Mapping row) |
| No match | `01tiW000000FAKE000` | `Nonexistent Component` | 422 `MISSING_ITEM_MAPPING` naming the product |
| Live edit | change the HITRUST row's NetSuite Item Id in Salesforce | `HITRUST Control Re-Testing` | new item after at most 10 minutes, no restart |

The NetSuite item list is cached for 60 minutes (restart the app or wait after changing items in NetSuite). The Item Mapping rows are cached for 10 minutes. Prerequisite: `Item_Mapping__mdt` and its rows deployed to the staging org (`salesforce/force-app/main/default`).

## C. Clean up

Delete the test records in the sandbox when done (UI, or `DELETE {{host}}/services/rest/record/v1/invoice/eid:CERTTEST-INV-0001`
and `.../creditMemo/eid:CERTTEST-CN-0001`).
