# CloudHub UAT deployment and security plan

Status: **PROPOSAL, nothing deployed, nothing created in Anypoint Platform, no secrets written.** Prepared 2026-11-14. Config changes in section 3 are not applied until approved.

Sources are MuleSoft docs read on 2026-11-14. "Not in docs" means the page was read and does not say it; it is not evidence either way.

### Update 2026-11-14 (facts found in Anypoint since this plan was drafted)

- Anypoint environments are **DEV** (Sandbox), **UAT** (Sandbox) and **PROD** (Production). There is no QA. Business group: Coalfire Systems Inc.
- The UAT Deployment Target in Runtime Manager is **`coalfire-mulesoft-ps`**, **US East (Ohio)**, **CloudHub 2.0**. The name suggests a **private space** ("ps"): to be confirmed in Runtime Manager (Runtime Manager > CloudHub 2.0 spaces). If it is a private space, Coalfire already has one, which changes section 3.1 and 4: firewall rules (IP allow-list), custom TLS context / mTLS, custom domain, private endpoints and static egress IPs become available, and a shared space is no longer the default recommendation. The plan's open question about private space in the license is partly answered; still ask whether the space is shared across DEV/UAT/PROD.
- **Confirmed: `coalfire-mulesoft-ps` is a private space** (Runtime Manager > Private Spaces): region us-east-2, CIDR 10.200.0.0/22, public DNS target `o2ufww.usa-e2.cloudhub.io`, **3 inbound static IPs** (16.58.201.218, 3.136.248.30, 77.112.55.34) and **3 outbound static IPs** (3.129.50.42, 3.135.136.197, 52.15.32.153). Tabs: Network, Domains & TLS, Firewall rules, Environments, Advanced. Consequences: section 3.1 now recommends this private space (not a shared space); the outbound static IPs can be given to NetSuite (IP restriction on the integration role) and to the Salesforce connected app's allowed IP ranges; the Firewall rules tab gives the inbound allow-list for section 4.1 option B; Domains & TLS enables mTLS (option C). Checked since: **Environments tab = this business group, All Environments**, so DEV, UAT and PROD all share this one private space (same network, firewall rules and static IPs; firewall rules are per space, not per environment). **Domains & TLS** has only the Default TLS Context (keystore for `*.internal-o2ufww.usa-e2.cloudhub.io` and one other domain, expires in 85 days: assumed MuleSoft-managed, unverified), no custom domain and no mTLS context. Still to check: the Firewall rules tab. Open decision: keep PROD in the shared space, or restrict the association (or ask MuleSoft for a second space) so production and non-production have separate firewalls.
- Deployment credentials: Connected Apps `coalfire-deploy-dev|uat|prod`, one per environment, least privilege. `coalfire-devops-connected-app` is effectively org admin and must not be used for deploys. The UAT app authenticates (`account:environment:list` returned only UAT). Anypoint CLI v4 1.6.26 has no CloudHub 2.0 commands; use the Maven plugin or the UI.

---

## 1. License and client ID / secret

### 1.1 "Managed application", one per environment

