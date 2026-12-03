# Named Credential and External Credential for the Emburse import (CRTN-234/245)

Created by the developer in Setup, in each org (staging first). **Not in source control and not in `manifest/package-sf-batch1.xml`**, because the External Credential holds a secret. This file contains no value. Menu names follow the current Setup UI and were not verified against the target org.

The Apex classes call `callout:Emburse_Mule` plus the path in `Emburse_Import_Setting.Default.Mule_Path__c` (default `/prc-expense-import/api/v1/expense-imports`). They never set `X-APIM-ID`; if the header is missing in a callout, Mule answers 401 and the Run ends `FAILED` with `Mule returned HTTP 401.`

## 1. External Credential (Setup, Named Credentials, External Credentials tab)
1. New External Credential. Label `Emburse Mule`, name `Emburse_Mule_EC` (any name; use it in the header formula below).
2. Authentication protocol: the one that allows custom headers without OAuth (No Authentication, or Custom if your org needs parameters to hold the secret). Verify in the org which protocol lets a principal store a secret parameter.
3. Add a **Principal**: type **Named Principal**, name for example `Emburse_Mule_Principal`.
4. On the principal, add an **authentication parameter** holding the shared secret that Mule compares with `secure::apim.sharedSecret`. Name it for example `ApimId`. Enter the value in the UI only. It is stored encrypted and never leaves Setup.
5. On the External Credential add a **Custom Header**: name `X-APIM-ID`, value formula `{!$Credential.Emburse_Mule_EC.ApimId}` (External Credential name, then the parameter name).

## 2. Named Credential (Setup, Named Credentials tab)
1. New Named Credential. Label `Emburse Mule`, **name must be exactly `Emburse_Mule`** (the code uses `callout:Emburse_Mule`).
2. URL: the Mule base URL, host only, for the environment you are in (staging Mule for the staging org). No path: the path comes from `Mule_Path__c`. The value is entered in the UI; do not copy it into any file of this repository.
3. External Credential: `Emburse Mule` (step 1).
4. Switch off "Generate Authorization Header" (the secret travels in `X-APIM-ID`, not in `Authorization`). Allow the custom header and body formulas if the UI asks.
5. Callout options: leave defaults.

## 3. Permission set mapping
Principal access is checked for the user who runs the Apex, which is not always the person who clicks:
- The console user runs the callout and poller queueables.
- The **scheduled job runs as the user who scheduled it** (the dedicated admin user, time zone America/New_York).

So the principal `Emburse_Mule_Principal` must be enabled for every user who holds `Emburse_Import_Operator`, `Emburse_Import_Admin` and for the scheduling user:
1. Setup, Permission Sets: create `Emburse Mule Callout` (name `Emburse_Mule_Callout`) in the org. It is not part of `package-sf-batch1.xml` because it references the External Credential, which does not exist when the batch is deployed.
2. In it, open External Credential Principal Access and enable `Emburse_Mule_EC - Emburse_Mule_Principal`.
3. Assign it to the operators, the admins and the scheduling user (or add it to a permission set group with the Operator and Admin sets).

## 4. Check, without sending data
- After setup, the first test is a **dry run** from the console (`Dry run` button): no write reaches Certinia. A `FAILED` Run with `HTTP 401` means the header or its principal access is wrong; a `FAILED` Run with `CalloutException` and "Unauthorized endpoint" means the Named Credential name or the permission set mapping is wrong.
- Each org (staging, production) needs its own External Credential value and Mule URL. Rotating the secret: change the principal parameter in Setup and the Mule `apim.sharedSecret` together.

## 5. Not verified (confirm in the org)
- Which authentication protocol and parameter type your org offers for a header-only secret.
- That the custom header formula syntax above resolves on the Named Credential used by Apex `callout:`.
