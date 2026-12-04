# Named Credential for the Emburse import (CRTN-234/245)

The Emburse import console calls Mule through the **shared Mule gateway credential** that the Certinia / NetSuite integration already uses. There is no Emburse-specific Named Credential or External Credential. This file contains no secret value.

| Item | Name | Owner |
|---|---|---|
| Named Credential | `Mule_Integration_API` (URL: the Mule gateway host; header `X-APIM-ID` from the External Credential) | Architect |
| External Credential | `Certinia_Invoice_API` (parameter `XApimId`) | Architect |
| Principal | `Certinia_Invoice_API-NamedPrincipal` | Architect |

The Apex classes call `callout:Mule_Integration_API` plus the path in `Emburse_Import_Setting.Default.Mule_Path__c` (default `/prc-expense-import/api/v1/expense-imports`). They never set `X-APIM-ID`. One gateway and one secret serve every API; the API is chosen by the path, so a new system does not need a new credential.

## Principal access
Principal access is checked for the user who runs the Apex, which is not always the person who clicks:
- The console user runs the callout and poller queueables.
- The **scheduled job runs as the user who scheduled it**.

The principal `Certinia_Invoice_API-NamedPrincipal` is enabled in the permission sets `Emburse_Certinia_Integration`, `Emburse_Expense_Console_Admin` and `Emburse_Expense_Console_Operator`, so anyone who holds one of them (and the scheduling user) can call Mule. The two managed sets `Mulesoft_Integration_PS` and `Mulesoft_Certinia_Integration_PS` carry the same principal (`manual-deploy/manifest/extcred-access/`).

## Check, without sending data
- Run a **dry run** from the console: no write reaches Certinia. A `FAILED` run with `HTTP 401` means the header or the principal access is wrong. A `FAILED` run with `CalloutException` and "Unauthorized endpoint" means the Named Credential name or the permission set mapping is wrong. A 404 from the callout means the credential works and the path is wrong.
- Rotating the secret: change the principal parameter in Setup and the Mule `apim.sharedSecret` together. It then applies to every integration that uses the gateway.
- Each org (staging, production) has its own Named Credential URL and secret, set by the architect.

## Retired (2026-12-04)
The Named Credential `Emburse_Mule`, the External Credential `Emburse_Mule_EC` and its principal `Emburse_Mule_Principal` are replaced by the shared credential above. Delete them in each org after the permission sets are deployed and a dry run passes.