**I found no official statement of a "one managed application per environment" limit.** The phrase "managed application" does not appear on the Pricing or Usage Metrics pages, and neither page limits applications per environment or number of environments ([Anypoint Platform Pricing](https://docs.mulesoft.com/general/pricing), [Usage-Based Pricing: Usage and Rates](https://docs.mulesoft.com/general/usage-metrics)). Treat the belief as **unverified**. Candidate meanings, to confirm with MuleSoft against Coalfire's order form:

| Reading | Basis | Verdict |
|---|---|---|
| Max 1 deployed CloudHub app per environment | Nothing in docs. Contradicts the metering model (flows, messages, throughput; shared CPU/memory pool across all business groups and environments). | Unlikely |
| 1 API instance in API Manager per environment | Usage Metrics: API Manager is metered as "API instances in production, preproduction, and unclassified APIs ... managed by API Manager", max concurrent. A Starter entitlement could cap this. | Plausible, **ask** |
| Gateway capacity (Flex/Omni Gateway) | Gateway is metered per access request. Third-party sources say Starter includes some API Manager / Flex Gateway capacity. | Plausible, **ask** |

If the cap is on **API Manager API instances**, it limits only apps that are registered in API Manager (via autodiscovery or a gateway proxy). It does not limit how many Mule apps run in CloudHub. This app does not use autodiscovery today, so it consumes no API Manager instance unless we choose to add one (section 4).

### 1.2 What the Starter package includes (what is documented)

| Item | Documented? |
|---|---|
| Metered in flows, messages and data throughput, not vCores | Yes. "Accounts provisioned with a usage-based pricing package show flows, messages, and throughput entitlements in Access Management instead of vCores" ([Pricing](https://docs.mulesoft.com/general/pricing)). |
| 50 flows / 5M messages / 10,000 GB per year for Starter | **Only third-party** ([Integrate.io](https://www.integrate.io/blog/mulesoft-cost/), [Redress](https://redresscompliance.com/mulesoft-licensing-guide.html)). MuleSoft's own pages give no numbers. Coalfire's order form governs. |
| CloudHub 2.0 supported | Yes. "If your organization uses the Anypoint Integration Starter package or Anypoint Integration Advanced package, CloudHub 2.0 uses replica sizing" (mule.nano 0.05 vCore, micro 0.1, small 0.2, medium 0.5, large 1, ...) ([CloudHub 2.0 architecture](https://docs.mulesoft.com/cloudhub-2/ch2-architecture)). `instanceType` in the Maven plugin is for usage-based pricing orgs. |
| CloudHub 1.0 entitlement under Starter | Not in docs. Ask. |
| API Manager / Flex Gateway / Governance included | Salesforce pricing page says Starter/Advanced include "some capacity" ([Salesforce pricing](https://www.salesforce.com/ap/mulesoft/anypoint-platform/pricing/) via search snippet), amount not stated. Ask. |
| Object Store v2 | Metered per API request (100 KB each); inclusion not stated. |
| Private Spaces, static IPs, custom certificates, VPN | Features of CloudHub 2.0 **private spaces** ([Shared spaces](https://docs.mulesoft.com/cloudhub-2/ch2-shared-space-about)). Whether Starter includes a private space is not in docs. Ask. |

### 1.3 How flows are counted (relevant to the 50 limit)

From [Usage Metrics](https://docs.mulesoft.com/general/usage-metrics), "Maximum Mule Flows":

- Counted: flows "that contain a Mule event source" (listener, scheduler), regardless of `initialState` being started or stopped, and flows generated by APIkit.
- Not charged: flows without an event source that "are primarily used to modularize code". The page does not name sub-flows, but sub-flows have no event source.
- Usage is the monthly peak (highest count in any one hour), and "flow counts are calculated by multiplying the number of flows in an app by the number of workers (CloudHub) or replicas (CloudHub 2.0)".

**Consequence for this app.** README says "1 flow + 18 sub-flows = 19". Per these docs it is likely **1 charged flow**: `api-gateway-flow` (listener). The Workday scheduler flow was removed on 2026-11-17 when the middleware took over the Workday extract. The 18 sub-flows probably do not count. Unverified: confirm with MuleSoft. With 2 replicas, charge doubles. Run **1 replica** in UAT.

### 1.4 Do all applications in an environment share one client ID and secret?

Short answer: **the question mixes two unrelated credential types, and the one-app-per-environment limit does not cause any sharing.**

| Credential | Scope | What it is for | Source |
|---|---|---|---|
| **Environment client ID / secret** | One pair per environment (also org and business group pairs) | Lets a Mule runtime authenticate to the Anypoint control plane to link with API Manager (`anypoint.platform.client_id` / `client_secret`, set as app properties in Runtime Manager). "The recommended way to link Mule to Anypoint API Manager is by using the environment client ID and secret." Visible to an Organization Administrator in Access Management > Business Groups > Environments. | [Environments](https://docs.mulesoft.com/access-management/environments), [Org credentials in Mule 4](https://docs.mulesoft.com/mule-gateway/mule-gateway-org-credentials-mule4) |
| **Client application ID / secret** | One pair per client application registered in Exchange / API Manager | Identifies a *caller* of a managed API. Created when an application requests access to an API instance; creates a contract. Checked only if the API has a Client ID Enforcement policy. | [Client Applications, Contracts, and Credentials](https://docs.mulesoft.com/api-manager/latest/api-contracts-landing-page), [Client ID Enforcement](https://docs.mulesoft.com/gateway/latest/policies-included-client-id-enforcement) |
| **Connected App (client_credentials)** | Per Connected App in Access Management, with scopes | What a pipeline or Maven uses to deploy. Plugin params `connectedAppClientId`, `connectedAppClientSecret`, `connectedAppGrantType` ([Maven deploy](https://docs.mulesoft.com/cloudhub-2/ch2-deploy-maven)). | same |

What follows:

1. The environment pair is by definition per environment ("Each environment has a client ID and a client secret"). So every app in UAT that *links to API Manager* uses the UAT pair. That is how the platform works, not a licensing effect. The docs do not state this sentence about "every app" outright, so this is an inference from the per-environment definition.
2. This app **does not need** the environment pair unless we put it in API Manager. It has no autodiscovery element. Whether the properties are required for an app without autodiscovery is not stated on the pages read (not in docs); the standard understanding is that they are not.
3. Callers (Salesforce) do **not** get the environment pair. If we used Client ID Enforcement, Salesforce would be a client application with its own ID/secret. Never hand out the environment pair: it is org-level control-plane credential.
4. Our app's own secrets (`apim.sharedSecret`, Salesforce connected-app secret, NetSuite key) are unrelated to Anypoint credentials.
5. For deployment, use a **Connected App** with deploy-only scopes for UAT rather than a personal username/password.

---

## 2. Findings from the project (relevant to deployment)

- `global-config.xml`: `mule.env` global property defaults to `dev`; config file `properties/${mule.env}.config.yaml`; `secure.key` from run-time property; AES/CBC `useRandomIVs=true`. `mule-artifact.json` already lists `secureProperties: ["secure.key"]`. Good for CloudHub 1.0, **but** on CloudHub 2.0 "configuring value masking through mule-artifact.json ... doesn't take effect"; masking is set in Runtime Manager or `secureProperties` in the pom ([Safely hide properties](https://docs.mulesoft.com/cloudhub/secure-application-properties)).
- Listener: `${http.listener.host}`/`${http.listener.port}` = `0.0.0.0:8081`, HTTP. CloudHub 2.0 requires "host `0.0.0.0` and port via the reserved property `${http.port}`. MuleSoft allocates the value" ([Deploy maven / endpoints](https://docs.mulesoft.com/cloudhub-2/ch2-config-endpoints-paths)). 8081 appears only in examples.
- Auth: one listener on `/*`; `common-authenticate-subflow` compares `X-APIM-ID` with `secure::apim.sharedSecret` for every route except `health`. **The same secret authorises the `/sys-certinia` and `/sys-netsuite` routes.** The comparison uses `!=` (not constant time; low risk over HTTPS, worth a Java helper if cheap).
- `Run_State_Store` is persistent; the other four stores are non-persistent with TTLs.
- `workday.skills.*` config (rating map, `approvalStatus`, `allowUpdate`) and `POST /prc-workday-skills/api/v1/skill-loads` are present. No Workday host or credentials: the middleware posts the rows. Keep `allowUpdate: "false"` in UAT.
- `pom.xml` has no deployment configuration; `mule-maven-plugin` 4.10.1, `app.runtime` 4.9.0, Java 17 in `mule-artifact.json`.

---

## 3. Recommended UAT deployment

### 3.1 CloudHub flavour: CloudHub 2.0, private space `coalfire-mulesoft-ps` (decided: stays shared by DEV, UAT and PROD)

Why CloudHub 2.0: the docs tie Starter packages to replica-based sizing under CloudHub 2.0; CloudHub 1.0 is legacy and its Starter entitlement is undocumented. Mule 4.9 + Java 17 is supported by the 2.0 `javaVersion`/`muleVersion` options.

| Need | Shared space | Private space |
|---|---|---|
| Public HTTPS URL `<app>.<space-id>.<region>.cloudhub.io` | Yes, port 443 only | Yes, 443 and optionally 80 |
| Custom domain / custom certificate / mTLS TLS context | **No** ("only for apps deployed to private spaces") | Yes |
| Firewall rules / IP allow-list at ingress | **Not documented** | Yes, configurable inbound/outbound rules (allow-only) |
| Static outbound IPs (NetSuite, Salesforce IP restrictions) | **No** | Yes |
| Included in Starter | Presumably | **Unknown, ask** |

Sources: [Shared spaces](https://docs.mulesoft.com/cloudhub-2/ch2-shared-space-about), [Networking architecture](https://docs.mulesoft.com/cloudhub-2/ch2-networking-guide).

**Decision (2026-11-14):** deploy UAT to the existing private space `coalfire-mulesoft-ps` (US East Ohio), and keep that one space shared by DEV, UAT and PROD (Paul's call). The table's shared-space column is kept for reference only. Consequences of sharing: firewall rules, inbound/outbound static IPs and the network are common to all three environments, so (a) any inbound allow-list must include everything that calls any environment, and (b) PROD cannot get a stricter firewall than UAT without a second space. Revisit before go-live. Current space state: network-level ingress allows **HTTP and HTTPS from any source**, egress allows all TCP and HTTPS to any destination (the defaults); the tab also has an **App-Level Rules** section not yet reviewed.

### 3.2 Runtime and size

- Runtime `4.9.0` (latest in the 4.9 line at deploy time; release channel `LTS` or `EDGE`, **ask which Coalfire standardises on**), Java 17.
- Replicas: **1**. Reasons: flow charge multiplies by replicas; non-persistent object stores and `Document_Lock_Store` are per replica, so 2 replicas would break the in-flight lock and the run-state read on a different replica.
- Size: `mule.small` (0.2 vCore, 2 GB total, 1 GB heap) is likely enough: runs are async batches of about 50 documents with 3-minute NetSuite timeouts. Fractional replicas can burst but are not guaranteed ([architecture](https://docs.mulesoft.com/cloudhub-2/ch2-architecture)). Start at 0.2, move to 0.5 if heap or latency is a problem. Use `vCores` or `instanceType` depending on what the order form shows (`instanceType` only for usage-based orgs).

### 3.3 How it is deployed

Use the **mule-maven-plugin `cloudhub2Deployment`** in `pom.xml` (repeatable, reviewable), run by hand from a terminal. Studio "Deploy to CloudHub" and Runtime Manager upload also work for a first deployment. Credentials:

- Use a **Connected App** (client credentials) or Anypoint token via a `<server>` entry in `~/.m2/settings.xml` (server id e.g. `anypoint-coalfire-uat`), referenced by `<server>` in the plugin config. Never in the pom.
- **Do not reuse `anypoint-exchange-v3` or the `MuleRepository` entries for deployment**, and confirm they are Coalfire's (not EverDriven's) before anything touches Anypoint.
- Properties: with `properties` / `secureProperties` present in the pom, CloudHub 2.0 "deploys the application using only the properties and secure properties defined in the POM. It doesn't merge them with values configured in Runtime Manager". So either keep both out of the pom and set them in Runtime Manager, or put both in the pom. Recommendation: **`mule.env`, `http.port` in pom `properties`; `secure.key` entered in Runtime Manager only** (hidden), so the key is never in a file. Deployment then needs `secure.key` to be set once, and re-deploys must not include a `properties` block. That conflicts with the quote above, so the safer variant is: pom has **no** `properties`/`secureProperties` block, and all three (`mule.env=uat`, `http.port`, `secure.key`) are set in Runtime Manager. Open for Paul to choose.

### 3.4 Proposed config changes (to prepare only after approval)

1. **`src/main/resources/properties/uat.config.yaml`**: copy of `dev.config.yaml` structure, with:
   - `http.listener.host: "0.0.0.0"`, `http.listener.port: "${http.port}"` (nested placeholder; to be tested locally with `-Dhttp.port=8081`; fallback: change `global-config.xml` to `${http.port}` directly).
   - `certinia.oauth.tokenUrl`/`clientId`: UAT Salesforce org values (**Coalfire to say which org: staging or a UAT sandbox**). Secrets as `![ENCRYPT_ME]` placeholders, not real values.
   - `netsuite.host`: the sandbox host (UAT is likely still sandbox `1094088-sb1`; confirm). `netsuite.oauth.*` new Integration record and certificate for UAT if a separate one is wanted.
   - `workday.skills.allowUpdate: "false"`.
   - A **new** `apim.sharedSecret` generated for UAT, encrypted with a **UAT-specific** `secure.key` (do not reuse dev's).
2. **`pom.xml`**: `cloudhub2Deployment` block, no secrets:

   ```xml
   <cloudhub2Deployment>
     <provider>MC</provider>
     <environment>UAT</environment>
     <target>coalfire-mulesoft-ps</target>        <!-- private space (confirmed in Runtime Manager) -->
     <server>anypoint-coalfire-uat</server>       <!-- settings.xml id -->
     <applicationName>coalfire-certinia-netsuite-uat</applicationName>
     <muleVersion>4.9.0</muleVersion>
     <javaVersion>17</javaVersion>
     <replicas>1</replicas>
     <vCores>0.2</vCores>                         <!-- or instanceType mule.small -->
     <deploymentSettings>
       <enforceDeployingReplicasAcrossNodes>false</enforceDeployingReplicasAcrossNodes>
       <updateStrategy>recreate</updateStrategy>  <!-- single replica: avoids two copies during roll -->
       <http><inbound><!-- default public URL; pathRewrite only if a custom endpoint is added --></inbound></http>
     </deploymentSettings>
     <integrations><services><objectStoreV2><enabled>true</enabled></objectStoreV2></services></integrations>
   </cloudhub2Deployment>
   ```
   Business group and environment names are placeholders until Coalfire's are known. Element names are from [Deploy with the Mule Maven Plugin](https://docs.mulesoft.com/cloudhub-2/ch2-deploy-maven); `autoscaling` must be false for `replicas` to apply.
3. **Run profile**: `mvn -B clean package -DskipTests` stays the build check. Deployment only via an explicit `-DmuleDeploy`, in a Maven profile named `uat-deploy` so a plain `package` can never deploy.
4. `global-config.xml` comment about `-Dmule.env`: add the CloudHub 2.0 app property. No flow changes.

### 3.5 Persistence on CloudHub

- `persistent="true"` on `Run_State_Store` maps on CloudHub 2.0 to **Object Store v2** (enable it in the deployment). The docs list "Fully managed (Object Store v2)" but the pages read do **not** describe retention or survival across redeploys/replica restarts, and `Persistent VM queues` are listed as "Not supported". So the 7-day run-state retention is **unverified**; add to the questions for MuleSoft and test (start a run, redeploy, `GET /invoice-exports/{runId}`).
- Non-persistent stores (token, item index/override, locks) are in-memory per replica: fine with 1 replica; they are lost on restart, which only costs a re-fetch.
- OSv2 requests are metered (100 KB each); this app's use (one run record per run, cached token/index) is low.

### 3.6 HTTPS and public URL

- Platform terminates TLS at the CloudHub 2.0 ingress and forwards HTTP to the app on `${http.port}` by default. Salesforce calls `https://<app>.<space-id>.<region>.cloudhub.io/prc-invoice-to-ledger/api/v1/...`. The exact URL is shown in Runtime Manager after deploy (**do not guess it**).
- Shared spaces do not accept port 80. The app does not need an HTTPS listener unless using Last-Mile Security (private space TLS context).
- The `health` route stays unauthenticated; it only returns `{status: UP}`.

### 3.7 Logging and monitoring

- Logs: Runtime Manager > application > Logs (CloudHub 2.0 keeps a limited rolling window; check retention). The app already writes `X-Correlation-ID` and `com.coalfire.gateway` INFO lines. No secrets or payloads are logged by the gateway; the global error handler has `logException=true`, so verify no exception message contains tokens.
- Monitoring: Runtime Manager metrics and alerts (app crash, high CPU/memory). A scheduled call to `GET .../health` by Salesforce or a Postman monitor is an uptime check; no flow added.
- Whether Anypoint Monitoring (dashboards, log search) is included in Starter: **unknown, ask**.

### 3.8 Salesforce and NetSuite setup for UAT

Salesforce (Certinia org used by UAT):
- Connected App for Mule with Client Credentials flow already exists in staging. For a different org, recreate it: Run As user, API access to `c2g__*`, `ffpsai__*`, read on `Item_Mapping__mdt`. Outbound only, so no callback URL and no IP range is needed for Mule to Salesforce (check the connected app's IP relaxation/policy on the *egress* side: shared-space egress IPs are not static).
- Inbound (Salesforce to Mule): Named Credential + External Credential pointing at the CloudHub URL, custom header `X-APIM-ID` with the secret; Remote Site / Named Credential endpoint approval. Callout IP ranges are Salesforce's published ranges, relevant only for allow-listing (section 4).
- Salesforce side must not store the secret in a Flow or Apex literal; put it in the External Credential.

NetSuite:
- Same Integration record can serve UAT if UAT also targets the sandbox. For a separate UAT: new certificate uploaded under OAuth 2.0 Client Credentials (M2M) Setup, mapped role with REST Web Services plus record permissions; a **dedicated integration user** (see 4.3).
- Certificates expire (max 2 years): record the expiry and a rotation date.

---

## 4. Securing the app

### 4.1 Inbound options for Salesforce to Mule

| Option | What it gives | Cost/limits | Fit |
|---|---|---|---|
| **A. Shared secret in `X-APIM-ID` (today)** over HTTPS | Simple, works with Named Credential custom header, zero extra flows | One secret for all callers and routes; rotation needs a redeploy and an aligned change in Salesforce; no caller identity; replay possible if leaked | Acceptable baseline for UAT; improve per 4.2 |
| **B. IP allow-list** (Salesforce ranges) | Cuts off most of the internet | Shared space: no documented firewall, and the API gateway sees the ingress IP unless using `X-Forwarded-For`, which can be spoofed ([KB via search](https://help.salesforce.com/s/articleView?language=en_US&id=How-to-configure-IP-allow-list-policy-in-API-Manager&type=1)). Private space gives firewall rules. Salesforce ranges are large and change | Defence in depth, **needs private space**; not a substitute for a secret |
| **C. Mutual TLS** | Strong caller identity | Custom TLS context = private space. Salesforce Named Credentials support client certificates, but the setup is heavier. Cert rotation is another chore | Overkill for UAT; revisit for prod if Coalfire security requires it |
| **D. OAuth 2.0 / JWT validation** (Salesforce Named Credential OAuth client credentials against an IdP, token checked in Mule) | Short-lived tokens, central rotation, caller identity | Needs an IdP Coalfire owns (Entra ID?); validation is either an API Manager JWT policy (needs the API in API Manager via autodiscovery, and counts against the API instance entitlement) or DataWeave/Java in the app (new code, no new flow). Salesforce Named Credential must call the IdP | Best long-term; depends on Coalfire's IdP, ask |
| **E. API Manager policies** (Client ID Enforcement, JWT Validation, IP allow-list, rate limiting) | No code | Docs list Client ID Enforcement, JWT Validation, OAuth token enforcement, Simple/LDAP auth, Rate-Limiting SLA ([contracts page](https://docs.mulesoft.com/api-manager/latest/api-contracts-landing-page)). IP allow-list policy is mentioned in a Salesforce KB article, not on the pages I read. Requires autodiscovery in the app (a small config addition, no flow) and API Manager entitlement. **Starter's API Manager capacity is unconfirmed** | Attractive if the license includes one API instance: ties to the "one managed application" question |

### 4.2 Recommendation

1. **UAT now:** HTTPS (platform) + `X-APIM-ID`, with a **UAT-only secret** and UAT-only `secure.key`, held in a Salesforce External Credential. Rotation runbook: generate a new secret, set it in Salesforce as a second header value is not supported, so rotate in this order: (a) add support in `common-authenticate-subflow` for a *second* accepted secret `apim.sharedSecretNext` (property only, small DW edit, no new flow), (b) deploy, (c) switch Salesforce, (d) drop the old one. Rotate on a schedule (for example every 90 days) and on any suspected leak.
   **Private-space additions (space stays shared by DEV/UAT/PROD):**
   - Network-level ingress is open to any source today. Because the firewall is per space, add an ingress allow-list (Firewall rules tab) only once the full caller list is known: Salesforce callout IP ranges (Salesforce publishes them; they change, so this needs an owner), plus Postman/dev machines for testing. Until then the secret header is the only control. Treat the allow-list as optional defence in depth, not a UAT blocker; port 80 can be removed from ingress now if nothing needs plain HTTP (needs a check that no existing app uses it, since the rule applies to every app in the space).
   - Give the three **outbound static IPs** (3.129.50.42, 3.135.136.197, 52.15.32.153) to NetSuite (IP restriction on the integration role, if used) and to the Salesforce connected app if it restricts by IP. They are shared by all environments.
   - mTLS (Domains & TLS) is available but not planned; revisit for PROD.
2. **Restrict `/sys-*` routes with no new flows:** the single flow already runs `route.dwl` then a `choice`. Two ways, in order of preference:
   - **Separate secret per scope (config + a few DW lines):** `apim.sharedSecret` stays for `prc-*` routes (Salesforce); a second secret `apim.internalSecret` is required for `sys-certinia` and `sys-netsuite`. Only the process-API caller holds the first. Salesforce never gets the second. Edit `common-authenticate-subflow` to choose the expected secret from `vars.route.op`. Zero new flows.
   - **Disable them in UAT/prod:** a boolean property `gateway.sysRoutesEnabled` (false in UAT/prod) checked in the existing `Route by operation` choice, returning 404 for `certinia.*` and `netsuite.*`. The prc subflows call the system sub-flows in-process via `flow-ref`, so they keep working. This is the strongest protection and likely what production needs. **Recommended**: both together (sys routes off by default, plus separate secret where enabled for testing). I verified from `api-gateway.xml` that the system sub-flows are dispatched from the same choice and called by the process flows with `flow-ref`; I did not yet check whether any prc sub-flow calls the gateway over HTTP (grep suggests not).
3. **Prod:** add API Manager Client ID Enforcement or JWT policy if the license allows one API instance, or Named Credential OAuth against Coalfire's IdP; add a private space with firewall rules if security requires IP controls.
4. Use `/health` as unauthenticated but minimal; keep it so.
5. Constant-time compare for the secret and a rate limit are optional hardening (rate limiting is only via API Manager policies).

### 4.3 Secret handling review

| Secret | Where it lives now | Issue | Action |
|---|---|---|---|
| Salesforce client secret | `![ciphertext]` in `dev.config.yaml`, decrypted by `secure.key` | Encrypted values are in the jar; anyone with the jar and key has them. Key must be different per environment | Per-environment key via hidden CloudHub property; rotate Connected App secret on moving to UAT/prod; Connected App Run-As user should be a dedicated integration user |
| NetSuite private key | `![ciphertext]` PKCS#8 base64 in config | Same; plus it never expires from the file itself while the certificate does | New key pair + certificate per environment; calendar the cert expiry; consider storing the key in CloudHub secrets rather than the jar (not needed for UAT) |
| `apim.sharedSecret` | Encrypted in config | One secret for everything | Per section 4.2 |
| `secure.key` | Run-time property, `secureProperties` in `mule-artifact.json` | On CloudHub 2.0 the mule-artifact.json masking is ignored: it must be masked in Runtime Manager or `secureProperties` in the pom ([docs](https://docs.mulesoft.com/cloudhub/secure-application-properties)). "After you set the property, you can't retrieve it", so keep the key in Coalfire's password manager | Set once in Runtime Manager as a masked property; record owner and rotation process |
| Maven/Anypoint deployment credentials | `~/.m2/settings.xml` | Contains other-client credentials historically | Confirm `MuleRepository` is Coalfire's Nexus credential; add a separate Coalfire deploy server entry; never commit |

Other items:
- `dev.config.yaml` contains the Salesforce `clientId` and NetSuite `clientId`/`certificateId` in plain text: identifiers, acceptable, but they are committed; keep UAT values out of any public repo.
- **NetSuite integration user:** sandbox records are currently attributed to a personal user (the one mapped to the Integration/M2M role). Production and UAT need a **dedicated integration user and role** (REST Web Services, Log in using OAuth 2.0 access tokens, and only the record permissions the app uses: Invoice, Credit Memo, Customer, Item read, plus the custom fields), so created-by and audit trail show the integration, not a person, and the integration survives that person leaving.
- Same for Salesforce: a dedicated Run-As user for the connected app.
- Never log the `X-APIM-ID` header or token responses.

---

## 5. Order of work after approval

1. Answers to open questions below (at least: environment names, flavour, private space availability, API Manager capacity).
2. Prepare (not run) `uat.config.yaml` template, pom `cloudhub2Deployment` in a profile, `sysRoutesEnabled`/second-secret edits to the gateway (with a local test via Postman), build check.
3. You create the UAT secrets (shared secret, `secure.key`, encrypted values) locally; I do not write them.
4. First deploy by you or on your go-ahead, then Postman tests against the CloudHub URL (health, POST export for the left-over test invoice only if you approve).

## 6. Open questions

For **MuleSoft** (account team / support):
1. What exactly does "1 managed application per environment" mean in Coalfire's order form: API Manager API instances, gateway-protected apps, or something else? Is it enforced?
2. Charged flow count: are sub-flows excluded (our reading of the Usage Metrics page)? Does a scheduler flow with `initialState=stopped` count? Is the count multiplied by replicas?
3. Starter entitlements: CloudHub 1.0 vs 2.0, private space, API Manager instances, Flex/Omni Gateway request volume, Anypoint Monitoring, Object Store v2 volume, number of environments.
4. Does Object Store v2 keep a `persistent` store across redeploy and replica restart, and for how long (we need 7 days)?
5. Is IP allow-listing available for shared-space apps (policy or otherwise)? Are shared-space egress IPs ever fixed?
6. Supported release channel and Mule 4.9 / Java 17 on CloudHub 2.0 for Starter.

For **Coalfire**:
1. Anypoint organization, business group and environment names; the CloudHub 2.0 target (space) name; who is the Organization Administrator.
2. Which Connected App (or token) to use for deployment; who owns it.
3. Which Salesforce org is "UAT" (staging, or a new sandbox), which NetSuite account (sandbox again?), and whether a separate Integration record/certificate is wanted.
4. Dedicated NetSuite integration user and role: who creates it, and the permission list.
5. Is there an identity provider (Entra ID, Okta) Salesforce can use for OAuth client credentials? Does Coalfire security require mTLS or IP allow-listing for UAT/production?
6. Secret management: who holds `secure.key`, rotation cadence, where the shared secret is shared with the Salesforce admin.
7. Keep the Workday skills route in the UAT deployment? It needs no Workday credentials now, only the middleware calling it with `X-APIM-ID`.

## 7. Not verified

- Anything about the Starter package contents beyond what the MuleSoft pages say (numbers are from third parties).
- Object Store v2 persistence, shared-space IP controls, nested `${http.port}` placeholder in the YAML, and whether system routes are called over HTTP from anywhere inside the app.
- I did not run any deploy, call Anypoint, read `~/.m2/settings.xml`, decrypt any value, or touch test data.

---

## 8. Prepared config (approved 2026-11-14, nothing run or deployed)

- `src/main/resources/properties/uat.config.yaml`: copy of dev with every secret as `"ENCRYPT_ME"`, UAT-specific identifiers as `TODO_UAT_*`, listener port `${http.port}` (nested placeholder, not yet tested locally), Workday scheduler stopped.
- `pom.xml` profile `uat-deploy` (not active by default): `cloudhub2Deployment` to environment UAT, target `coalfire-mulesoft-ps`, business group `7440b457-...`, 1 replica, 0.2 vCore, Java 17, Object Store v2. Authenticates with the Connected App via `${env.ANYPOINT_CLIENT_ID}` / `${env.ANYPOINT_CLIENT_SECRET}` (exported by `tools/anypoint/uat.sh`), so `settings.xml` is not used for deployment. Because CloudHub 2.0 does not merge pom and Runtime Manager properties, the pom sets `mule.env=uat` and `secure.key=${env.COALFIRE_SECURE_KEY}` (secureProperties). This replaces the earlier "set in Runtime Manager only" option: otherwise the default `mule.env=dev` would load the dev config in UAT.
- `tools/anypoint/_common.sh` also loads `COALFIRE_SECURE_KEY` from Keychain item `coalfire-securekey-<env>` if present.
- Not done (outside the approved scope, still proposed in 4.2): `/sys-*` restriction and the second rotation secret in `api-gateway.xml`.
- To deploy later (needs your go-ahead, UAT secrets encrypted, TODOs filled): `source tools/anypoint/uat.sh && mvn -B clean deploy -DmuleDeploy -Puat-deploy -DskipTests`.

## 9. System routes switch (done 2026-11-15)

- `global-config.xml`: global property `gateway.sysRoutes.enabled`, default `true` (local runs unchanged).
- `api-gateway.xml`: a new `when` in `Route by operation`, before authentication: if the route is `certinia.*` or `netsuite.*` and the property is not `true`, raise `APP:NOT_FOUND` (same message as an unknown route). No new flow; the process API still reaches the system sub-flows in-process with `flow-ref`.
- `pom.xml` profile `uat-deploy`: sets `gateway.sysRoutes.enabled=false` as a CloudHub application property, so UAT answers 404 for `/sys-*`.
- Local test of the switch: add `-M-Dgateway.sysRoutes.enabled=false` to the Studio VM arguments; `/sys-*` returns 404, `health` and `prc` routes keep working. Remove it to go back.
- Not done: a separate secret for `/sys-*` and the second rotation secret (4.2). Not needed while the routes are off in CloudHub.

## 10. First deploy attempt (2026-11-15): Exchange asset missing

Result: the Connected App authenticated and reached `.../deployments`, then CloudHub 2.0 answered `404 Failed to retrieve artifact information from Exchange. Reason: 404 There is no asset matching given parameters.` Nothing was deployed. MuleSoft's CloudHub 2.0 Maven page lists "The application is already published in Exchange" as a prerequisite; it does not say the plugin publishes it.

Fix prepared (not run):
- `pom.xml`: `groupId` is now the business group ID (Exchange facade v3 requirement, from MuleSoft's Exchange Maven publishing docs; not verified on the CH2 page) and the `uat-deploy` profile has `distributionManagement` pointing at `https://maven.anypoint.mulesoft.com/api/v3/organizations/<BG id>/maven`, repository id `coalfire-exchange`.
- Needed from you, outside the repo: (1) add the **Exchange Contributor** scope (Coalfire Systems Inc.) to Connected App `coalfire-deploy-uat`; (2) add this server to `~/.m2/settings.xml` (values come from the environment exported by `tools/anypoint/uat.sh`, so no secret is written to the file):
  `<server><id>coalfire-exchange</id><username>~~~Client~~~</username><password>${env.ANYPOINT_CLIENT_ID}~?~${env.ANYPOINT_CLIENT_SECRET}</password></server>`
- Then the same command: `mvn -B clean deploy -DmuleDeploy -Puat-deploy -DskipTests` publishes `1.0.0-SNAPSHOT` to Exchange, then deploys it.
