<!--
  Header for the private-ase example README. Edit this file, then regenerate the README; the
  section between the markers comes from terraform-docs (see .terraform-docs.yml), which also
  embeds the example's main.tf.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Private App Service Environment example

Two Logic App Standard apps on an App Service Environment v3, in one of two modes set by
`ase_mode`. The default, `internal`, is fully private: an internal (ILB) ASE, with runtime storage,
the deployment package fetch, the Azure Monitor ingestion path and an app-to-app call all inside
the VNet. `external` tests option 3 for Microsoft Sentinel. Sentinel runs a Standard playbook on
the ASE through a public endpoint that admits only the `AzureSentinel` service tag, while runtime
storage, the package fetch and the DCE stay private. Every supporting resource comes from a
libre-devops module; this module deploys the workflows. Not part of the CI self-test.

## Modes

| | `internal` (default) | `external` |
|---|---|---|
| ASE | Internal (ILB), load balancing mode `Web, Publishing`. Domain `<ase>.appserviceenvironment.net`. | External, load balancing mode `None`, private endpoints for apps allowed. Domain `<ase>.p.azurewebsites.net`, in public DNS. |
| Inbound to the apps | The internal load balancer only. No public address. | A public address. The ASE subnet's NSG admits 443 from `AzureSentinel`; each app denies unmatched traffic and allows only `AzureSentinel`; each scm site denies all public traffic. |
| App-to-app call | App 2 to app 1 over the internal load balancer, through the ASE's private zone. | App 2 to app 1 through app 1's private endpoint, through a private zone named after app 1's host name. Access restrictions do not apply there. |
| Microsoft Sentinel | None. | Onboarded on the workspace, with health monitoring; a V2 `azuresentinel` connection; a `sentinel-incident` playbook on app 1; an automation rule that runs it on every new incident. |
| Network security perimeter | The two runtime accounts, package account, vault, workspace and DCE. | The two runtime accounts, package account and vault. The workspace and the DCE stay out (see [Option 3](#option-3-sentinel-playbooks-on-an-external-ase)). |
| Runtime storage, package fetch, DCE | Private. | Private, unchanged. |
| Planned on 19 December 2026 | 136 resources. | 144 resources. |
| What it proves | Both hosts, the package fetch, Key Vault and ingestion use private endpoints or internal addresses. | Sentinel can run a Standard playbook hosted on an ASE v3 through a public endpoint that admits only Sentinel, with everything behind the app still private. |

These counts come from fresh plans. [Live runs](#live-runs) records what has actually run.
The external plan warns about public ingress by design. The released storage module still
uses the deprecated AzureRM boolean for public network access.

An ASE's load balancing mode is set when it is created, so switching `ase_mode` on a built
environment replaces the ASE: hours to delete and hours to create. Pick the mode before applying.

## Cost and time

Read this before applying.

- **Time.** Microsoft Learn says an ASE v3 usually takes about an hour to create, and several
  hours when zone redundant or under regional demand. It publishes no figure for a delete. In the
  first live run (UK South, 18 December 2026) the ASE took 10.5 minutes to create, the whole apply
  30 minutes, and Azure deleted the ASE in 8.5 minutes (activity log: delete accepted 21:01:34,
  succeeded 21:10:10).
- **A hung destroy.** In that run azurerm 5.16.0 never saw the delete finish: it kept polling ARM
  for over 2.5 hours after the activity log showed it succeeded, and would have waited for the
  resource's 6 hour delete timeout. If `terraform destroy` is still on the ASE long after the
  activity log shows `Microsoft.Web/hostingEnvironments/delete` succeeded, interrupt it once
  (Ctrl+C, so it saves state) and run `terraform destroy` again: the refresh finds the ASE gone,
  and the subnets, VNet and resource group follow in under 2 minutes. The third run caught the
  cause in a provider debug log: once the ASE is gone, its delete operation URL answers 404 and
  AzureRM keeps polling (see [Live runs](#live-runs)). This example now uses AzAPI for
  the ASE. Its poller completed the recorded 404 sequence in a replay. A live destroy
  with that provider remains to be checked.
- **Floor.** An ASE v3 bills at least one Windows I1v2 instance per hour even when it is empty. The
  one I1v2 plan here is that instance, so the charge is not added twice.
- **Prices.** UK South retail prices from the
  [Azure Retail Prices API](https://prices.azure.com/api/retail/prices) on 18 December 2026, pay as
  you go, before tax:

  | Meter | Price | Here |
  |---|---|---|
  | App Service Isolated v2, Windows I1v2 | GBP 0.4308 (USD 0.565) per hour | 1 instance |
  | Private endpoint | GBP 0.0076 (USD 0.01) per hour | 11 endpoints (12 in external mode) |
  | Private DNS zone | GBP 0.3813 (USD 0.50) per month, plus GBP 0.305 per million queries | 10 zones |
  | Log Analytics ingestion | GBP 2.196 per GB after the free allowance | a few rows |
  | Microsoft Sentinel, pay-as-you-go analysis (external mode) | GBP 4.1023 (USD 5.38) per GB | a few rows |
  | Logic Apps Standard connector action (external mode) | GBP 0.0001 (USD 0.000125) per call | two per incident |

- **Sentinel's free trial.** Learn says the first 10 GB a day ingested into a workspace newly
  enabled for Sentinel is free for 31 days, Log Analytics ingestion and Sentinel analysis both,
  with a limit of 20 workspaces per tenant. A proof writes kilobytes. Automation charges are not
  waived, but on an ASE v3 the playbook runs on the I1v2 already counted. The Sentinel connector's
  calls are managed connector operations, which Learn says the Standard model bills per call at the
  Standard or Enterprise connector rate; the connector reference lists it as class Standard.
- Allow 60 to 90 minutes and roughly GBP 1 to 2 for a short internal proof at low volume.
  More time or traffic increases the bill. Account for vault operations, flow log storage
  and ingestion. Destroy immediately after the checks.
- A month with the I1v2 and private endpoints costs about GBP 376 in internal mode or
  GBP 382 in external mode, before the other services.
- **No meter.** NSGs, the network security perimeter, the Azure Monitor private link scope, the DCE,
  the DCR, API connections and automation rules have no meter in the retail price list. Microsoft
  Learn publishes no price for a network security perimeter either, so treat it as free but
  unconfirmed.

Sources: [Azure Retail Prices API](https://prices.azure.com/api/retail/prices) (serviceName
`Sentinel` and `Logic Apps`, UK South, 18 December 2026),
[Sentinel billing, free trial](https://learn.microsoft.com/azure/sentinel/billing#free-trial),
[Logic Apps pricing model](https://learn.microsoft.com/azure/logic-apps/logic-apps-pricing),
[Microsoft Sentinel connector class](https://learn.microsoft.com/connectors/azuresentinel/).

Destroy straight after the proof, and check that nothing is left behind.

## Why an App Service Environment, and why private

Microsoft's own comparison says private inbound access, or removing public exposure, does not on its
own need an ASE: a Workflow Standard (WS) plan with VNet integration and private endpoints gets
there. An ASE is for the rest of the list below. "Private" here means the default, internal mode;
external mode gives up private inbound for Sentinel's sake and keeps everything else (see
[Option 3](#option-3-sentinel-playbooks-on-an-external-ase)).

| | WS plan, VNet integration, private endpoints | ASE v3 |
|---|---|---|
| Compute | Dedicated workers, but the front ends and file servers are shared with other customers. | Single tenant: the whole environment, front ends included, is yours. Dedicated hosts are optional (I1v2 to I3v2, at extra cost). |
| Inbound | A private endpoint per app on the shared front ends, with public access turned off per app. The scm site uses the same endpoint through its own DNS record. | Internal ASE: no public endpoint at all; every app and scm site answers on your internal load balancer's IP in the ASE subnet. External ASE: a public inbound address in front of every app, filtered by the ASE subnet's NSG and each app's access restrictions; private endpoints for individual apps once the ASE allows them. |
| Outbound | Regional VNet integration, with route-all set per app. | All outbound traffic leaves from the ASE subnet by default, so one route table or firewall covers every app. |
| NSGs | Inbound through the private endpoint's subnet, outbound through the integration subnet. | Inbound and outbound on the ASE subnet, including the platform's non-HTTP ports. |
| Storage keys | Must stay on: Learn says key access cannot be disabled for Standard on the Workflow Service Plan. | Can be disabled once host storage authenticates with a managed identity (see the first caveat). |
| Scale | WS1 to WS3. | Isolated v2: I1v2 to I6v2 and memory-optimised I1mv2 to I5mv2 in UK South, up to 100 instances per plan and 200 per ASE. |
| Cost floor | Per plan instance. | One Windows I1v2 billed even when the ASE is empty: GBP 0.4308 an hour, about GBP 315 a month (UK South retail, 18 December 2026). |
| Change speed | Minutes. | Hours to create, slow to delete, and slower to scale out than the multitenant service. |

### Why it is a common enterprise pattern

- **Security baselines map straight onto it.** No public endpoints, all egress through a firewall,
  dedicated compute, and no shared-key storage (the built-in Azure Policy "Storage accounts should
  prevent shared key access"). An internal ASE gives the first three at environment level and makes
  the fourth possible. An external ASE keeps the last three, and replaces "no public endpoints"
  with a public endpoint filtered to named sources at the NSG and at each app.
- **One network boundary to audit.** On an ASE the network controls sit outside the apps'
  configuration. On the multitenant service each feature is enabled per app, and RBAC or a policy
  has to stop anyone changing it.

### When not to use it

A handful of apps, no requirement for single tenancy or keyless host storage, or a need to stay
cheap and fast to change. A WS plan with VNet integration, private endpoints, NSGs and a network
security perimeter gets most of the way for far less; the host module's
[`private` example](https://github.com/libre-devops/terraform-azurerm-logic-app-standard/tree/main/examples/private)
is that shape.

### Two caveats

- **Keyless host storage is not reachable from azurerm.** Turning storage keys off needs host
  storage that authenticates with a managed identity (the `AzureWebJobsStorage__*` settings Learn
  documents). `azurerm_logic_app_standard` cannot do that: it takes the account key, or a Key Vault
  secret holding a connection string, and the request for a keyless option
  ([azurerm #25419](https://github.com/hashicorp/terraform-provider-azurerm/issues/25419)) was
  closed as not planned. The [proposed AzAPI host](KEYLESS-HOST.md) is a design.
  This example keeps keys on for the two runtime accounts only. Each app resolves a Key Vault
  reference. Protect Terraform state as a secret because it still contains storage credentials.
- **An ASE does not make managed API connectors private.** Managed connections are hosted in
  Microsoft's global, multitenant connector service and reached through each connection's
  `connectionRuntimeUrl`. For a fully private workflow use the built-in connectors, which run in the
  same process as the Logic Apps runtime: HTTP with a managed identity (as here), Service Bus, Blob
  and Key Vault among them. External mode uses one managed connector on purpose: the Microsoft
  Sentinel connector, which has no built-in equivalent and is how a playbook gets its trigger.

### Where the reasons show up in this example

- **The ASE:** single-tenant compute and environment-level networking in both modes; no public
  inbound in internal mode, and in external mode a public inbound address that admits only
  Microsoft Sentinel.
- **Private runtime storage:** each app's account has public access off and four private
  endpoints for blob, file, queue and table.
- The apps pull packages through a blob private endpoint. The runner profile controls
  the separate upload path described below.
- **Private DCE and private link scope:** the DCE has no public endpoint and ingestion is private
  only, so a row in the workspace can only have arrived through the VNet.
- **App-to-app call:** inbound traffic between apps never leaves the ASE's VNet: over the internal
  load balancer in internal mode, through app 1's private endpoint in external mode.
- **NSGs:** the subnet-level inbound control an ASE supports, with only the required ports open; in
  external mode the only internet source allowed in is the `AzureSentinel` service tag.
- **Network security perimeter:** one place that governs the public endpoints of the PaaS resources
  and sends sampled access logs to the workspace. The flow log account stays outside.

Sources:
[App Service Environment overview](https://learn.microsoft.com/azure/app-service/environment/overview),
[ASE v3 and multitenant comparison](https://learn.microsoft.com/azure/app-service/environment/ase-multi-tenant-comparison),
[ASE networking](https://learn.microsoft.com/azure/app-service/environment/networking),
[Create an ASE](https://learn.microsoft.com/azure/app-service/environment/creation),
[App Service private endpoints](https://learn.microsoft.com/azure/app-service/overview-private-endpoint),
[Standard host storage with a managed identity](https://learn.microsoft.com/azure/logic-apps/create-single-tenant-workflows-azure-portal#set-up-managed-identity-access-to-your-storage-account),
[Built-in and managed connectors](https://learn.microsoft.com/azure/logic-apps/custom-connector-overview),
[Prevent Shared Key authorization](https://learn.microsoft.com/azure/storage/common/shared-key-authorization-prevent),
[azurerm #25419](https://github.com/hashicorp/terraform-provider-azurerm/issues/25419).

## Option 3: Sentinel playbooks on an external ASE

### Why a Sentinel playbook needs a public endpoint

- Microsoft Sentinel supports Standard playbooks, but not Stateless workflows, and for Standard
  workflows with private endpoints it "requires you to define an access restriction policy";
  without one, running them "will fail"
  ([Supported logic app types](https://learn.microsoft.com/azure/sentinel/automation/logic-apps-playbooks#supported-logic-app-types)).
- The Microsoft Sentinel incident trigger is a managed webhook trigger (`ApiConnectionWebhook`,
  operation `ASI_incident_trigger_subscribe`), and Learn says managed API webhook triggers "won't
  work because they run in the public cloud and can't call into your private network. They require
  a public endpoint to receive calls"
  ([Standard inbound through private endpoints](https://learn.microsoft.com/azure/logic-apps/secure-single-tenant-workflow-virtual-network-private-endpoint#considerations-for-inbound-traffic-through-private-endpoints)).
- So internal mode cannot host a Sentinel-triggered playbook at all. Microsoft's documented answer
  is an access restriction that keeps public access on and admits only the `AzureSentinel` service
  tag: a rule named `SentinelAccess`, action Allow, priority 1, type Service Tag
  ([Define an access restriction policy](https://learn.microsoft.com/azure/sentinel/automation/define-playbook-access-restrictions)).
  That page marks "the new version of access restriction policies" as preview.

### How Sentinel reaches the playbook

Two hops. Sentinel's service principal (Azure Security Insights) asks ARM for the playbook
trigger's callback URL, then posts the incident to that URL, whose host is the app's own name,
`<app>.<ase>.p.azurewebsites.net`; that post is the hop the `AzureSentinel` access restriction
admits. Learn does not describe this mechanism, so treat it as inferred: from the private endpoint
requirement above, and from the actions of the
[Microsoft Sentinel Automation Contributor](https://learn.microsoft.com/azure/role-based-access-control/built-in-roles/security#microsoft-sentinel-automation-contributor)
role, which are exactly the trigger read, `listCallbackUrl` and run read actions on
`Microsoft.Logic/workflows` (Consumption) and on
`Microsoft.Web/sites/hostruntime/webhooks/api/workflows` (Standard), plus
`Microsoft.Authorization/*/read`.

### The trade-off

| | Internal mode (fully private) | External mode (option 3) |
|---|---|---|
| Public surface | None. | One inbound address for the ASE. The NSG admits 443 from `AzureSentinel` only, each app denies everything else, and the scm sites deny all public traffic. |
| Who can reach a playbook | Nothing outside the VNet. | Sentinel's address ranges. The `AzureSentinel` tag is not regional and is not specific to your tenant, so the call also needs the trigger's URL, which carries a shared access signature. |
| Sentinel playbooks | Not possible: the incident trigger needs a public endpoint. | Supported, and the pattern Microsoft documents. |
| Workspace in the perimeter | Yes. | No: Learn does not support a perimeter on a Sentinel workspace. |
| Runtime storage, package fetch, DCE, app-to-app | Private. | Private. |

### What external mode changes, and the Learn facts behind it

- **ASE.** Load balancing mode `None` and `allow_new_private_endpoint_connections`. An external
  ASE's apps "are automatically put into public DNS" and its domain suffix is
  `<name>.p.azurewebsites.net`, so the ASE's private zone and its `@`, `*` and `*.scm` records are
  not built. An app on an ASE v3 can only have a private endpoint once the ASE allows them.
- **NSG.** Inbound 443 from `AzureSentinel` to the ASE subnet. Learn's service tags table lists
  `AzureSentinel` as an inbound tag for network security group rules, and the ASE networking page
  says app traffic rules take the ASE subnet as their destination.
- **Access restrictions,** on both apps: public network access `Enabled`, set explicitly because
  Learn says an unset value means disabled once the app has a private endpoint; unmatched traffic
  denied; one Allow rule, `SentinelAccess`, priority 1, service tag `AzureSentinel`. The scm site
  denies unmatched traffic, has no rules and does not inherit the main site's, so Sentinel's ranges
  do not reach Kudu (`scm_ip_restriction_default_action`, see below).
- **App-to-app call.** App 1 gets a `sites` private endpoint in the private endpoint subnet, and
  Learn says "the access restriction rules of your app aren't evaluated for traffic through the
  private endpoint". App 2 calls `<app 1>.<ase>.p.azurewebsites.net`, which a private zone of
  exactly that name, linked to the VNet, resolves to the endpoint. The private endpoint subnet's
  NSG already admits 443 from the ASE subnet. Every other name in the ASE's domain still resolves
  through public DNS.
- **Sentinel.** Onboarded on the workspace with `libre-devops/sentinel/azurerm`, and health
  monitoring turned on: a diagnostic setting with all logs on the workspace's
  `Microsoft.SecurityInsights/settings/SentinelHealth` resource, so `SentinelHealth` records every
  automation rule run.
- **Connection.** A V2 `azuresentinel` connection that signs in with a managed identity
  (`parameterValueType` Alternative, Learn's shape for a single-authentication connector on
  Standard), with an access policy for app 1's system identity, from
  `libre-devops/api-connection/azapi` 5.1. It reaches `connections.json` through the module's
  `managed_api_connections`, with `connectionProperties.authentication` set to the app's identity
  and the audience `https://management.core.windows.net/`.
- **Playbook.** A Stateful workflow, `sentinel-incident`, on app 1: the Microsoft Sentinel incident
  trigger (`/incident-creation`), Add comment to incident (V3) (`/Incidents/Comment`, with
  `incidentArmId` and `message`), then a row to the DCE with the app's identity, Message
  `sentinel incident <number>`.
- **Roles.** App 1's identity gets Microsoft Sentinel Responder on the workspace: Learn names
  Responder for a playbook that updates incidents, and the connector reference says Reader cannot
  add a comment. Sentinel's service principal gets Microsoft Sentinel Automation Contributor on the
  resource group, which Learn requires before an automation rule can run a playbook there. Its
  object id comes from an `azuread_service_principal` data source, by the application id
  `98785600-1bb7-4fb9-b9fa-19afe2c8a360` that Learn's first-party table gives for Azure Security
  Insights. Sentinel gets nothing else: that role already carries the Standard trigger actions, so
  no Website Contributor or Logic Apps Standard Operator.
- **People.** Nothing is built for them. For Standard playbooks Learn lists Logic Apps Standard
  Operator, Developer and Contributor; Microsoft Sentinel Contributor attaches a playbook to an
  automation rule, and Microsoft Sentinel Playbook Operator runs one by hand.
- **Automation rule.** When an incident is created, run the playbook. Its `logicAppResourceId` is
  the site id plus `/workflows/sentinel-incident`, the `Microsoft.Web/sites/workflows` resource in
  the App Service REST API. Learn's automation rule reference only says "the resource id of the
  playbook resource", and the create playbooks page says Standard playbooks "use the
  LogicApp/Workflow naming convention". The azurerm resource rejects this id (it accepts only `Microsoft.Logic/workflows`; open
  issue [#22381](https://github.com/hashicorp/terraform-provider-azurerm/issues/22381)), so the rule
  comes from
  [`terraform-azapi-sentinel-automation-rules`](https://github.com/libre-devops/terraform-azapi-sentinel-automation-rules)
  4.0.0, which passes the id through. That module is not on the Terraform Registry yet, so the
  example uses its git tag.
- **Network security perimeter.** The workspace leaves the perimeter: Learn says perimeters "aren't
  supported for Log Analytics workspaces enabled for Microsoft Sentinel", and that analytics rules
  are disabled on one. Learning mode is still an association, so it does not help. The DCE leaves
  with it, because Learn says nothing about a DCE in a perimeter feeding a workspace outside it, and
  says a perimeter blocks data leaving for services outside it. The DCE stays private on its own:
  public network access off, and ingestion only through the private link scope. The three storage
  accounts stay in the perimeter.

### `scm_ip_restriction_default_action`

The scm (Kudu) site denies all public traffic by default in external mode. Learn does not say
whether the ARM ZipDeploy this module sends reaches Kudu through those access restrictions. If a
live run fails the deploy with `Deny`, set `scm_ip_restriction_default_action = "Allow"`, record it
in the run's findings, and close it again by deploying from inside the VNet through app 1's private
endpoint: Learn says the Kudu REST API is reachable through an app's private endpoint once the scm
name has its own DNS record ([App Service private endpoints](https://learn.microsoft.com/azure/app-service/overview-private-endpoint)).

Sources:
[Sentinel playbooks and Logic Apps](https://learn.microsoft.com/azure/sentinel/automation/logic-apps-playbooks),
[Playbook access restrictions](https://learn.microsoft.com/azure/sentinel/automation/define-playbook-access-restrictions),
[Playbook prerequisites and roles](https://learn.microsoft.com/azure/sentinel/automation/automate-responses-with-playbooks#prerequisites),
[Run playbooks, Sentinel's service account](https://learn.microsoft.com/azure/sentinel/automation/run-playbooks),
[Create playbooks (Standard naming)](https://learn.microsoft.com/azure/sentinel/automation/create-playbooks),
[Microsoft Sentinel Automation Contributor actions](https://learn.microsoft.com/azure/role-based-access-control/built-in-roles/security#microsoft-sentinel-automation-contributor),
[Authenticate playbooks to Sentinel](https://learn.microsoft.com/azure/sentinel/automation/authenticate-playbooks-to-sentinel),
[Microsoft Sentinel connector reference](https://learn.microsoft.com/connectors/azuresentinel/),
[Automation rules](https://learn.microsoft.com/azure/sentinel/automate-incident-handling-with-automation-rules),
[Automation rules REST API](https://learn.microsoft.com/rest/api/securityinsights/automation-rules/create-or-update),
[Web Apps, Get Workflow](https://learn.microsoft.com/rest/api/appservice/web-apps/get-workflow),
[First-party service principals](https://learn.microsoft.com/entra/identity/monitoring-health/reference-service-principal-table),
[Managed identity connections on Standard](https://learn.microsoft.com/azure/logic-apps/authenticate-with-managed-identity),
[Service tags](https://learn.microsoft.com/azure/virtual-network/service-tags-overview),
[App Service access restrictions](https://learn.microsoft.com/azure/app-service/overview-access-restrictions),
[App Service private endpoints](https://learn.microsoft.com/azure/app-service/overview-private-endpoint),
[ASE networking](https://learn.microsoft.com/azure/app-service/environment/networking),
[Create an ASE (domain suffixes)](https://learn.microsoft.com/azure/app-service/environment/creation),
[Network security perimeter, Sentinel limitations](https://learn.microsoft.com/azure/private-link/network-security-perimeter-concepts#microsoft-sentinel-limitations),
[Sentinel prerequisites](https://learn.microsoft.com/azure/sentinel/prerequisites),
[Azure Monitor and network security perimeters](https://learn.microsoft.com/azure/azure-monitor/fundamentals/network-security-perimeter),
[Turn on health monitoring](https://learn.microsoft.com/azure/sentinel/enable-monitoring),
[Logic Apps SAS in trigger URLs](https://learn.microsoft.com/azure/logic-apps/logic-apps-securing-a-logic-app#generate-a-shared-access-signature-sas-key-or-token).

## What it builds

| Part | Module |
|---|---|
| VNet with an ASE subnet (delegated, /24) and a private endpoint subnet, both private subnets (no default outbound access) | `libre-devops/network/azurerm` |
| One NSG per subnet; an optional rule for a VNet runner; external mode: inbound 443 from `AzureSentinel` | `libre-devops/nsg/azurerm`, `libre-devops/nsg-rules/azurerm` |
| ASE v3. Internal mode: its `<ase>.appserviceenvironment.net` zone and `@`, `*`, `*.scm` records. External mode: a zone named after app 1's host name, its `@` record on app 1's private endpoint | `libre-devops/app-service-environment/azapi`, `libre-devops/private-dns-zone/azurerm`, `libre-devops/private-dns-records/azurerm` |
| One I1v2 Windows plan on the ASE, two Logic Apps with private runtime storage and Always On; external mode: access restrictions | `libre-devops/logic-app-standard/azurerm` |
| Eight runtime storage private endpoints, one package blob endpoint, one Azure Monitor endpoint and one vault endpoint, plus a `sites` endpoint for app 1 in external mode | `libre-devops/private-endpoint/azurerm` |
| Package account with a `deployments` container and a separate flow log account | `libre-devops/storage-account/azurerm` |
| RBAC vault with private DNS at `privatelink.vaultcore.azure.net` | `libre-devops/keyvault/azurerm` |
| VNet flow log to its own storage account | [network-watcher-flow-logs at 2ccbf83](https://github.com/libre-devops/terraform-azurerm-network-watcher-flow-logs/tree/2ccbf83dbf431f3efb2e38f0e16465afeb14be16) |
| Workspace with the `LogicAppPrivateProof_CL` table; workspace-based Application Insights | `libre-devops/log-analytics-workspace/azurerm`, `libre-devops/application-insights/azurerm` |
| DCE (public access off; ARM takes no identity on an endpoint) and logs ingestion DCR | `libre-devops/data-collection/azurerm` |
| Azure Monitor private link scope, ingestion private only | `libre-devops/monitor-private-link-scope/azurerm` |
| Network security perimeter | `libre-devops/network-security-perimeter/azurerm` |
| Diagnostic settings into the workspace for the perimeter, the vault, the ASE, the plan, both apps, the workspace, the DCR, the VNet, both NSGs, and each storage account and its services (Application Insights, private endpoints and private DNS zones are left out: see the comment in `main.tf`) | `libre-devops/diagnostic-settings/azurerm` |
| Role grants for the package writer, DCR publishers and a custom callback URL role on app 1, plus Responder and Automation Contributor in external mode | `libre-devops/role-assignment/azurerm` |
| External mode: Sentinel onboarding | `libre-devops/sentinel/azurerm` |
| External mode: Sentinel health monitoring (`SentinelHealth`) | `libre-devops/diagnostic-settings/azurerm` |
| External mode: the V2 `azuresentinel` connection and app 1's access policy | `libre-devops/api-connection/azapi` |
| External mode: the automation rule that runs the playbook | [`terraform-azapi-sentinel-automation-rules`](https://github.com/libre-devops/terraform-azapi-sentinel-automation-rules) 4.0.0, by git tag |
| External mode: Sentinel's service principal (a lookup) | `azuread_service_principal` data source |
| The runner's IP | `libre-devops/get-ip-address/external` |
| The workflows, one package per app | this module |

App 1 runs `private-proof` (every five minutes, one row to the DCE) and `called-by-peer` (a Request
trigger that writes a row naming its caller). App 2 runs `private-proof` and `call-peer`, which asks
ARM for app 1's trigger callback URL with its own identity and posts to it. That URL's host is app
1's default host name. In internal mode, `<app 1>.<ase>.appserviceenvironment.net`, which the
VNet-linked ASE zone resolves to the internal load balancer; in external mode,
`<app 1>.<ase>.p.azurewebsites.net`, which a VNet-linked zone of that exact name resolves to app
1's private endpoint. The URL is fetched at run time, so it is never in Terraform state, and secure
inputs and outputs keep its SAS out of run history.

In external mode app 1 also runs `sentinel-incident`, the playbook: Sentinel incident trigger, a
comment on the incident ("Handled by `<app 1>` on the ASE"), then a row to the DCE,
`sentinel incident <number>`.

The Sentinel resources need the `azuread` provider, with permission to read service principals in
Microsoft Graph, for the one lookup; internal mode reads nothing from it.

The workflows read the logs ingestion URI from the `LOGS_INGESTION_URI` app setting through
`parameters.json` (`@appsetting()` is documented there), so a rebuilt DCR changes an app setting,
not the package.

## What is private, and what still needs the runner's IP

The runtime accounts, vault, DCE and ingestion paths use private access. In internal mode
the apps and SCM sites sit behind the internal load balancer. In external mode both main sites
accept public HTTPS from `AzureSentinel` only and both SCM sites deny public access.
App 2 uses app 1's private endpoint in external mode.

### Outbound rules

The ASE subnet can reach its own subnet, the private endpoint subnet on TCP 443 and 445,
Microsoft Entra ID and ARM on TCP 443, and in external mode `AzureConnectors.UKSouth` on
TCP 443. Inbound TCP 20000 to 30000 within the ASE subnet permits worker traffic.
Both NSGs turn off the module's broad outbound allows and deny other outbound connections
at priority 4096. Return traffic is stateful. Verify cold starts and extension bundle loading
before relying on this list.

### Access from the runner

- Sign in to Azure CLI as the Terraform identity. Package upload and user delegation signing
  need blob access. The example grants Storage Blob Data Contributor on the package account.
  ZipDeploy starts through ARM and fetches the package privately. Shared key access is off.
- Host 5.2 writes each storage connection string through ARM. The runner needs
  `Microsoft.KeyVault/vaults/secrets/write`, permission to assign roles and create the custom
  role, and permission to purge the disposable vault. No vault data role is required for the
  runner. A user-assigned identity reads each app's own secret. Purge protection is off for
  this disposable proof only. Keep it on for persistent vaults.
- The runner profile includes the package account and, in internal mode, the workspace.
  By default it admits the runner's public IP and callers authenticated with managed
  identities from the subscription. Turn off `allow_subscription_identities` to remove
  that second rule. For a VNet runner, also turn off `allow_runner_ip`, supply its subnet
  in `runner_address_prefixes` and resolve `privatelink.blob.core.windows.net` privately.
- The private profile has no inbound rules. It contains the two runtime accounts, Key Vault
  and the internal DCE. In external mode the workspace and DCE stay outside the perimeter
  for [Sentinel](#option-3-sentinel-playbooks-on-an-external-ase). Internet ingestion stays off.
  External workspace queries require authentication and can come from any network.
- Both modes use Enforced associations. Changing to Learning allows fallback to each
  resource's firewall and changes what the proof tests. Neither mode selects the optional
  `SecuredByPerimeter` resource setting.

### Flow log coverage

The VNet flow log lives in `NetworkWatcherRG`. Its separate storage account disables public
access and shared keys, allows trusted Azure services and stays outside the perimeter.
Check delivery to storage: Network Watcher writes one blob an hour, appended every minute,
under the `insights-logs-flowlogflowevent` container. Microsoft lists App Service,
Functions and Logic Apps as [unsupported for VNet flow logs](https://learn.microsoft.com/azure/network-watcher/vnet-flow-logs-overview).
An empty log cannot prove isolation. Use the NSG rules, workflow results and private
ingestion evidence alongside perimeter diagnostics.

There is no traffic analytics. The [Network Watcher FAQ](https://learn.microsoft.com/azure/network-watcher/frequently-asked-questions)
says it is not supported for a Log Analytics workspace in a network security perimeter, where
internal mode puts the workspace, and it creates its own data collection endpoint and rule
(`NWTA-*`) in the workspace's resource group. Add a `traffic_analytics` block to the flow log
where the workspace sits outside any perimeter.

## How to verify

### Internal mode

Choose a fresh short Terraform workspace name before applying. Run these read-only checks
from `examples/private-ase` on the runner after the apply. Allow up to 30 minutes
for the first rows: a new role grant on the DCR can return 403 for that long, and the perimeter's
access logs are sampled every 30 minutes.

```bash
rg=$(terraform output -raw resource_group_name)
ws=$(terraform output -raw workspace_guid)

# 1. The content landed: each app's ZipDeploy record. Status 4 is success.
for id in $(terraform output -json logic_app_ids | jq -r '.[]'); do
  az rest --method get \
    --url "https://management.azure.com${id}/deployments?api-version=2024-04-01" \
    --query "value[].{id:name, status:properties.status, complete:properties.complete, end:properties.end_time}" \
    --output table
done

# 2. Rows arrived through the private DCE: a private-proof row from each app, and called-by-peer
#    rows from app 1 whose Message is "called by <app 2>" (the app-to-app call).
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "LogicAppPrivateProof_CL | summarize rows = count(), latest = max(TimeGenerated) by App, Workflow, Message"

# 3. The DCE has no public endpoint: prints Disabled.
az rest --method get \
  --url "https://management.azure.com$(terraform output -raw data_collection_endpoint_id)?api-version=2023-03-11" \
  --query properties.networkAcls.publicNetworkAccess --output tsv

# 4. The runtime accounts are off the public network; the package account denies by default with
#    no bypass.
az storage account list --resource-group "$rg" --output table \
  --query "[].{name:name, publicNetworkAccess:publicNetworkAccess, sharedKey:allowSharedKeyAccess, defaultAction:networkRuleSet.defaultAction, bypass:networkRuleSet.bypass}"

# 5. The ASE's mode: prints "Web, Publishing" for internal, "None" for external.
az appservice ase show --name "$(terraform output -raw ase_name)" --resource-group "$rg" \
  --query "{name:name, internalLoadBalancingMode:internalLoadBalancingMode}" --output table

# 6. The perimeter's access logs: Private rows (NspPrivateInboundAllowed) for the runtime accounts
#    show the apps reaching storage through their private endpoints; Denied rows show public
#    attempts the perimeter refused.
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "NSPAccessLogs | summarize events = sum(coalesce(Count, 1)) by Category, TrafficType, ResultAction, resource=tostring(split(ServiceResourceId, '/')[-1])"
```

### Checks for the revised proof in either mode

Record the resource names before destroy. Both
runtime accounts need a storage key for this host. The package and flow log accounts
should report shared keys off. Check that both app references resolve, the workspace
blocks local authentication, the ASE has internal encryption and a system identity,
both NSGs deny unmatched outbound connections, and both apps have FTPS disabled and HTTP/2
on. Avoid dumping app settings or state.

```bash
ase=$(terraform output -raw ase_name)
vault=$(az keyvault list -g "$rg" --query '[0].name' -o tsv)
flow="fl-vnet-${ase#ase-}"
az keyvault show -n "$vault" --query 'properties.{rbac:enableRbacAuthorization,access:publicNetworkAccess}' -o table
for id in $(terraform output -json logic_app_ids | jq -r '.[]'); do
  az rest --method get --url "https://management.azure.com${id}/config/configreferences/appsettings?api-version=2025-03-01" \
    --query 'value[].properties.{vault:vaultName,status:status}' -o table
done
az monitor log-analytics workspace list -g "$rg" --query '[].{workspace:name,localAuthDisabled:features.disableLocalAuth}' -o table
aseid=$(az resource list -g "$rg" --resource-type Microsoft.Web/hostingEnvironments --query '[0].id' -o tsv)
az rest --method get --url "https://management.azure.com${aseid}?api-version=2022-03-01" \
  --query "{identity:identity.type,encryption:properties.clusterSettings[?name=='InternalEncryption'].value | [0]}" -o table
az network nsg list -g "$rg" --query "[].{name:name,outboundDeny:securityRules[?name=='DenyAllOutbound'].priority | [0]}" -o table
for id in $(terraform output -json logic_app_ids | jq -r '.[]'); do
  az rest --method get --url "https://management.azure.com${id}/config/web?api-version=2024-04-01" \
    --query 'properties.{ftps:ftpsState,http2:http20Enabled,minTls:minTlsVersion,alwaysOn:alwaysOn}' -o table
done
az network watcher flow-log list --location uksouth --query "[?name=='$flow'].{name:name,enabled:enabled,state:provisioningState}" -o table
# Flow log delivery, read through ARM because the account has no public endpoint: Network Watcher
# creates this container with its first write, a few minutes after the flow log.
flowsa=$(az storage account list -g "$rg" --query "[?starts_with(name, 'stfl')].name | [0]" -o tsv)
az storage container-rm list --storage-account "$flowsa" -g "$rg" --query "[?name=='insights-logs-flowlogflowevent'].name" -o tsv
```

Check each workflow's latest run in addition to the rows. The four internal workflows
must all succeed. For each deployment, confirm that the [vault references](https://learn.microsoft.com/rest/api/appservice/web-apps/get-app-settings-key-vault-references)
belong to this vault. If the listing omits resolution status, inspect the individual
reference status in the app configuration before recording success.

To see a denial land in step 6, send one anonymous read to the package account from any network
other than the runner's (a phone hotspot will do). It returns 403 and is logged as
`NspPublicInboundPerimeterRulesDenied`:

```bash
curl -s -o /dev/null -w '%{http_code}\n' \
  "https://$(terraform output -raw package_storage_account_name).blob.core.windows.net/deployments?restype=container&comp=list"
```

### External mode

Steps 1 to 4 above apply unchanged, and step 5 prints `None`. The workspace is outside the
perimeter in this mode, so the queries work from any network that can sign in. Creating the test
incident is a write: the caller needs Microsoft Sentinel Responder or Contributor on the workspace,
which Learn lists for creating an incident by hand.

```bash
rg=$(terraform output -raw resource_group_name)
ws=$(terraform output -raw workspace_guid)
playbook=$(terraform output -raw sentinel_playbook_workflow_id)
rule=$(terraform output -raw sentinel_automation_rule_id)
app1=${playbook%%/workflows/*}
wsid=${rule%%/providers/Microsoft.SecurityInsights/*}

# 7. App 1's access restrictions: the main site denies by default with one Allow, SentinelAccess,
#    priority 1, tag AzureSentinel; the scm site denies by default and does not use the main rules.
az rest --method get --url "https://management.azure.com${app1}/config/web?api-version=2024-04-01" \
  --query "properties.{default:ipSecurityRestrictionsDefaultAction, rules:ipSecurityRestrictions[].[name, action, tag, ipAddress, priority], scmDefault:scmIpSecurityRestrictionsDefaultAction, scmUseMain:scmIpSecurityRestrictionsUseMain}" \
  --output json

# 8. The runner cannot reach app 1's public address: the ASE subnet's NSG admits 443 only from
#    AzureSentinel, so this times out and prints 000.
host=$(az rest --method get --url "https://management.azure.com${app1}?api-version=2024-04-01" \
  --query properties.defaultHostName --output tsv)
curl -s -o /dev/null --max-time 15 -w '%{http_code}\n' "https://${host}/"

# 9. Create a test incident. The automation rule runs the playbook on every new incident.
incident=$(cat /proc/sys/kernel/random/uuid)
az rest --method put \
  --url "https://management.azure.com${wsid}/providers/Microsoft.SecurityInsights/incidents/${incident}?api-version=2025-09-01" \
  --body '{"properties": {"title": "Option 3 proof", "severity": "Informational", "status": "New"}}' \
  --query "{number:properties.incidentNumber, created:properties.createdTimeUtc}" --output table

# 10. A few minutes later: the playbook's comment on the incident, "Handled by <app 1> on the ASE".
az rest --method get \
  --url "https://management.azure.com${wsid}/providers/Microsoft.SecurityInsights/incidents/${incident}/comments?api-version=2025-09-01" \
  --query "value[].{created:properties.createdTimeUtc, message:properties.message}" --output table

# 11. The playbook's row through the private DCE: Message "sentinel incident <number>".
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "LogicAppPrivateProof_CL | where Workflow == 'sentinel-incident' | project TimeGenerated, App, Message"

# 12. Sentinel's own record of the automation rule run and the playbook it triggered.
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "SentinelHealth | where SentinelResourceType == 'Automation rule' | project TimeGenerated, OperationName, SentinelResourceName, Status, Description, ExtendedProperties"
```

Reading the results:

- **A comment and a row:** option 3 works. Sentinel fetched the callback URL through ARM and
  reached the playbook through the `AzureSentinel` restriction, the playbook updated the incident
  with app 1's identity, and its row reached the workspace through the private DCE.
- **`Access control configuration restricts Microsoft Sentinel`** in `SentinelHealth`: the
  restriction blocked Sentinel. Learn lists this error, and its suggested action is to remove the
  restriction; for this proof, record it as option 3 failing in this shape.
- **`Microsoft Sentinel is missing permissions to run it`:** the Automation Contributor grant had not
  propagated, or Sentinel's service principal was looked up wrongly.
- **No `Automation rule run` event at all:** the rule did not fire. Learn says "When incident is
  created" covers an incident created by hand only while the workspace is not onboarded to the
  Microsoft Defender portal, and that incidents created by hand are not synchronised to it; it also
  says many new customers have been onboarded to it automatically since July 2025. In that case,
  run the playbook on the incident directly. The caller needs Microsoft Sentinel Playbook Operator
  on the resource group, and `SentinelHealth` then logs `Playbook was triggered`:

```bash
az rest --method post \
  --url "https://management.azure.com${wsid}/providers/Microsoft.SecurityInsights/incidents/${incident}/runPlaybook?api-version=2025-09-01" \
  --body "{\"logicAppsResourceId\": \"${playbook}\", \"tenantId\": \"$(az account show --query tenantId --output tsv)\"}"
```

The test incident stays in the workspace until the stack is destroyed.

Sources:
[Create incidents manually, and through the API](https://learn.microsoft.com/azure/sentinel/create-incident-manually),
[Incidents, Create Or Update](https://learn.microsoft.com/rest/api/securityinsights/incidents/create-or-update),
[Incident Comments, List](https://learn.microsoft.com/rest/api/securityinsights/incident-comments/list),
[Incidents, Run Playbook](https://learn.microsoft.com/rest/api/securityinsights/incidents/run-playbook),
[Automation rule triggers](https://learn.microsoft.com/azure/sentinel/automate-incident-handling-with-automation-rules),
[Monitor automation health](https://learn.microsoft.com/azure/sentinel/monitor-automation-health),
[SentinelHealth columns](https://learn.microsoft.com/azure/sentinel/health-table-reference),
[Access restriction 403](https://learn.microsoft.com/azure/app-service/app-service-ip-restrictions).

## Teardown

Destroy in the same workspace immediately after a run, including a failed apply.
Check that state is empty and the test group, ASE, custom role, role assignments, smart
detector rule and action group have gone. Check deleted workspaces and deleted vaults
for the proof names. The regional watcher is shared. Check the exact flow log separately.

```bash
terraform state list
az group exists --name "$rg"
az network watcher flow-log list --location uksouth --query "length([?name=='$flow'])" -o tsv
az keyvault list-deleted --query "length([?name=='$vault'])" -o tsv
```

## Live runs

Three internal-mode runs in UK South with Terraform 1.17.3 and azurerm 5.16.0, each destroyed
straight after. External mode has not been run.

| Run | Apply (UTC) | Code | Result |
|---|---|---|---|
| 1 | 18 December 2026, 20:14 to 20:44 | Example `1da4b44`, host module 5.1.1 | 104 resources. The hosts stayed in Error until `FUNCTIONS_WORKER_RUNTIME = dotnet` was set by hand; every check passed after that. The destroy hung on the ASE for 152 minutes and finished with a second destroy. |
| 2 | 19 December 2026, 00:02 to 00:33 | Example `a1c47c6`, host module 5.1.2 | Failed at 60 of 104 resources: the DCR was refused with `InvalidOutputTable`. The ASE built in 12 minutes 55 seconds on private subnets. The destroy finished cleanly; Azure deleted the ASE in 8 minutes 21 seconds. |
| 3 | 19 December 2026, 01:06 to 01:38 | Example `8db0768`, host module 5.1.2 | 104 resources, exit 0, every check passed with no manual step. The destroy hung on the ASE again and finished with a second destroy. Nothing was left. |

### What the runs proved (internal mode)

- ARM ZipDeploy reaches the Kudu site of an app on an internal ASE (status 4 on both apps, runs 1
  and 3), and the apps fetch the package through the blob private endpoint: the package account
  admits no public address but the runner's.
- The ASE builds on a private subnet (default outbound access off on both subnets, run 2 and 3),
  with the NSGs in place, and app 2 still reaches ARM from it (the `call-peer` workflow).
- Rows reach the workspace through the DCE and the private link scope with ingestion private only:
  a `private-proof` row from each app and a `called by <app 2>` row from app 1, first visible 5 to
  7 minutes after the runs.
- The callback URL's host is the ASE domain, resolves to the internal load balancer, and its
  certificate is accepted by the HTTP action (`call-peer` and `called-by-peer` Succeeded).
- The perimeter in Enforced mode lets the runner's upload and queries in and leaves the private
  endpoints alone (run 1: `NspPrivateInboundAllowed` for both runtime accounts,
  `NspPublicInboundPerimeterRulesAllowed` for the runner, no Denied rows).
- The ARM `hostruntime` path (workflow runs, host status, `listCallbackUrl`) answers for apps on
  an internal ASE, which Sentinel relies on in external mode.
- The subscription has Isolated v2 capacity in UK South.

Not checked: that Application Insights telemetry follows the private link scope path.

### Findings

1. **`FUNCTIONS_WORKER_RUNTIME = dotnet` is required on the ASE, and azurerm never sets it.**
   Without it every host failed with "Could not load type
   'System.Runtime.InteropServices.OSPlatform'". Learn's host settings page lists it as required
   for every Standard app. Fixed by default in the host module 5.1.2; run 3 needed no manual step.
2. **Application Insights creates two resources outside state** (a smart detector rule and an
   action group) that block the resource group delete. The provider block sets
   `prevent_deletion_if_contains_resources = false`.
3. **A soft-deleted workspace comes back with its old table.** azurerm only soft-deletes a
   workspace by default, and an apply under the same name within 14 days recovers it. In run 2 the
   DCR then failed with `InvalidOutputTable` on the recovered table. The provider block now purges
   the workspace on destroy; run 3 built the DCR in 4 seconds on a new workspace.
4. **The ASE delete hang is a race in azurerm's poller.** azurerm deletes the ASE, gets HTTP 202
   with a `Location` header at `.../hostingEnvironments/<ase>/operations/<id>`, and polls it every
   20 seconds. That URL is a child of the ASE. Run 2: HTTP 202 23 times, then HTTP 200 with an
   empty body, done. Run 3: HTTP 202 from 01:49:20, then HTTP 404 `ResourceNotFound` for the ASE
   from 01:56:30, because the ASE was already gone, and azurerm treats a 404 as still in progress,
   so it would have polled for its 6 hour delete timeout. Interrupt once and destroy again (see
   [Cost and time](#cost-and-time)). The ASE module limits the wait to 90 minutes from 5.1.0, and
   the azapi ASE module deletes through a different poller.
5. **Timings.** ASE create 10 minutes 32 seconds to 12 minutes 55 seconds (Learn: "usually about an
   hour"). Plan and apps on the ASE 16 minutes 40 seconds to 17 minutes 54 seconds (Learn: "about
   20 minutes"). Whole apply about 30 minutes. ASE delete in Azure 7 to 8.5 minutes (Learn
   publishes no figure).
6. **Changes since run 3 await live verification.** The earlier run had no ASE internal
   encryption, no Key Vault, shared keys on all three storage accounts, and only perimeter
   diagnostics. The new plans enable internal encryption and managed identities, use
   AzAPI for the ASE, add a private vault and diagnostics, sign packages by user
   delegation, disable workspace local authentication, restrict outbound traffic and
   configure VNet flow logs. App 2 has a custom role limited to listing callback URLs on
   app 1. The two runtime accounts still need keys. See the [keyless design](KEYLESS-HOST.md).

## What only a live run proves

Internal mode still needs to prove the revised deployment, cold start, vault references,
custom role, private ingestion with the Enforced profiles, flow log delivery and AzAPI
teardown. A plan and a delete replay do not establish these results.

External mode, which a run would prove or disprove:

- that Sentinel reaches a Standard playbook on an external ASE through the `AzureSentinel` NSG rule
  and access restriction (the two-hop flow above, which is inferred);
- that ARM ZipDeploy still works with the scm site denying all public traffic
  (`scm_ip_restriction_default_action`);
- that the automation rule accepts the `Microsoft.Web/sites/<app>/workflows/<name>` id and that
  Sentinel's service principal can list its callback URL with Automation Contributor alone;
- that the V2 `azuresentinel` connection works with the `https://management.core.windows.net/`
  audience and an access policy for app 1's identity, and that Responder lets it add the comment;
- that app 2 reaches app 1 through app 1's private endpoint by a zone named after app 1's host
  name, and that the certificate for `*.<ase>.p.azurewebsites.net` is accepted there;
- that the DCE, outside the perimeter, still takes rows only through the private link scope;
- that an incident created through the API fires "When incident is created" on this workspace.

What a run cannot prove:

- that only Sentinel can reach the playbook: the `AzureSentinel` tag covers Sentinel's ranges for
  every tenant, so the trigger URL's shared access signature is the remaining control;
- that the scm deny holds against every deploy path, only that this module's ARM ZipDeploy does or
  does not pass it;
- anything about the Defender portal beyond the fallback above, or about analytics rules creating
  incidents: the proof creates its incident by hand;
- that the route stays supported: the access restriction page marks the new version of access
  restriction policies as preview.

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
# Two Logic App Standard apps on an App Service Environment v3, in one of two modes (ase_mode):
#
#   internal  (the default) An internal (ILB) ASE with nothing on a public endpoint that does not
#             have to be: runtime storage, the deployment package, the Azure Monitor ingestion path
#             and app-to-app calls all go through the VNet.
#   external  Option 3 for Microsoft Sentinel: an external ASE whose apps answer on a public address
#             that admits only the AzureSentinel service tag, Sentinel onboarded on the workspace,
#             and a Sentinel incident playbook on app 1 that an automation rule runs. Runtime
#             storage, the package fetch and the DCE stay private, and app 2 still reaches app 1
#             privately, through app 1's own private endpoint.
#
# Every supporting resource comes from a libre-devops module; this module (source "../../")
# deploys the workflows.
#
# COST AND TIME: read before applying. Not part of the CI self-test, on purpose.
#   - Allow 60 to 90 minutes for a short proof including deletion. Azure can take hours.
#     Switching the mode replaces the ASE.
#   - An ASE v3 bills at least one Windows I1v2 instance per hour, even when it is empty; the one
#     I1v2 plan below is that instance, so the charge is not added twice.
#   - UK South retail prices from https://prices.azure.com/api/retail/prices on 18 Dec 2026
#     (pay as you go, before tax): Windows I1v2 GBP 0.4308 (USD 0.565) per hour; a private
#     endpoint GBP 0.0076 (USD 0.01) per hour, eleven here (twelve in external mode); a private DNS
#     zone GBP 0.3813 (USD 0.50) per month, ten here, plus GBP 0.305 per million queries; Log
#     Analytics ingestion GBP 2.196 per GB after the free allowance.
#   - External mode adds Microsoft Sentinel analysis at GBP 4.1023 (USD 5.38) per GB, with the
#     first 10 GB a day free for 31 days on a newly enabled workspace (Learn), and a Standard
#     connector action, GBP 0.0001 (USD 0.000125), for each Sentinel connector call: pennies.
#   - Budget GBP 1 to 2 for a short run at low volume. Allow for Key Vault operations and flow
#     log storage. A forgotten I1v2 instance alone is about GBP 315 a month.
#   - NSGs, the network security perimeter, the private link scope, the DCE and the DCR have no
#     meter in the retail price list.
#   - Destroy straight after the proof, and check that nothing is left behind.
#
# Read the README's "How to verify" before applying: the proof is read-only commands against
# what this builds (and, in external mode, one test incident), not the apply succeeding. Blocks
# are ordered by dependency, top to bottom.
locals {
  location = "uksouth"

  # external builds option 3 (see the header); internal, the default, the fully private proof.
  external = var.ase_mode == "external"

  rg_name   = "rg-${var.short}-${var.loc}-${terraform.workspace}-002"
  vnet_name = "vnet-${var.short}-${var.loc}-${terraform.workspace}-002"
  snet_ase  = "snet-ase-${local.vnet_name}"
  snet_pep  = "snet-pep-${local.vnet_name}"
  nsg_ase   = "nsg-ase-${var.short}-${var.loc}-${terraform.workspace}-002"
  nsg_pep   = "nsg-pep-${var.short}-${var.loc}-${terraform.workspace}-002"
  ase_name  = "ase-${var.short}-${var.loc}-${terraform.workspace}-002"
  plan_name = "asp-${var.short}-${var.loc}-${terraform.workspace}-002"

  # The ASE's domain suffix, every app's default host name being <app>.<suffix>. Learn gives one per
  # VIP type: <name>.appserviceenvironment.net for an internal ASE, <name>.p.azurewebsites.net for
  # an external one.
  ase_zone = local.external ? "${local.ase_name}.p.azurewebsites.net" : "${local.ase_name}.appserviceenvironment.net"

  # App 1 runs the scheduled proof and takes calls from app 2; app 2 runs the scheduled proof and
  # calls app 1 (over the internal load balancer, or in external mode through app 1's private
  # endpoint). In external mode app 1 also hosts the Sentinel playbook.
  logic_app_1 = "logic-${var.short}-${var.loc}-${terraform.workspace}-11"
  logic_app_2 = "logic-${var.short}-${var.loc}-${terraform.workspace}-12"

  # External mode only. App 1's default host name, which a VNet-linked zone of exactly that name
  # points at app 1's private endpoint; the playbook workflow; and the Microsoft Sentinel
  # connection the workflow names as its referenceName.
  app_1_host          = "${local.logic_app_1}.${local.ase_zone}"
  playbook_workflow   = "sentinel-incident"
  sentinel_connection = "azuresentinel"

  sa_name    = "st${var.short}${var.loc}${terraform.workspace}002"
  fl_sa_name = "stfl${var.short}${var.loc}${terraform.workspace}002"
  vault_name = "kv-${var.short}-${var.loc}-${terraform.workspace}-002"
  container  = "deployments"
  law_name   = "law-${var.short}-${var.loc}-${terraform.workspace}-002"
  appi_name  = "appi-${var.short}-${var.loc}-${terraform.workspace}-002"
  dce_name   = "dce-${var.short}-${var.loc}-${terraform.workspace}-002"
  dcr_name   = "dcr-${var.short}-${var.loc}-${terraform.workspace}-002"
  ampls_name = "ampls-${var.short}-${var.loc}-${terraform.workspace}-002"
  nsp_name   = "nsp-${var.short}-${var.loc}-${terraform.workspace}-002"

  address_space = "10.40.0.0/23"
  ase_prefix    = "10.40.0.0/24"
  pep_prefix    = "10.40.1.0/25"

  # The custom table the workflows write to, and the DCR stream that feeds it.
  proof_table  = "LogicAppPrivateProof_CL"
  proof_stream = "Custom-${local.proof_table}"

  # Storage (blob, file, queue, table) for the runtime and package accounts; the Azure Monitor
  # private link scope's five (blob is shared with storage); the vault and the ASE domain.
  # Internal mode: the ASE's own zone, which makes its apps and their scm sites resolve to the
  # internal load balancer. External mode: an external ASE's apps are in public DNS already, so
  # the only zone is app 1's own host name, pointing at its private endpoint for app 2's calls.
  private_dns_zones = [
    "privatelink.agentsvc.azure-automation.net",
    "privatelink.blob.core.windows.net",
    "privatelink.file.core.windows.net",
    "privatelink.monitor.azure.com",
    "privatelink.ods.opinsights.azure.com",
    "privatelink.oms.opinsights.azure.com",
    "privatelink.queue.core.windows.net",
    "privatelink.table.core.windows.net",
    "privatelink.vaultcore.azure.net",
    local.external ? local.app_1_host : local.ase_zone,
  ]

  # Logs ingestion API: <DCE logs ingestion endpoint>/dataCollectionRules/<DCR immutable id>/
  # streams/<stream>?api-version=2023-01-01. It goes into an app setting, so the workflows read it
  # at run time and the package does not change when the DCR is rebuilt.
  logs_ingestion_uri = format(
    "%s/dataCollectionRules/%s/streams/%s?api-version=2023-01-01",
    module.data_collection.data_collection_endpoints[local.dce_name].logs_ingestion_endpoint,
    module.data_collection.data_collection_rule_immutable_ids[local.dcr_name],
    local.proof_stream,
  )

  # parameters.json is the documented place for @appsetting(): the workflows read the URI as
  # @parameters('logs_ingestion_uri').
  parameters_json = jsonencode({
    logs_ingestion_uri = {
      type  = "String"
      value = "@appsetting('LOGS_INGESTION_URI')"
    }
  })
}

module "tags" {
  source  = "libre-devops/tags/azurerm"
  version = "~> 4.0"

  cost_centre     = "1888/67"
  owner           = "platform@example.com"
  deployed_branch = var.deployed_branch
  deployed_repo   = var.deployed_repo
  additional_tags = { Application = "terraform-azapi-logic-app-standard-workflows" }
}

module "rg" {
  source  = "libre-devops/rg/azurerm"
  version = "~> 5.0"

  resource_groups = [{ name = local.rg_name, location = local.location, tags = module.tags.tags }]
}

# The public egress IP of whatever runs Terraform. It is the one public address let in: on the
# package account (the upload is a data-plane write from the runner) and, through the network
# security perimeter, on the workspace for the verification queries.
module "runner_ip" {
  source  = "libre-devops/get-ip-address/external"
  version = "~> 4.0"
}

module "network" {
  source  = "libre-devops/network/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  vnet_name     = local.vnet_name
  address_space = [local.address_space]

  subnets = {
    # The ASE's own subnet: delegated, nothing else in it, /24 as Microsoft recommends. The apps'
    # inbound (the internal load balancer) and outbound traffic both start here. A private subnet,
    # the network module's default (no default outbound access, which Azure is retiring). Learn
    # says the setting does not apply to a subnet delegated to a PaaS service, whose outbound the
    # service manages, so the ASE keeps its own outbound addresses either way. An estate fixes
    # them with a NAT gateway or a route to a firewall, both supported on an ASE v3 subnet.
    (local.snet_ase) = {
      address_prefixes = [local.ase_prefix]
      delegations      = ["Microsoft.Web/hostingEnvironments"]
    }

    # Every private endpoint: runtime storage, the package, Key Vault and the Azure Monitor private
    # link scope. Private endpoint network policies on, so the NSG below applies to them.
    (local.snet_pep) = {
      address_prefixes                  = [local.pep_prefix]
      private_endpoint_network_policies = "Enabled"
    }
  }
}


# The NSG module denies inbound by default. Disable its broad outbound service tags and
# explicitly deny all other outbound traffic on both subnets. NSGs allow response traffic.
#
# ASE subnet: app traffic on 80 and 443 from the VNet (which covers app-to-app calls through the
# internal load balancer), and the Azure Load Balancer health probe on 80, which Microsoft lists
# as the one rule an ASE v3 needs to stay operational. An ASE v3 has no management inbound.
#
# External mode adds HTTPS from the AzureSentinel service tag, which Learn lists as usable in NSG
# rules, inbound. Nothing else on the internet reaches the front ends, so the apps' own access
# restrictions (AzureSentinel only, below) are the second layer, not the only one.
module "nsg_ase" {
  source  = "libre-devops/nsg/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  name                         = local.nsg_ase
  apply_default_outbound_rules = false

  security_rules = merge({
    "AllowAppTrafficFromVirtualNetwork" = {
      priority                   = 100
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = ["80", "443"]
      source_address_prefix      = "VirtualNetwork"
      destination_address_prefix = local.ase_prefix
    }
    "AllowLoadBalancerHealthProbe" = {
      priority                   = 110
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "80"
      source_address_prefix      = "AzureLoadBalancer"
      destination_address_prefix = local.ase_prefix
    }

    # Learn (Standard with private endpoints, outbound ports): TCP 20000-30000 between the Standard
    # nodes. Only matters above one instance; DenyAllInbound blocks it today.
    "AllowWorkerTrafficWithinAseSubnet" = {
      priority                   = 130
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "20000-30000"
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = local.ase_prefix
    }

    # The ASE's own subnet: app 2 to app 1 over the internal load balancer, node-to-node traffic
    # (Learn, Standard private endpoint ports: 20000-30000), and the ASE's infrastructure, which Learn
    # says scales inside this subnet (ASE networking, subnet requirements).
    "AllowWithinAseSubnetOutbound" = {
      priority                   = 200
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = local.ase_prefix
    }

    # Every private endpoint: runtime storage (443, and 445 for the content share), the package
    # blob, Key Vault, the Azure Monitor private link scope (DCE and Application Insights), and in external mode
    # app 1's sites endpoint. Learn (Standard private endpoint ports; private storage on an ASE).
    "AllowPrivateEndpointsOutbound" = {
      priority                   = 210
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = ["443", "445"]
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = local.pep_prefix
    }

    # Managed identity tokens. Learn (ASE networking, network routing) lists the identity endpoint,
    # "for example Microsoft Entra ID", among an app's dependencies.
    "AllowEntraIdOutbound" = {
      priority                   = 220
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = "AzureActiveDirectory"
    }

    # App 2's call-peer workflow asks management.azure.com for app 1's callback URL. Learn (service
    # tags): AzureResourceManager, outbound.
    "AllowArmOutbound" = {
      priority                   = 230
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = "AzureResourceManager"
    }

    }, var.deny_other_outbound ? {
    # Everything else, the internet, other Azure customers and any peered network included.
    "DenyAllOutbound" = {
      priority                   = 4096
      direction                  = "Outbound"
      access                     = "Deny"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = "*"
      destination_address_prefix = "*"
    }
    } : {}, local.external ? {
    # External mode: the Microsoft Sentinel connection runs in the managed connector service. Learn
    # (Standard outbound through VNet integration): allow "all managed connector IP addresses" in the
    # region; the AzureConnectors tag can be regional (service tags).
    "AllowManagedConnectorsOutbound" = {
      priority                   = 240
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = "AzureConnectors.UKSouth"
    }

    "AllowHttpsFromAzureSentinel" = {
      priority                   = 120
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
      source_address_prefix      = "AzureSentinel"
      destination_address_prefix = local.ase_prefix
    }
  } : {})

  subnet_associations = { (local.snet_ase) = module.network.subnet_ids[local.snet_ase] }
}

# Private endpoint subnet: HTTPS (blob, queue, table, Azure Monitor) and SMB (the Azure Files
# content share) from the ASE subnet, nothing else.
module "nsg_pep" {
  source  = "libre-devops/nsg/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  name                         = local.nsg_pep
  apply_default_outbound_rules = false

  security_rules = merge({
    "AllowHttpsAndSmbFromAse" = {
      priority                   = 100
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = ["443", "445"]
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = local.pep_prefix
    }
    }, var.deny_other_outbound ? {
    "DenyAllOutbound" = {
      priority                   = 4096
      direction                  = "Outbound"
      access                     = "Deny"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = "*"
      destination_address_prefix = "*"
    }
  } : {})

  subnet_associations = { (local.snet_pep) = module.network.subnet_ids[local.snet_pep] }
}

# A runner inside the VNet (or a peered one) uploading the package with allow_runner_ip = false
# reaches the package account's blob endpoint here, so it needs its own allow. Layered onto the
# NSG with the nsg-rules module, which leaves the nsg module's rules alone; only called when
# runner_address_prefixes is set.
module "nsg_pep_runner_rules" {
  source  = "libre-devops/nsg-rules/azurerm"
  version = "~> 5.1"
  count   = length(var.runner_address_prefixes) > 0 ? 1 : 0

  network_security_group_id = module.nsg_pep.id

  security_rules = {
    "AllowHttpsFromVnetRunner" = {
      priority                   = 200
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
      source_address_prefixes    = var.runner_address_prefixes
      destination_address_prefix = local.pep_prefix
    }
  }
}

# Every zone in one call, linked to the VNet. In an estate these live in the hub: give the
# private-endpoint module the hub's zone ids instead of creating them here.
module "private_dns_zone" {
  source  = "libre-devops/private-dns-zone/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  tags              = module.tags.tags

  private_dns_zones = { for z in local.private_dns_zones : z => {} }

  default_vnet_links = {
    (local.vnet_name) = { virtual_network_id = module.network.vnet_id }
  }
}

# The ASE. Internal mode: its apps have no public endpoint at all; they answer on the internal load
# balancer's IP in the ASE subnet, and so do their scm (Kudu) sites. External mode (load balancing
# mode None): the apps and scm sites answer on a public inbound address and are put into public
# DNS by the platform, and private endpoints are allowed for apps, which Learn requires before an
# app on an ASE v3 can have one.
module "app_service_environment" {
  source  = "libre-devops/app-service-environment/azapi"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  tags              = module.tags.tags

  app_service_environments = {
    (local.ase_name) = {
      subnet_id                              = module.network.subnet_ids[local.snet_ase]
      internal_load_balancing_mode           = local.external ? "None" : "Web, Publishing"
      allow_new_private_endpoint_connections = local.external
      cluster_settings = {
        "DisableTls1.0" = "1"
      }
    }
  }
}

# The workspace and the custom table the proof rows land in. Ingestion from the internet is off,
# so rows only arrive through the private link scope; queries stay open (and the perimeter lets
# the runner's IP in) so the proof can be read from outside.
module "log_analytics" {
  source  = "libre-devops/log-analytics-workspace/azurerm"
  version = "~> 5.3"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  log_analytics_workspaces = {
    (local.law_name) = {
      retention_in_days              = 30
      internet_ingestion_access_type = "Disabled"
      internet_query_access_type     = "Enabled"

      custom_tables = [
        {
          name = local.proof_table
          columns = [
            { name = "TimeGenerated", type = "dateTime" },
            { name = "App", type = "string" },
            { name = "Workflow", type = "string" },
            { name = "Message", type = "string" },
          ]
        }
      ]
    }
  }
}

# Workspace-based Application Insights for both apps: Entra ingestion only (no instrumentation
# key), and no ingestion from the internet, so the apps' telemetry also goes through the scope.
module "application_insights" {
  source  = "libre-devops/application-insights/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags
  workspace_id      = module.log_analytics.workspace_ids[local.law_name]

  application_insights = {
    (local.appi_name) = {
      application_type           = "web"
      internet_ingestion_enabled = false
      internet_query_enabled     = true
    }
  }
}

# The data collection endpoint the workflows post to, with its public endpoint off, and the
# logs ingestion DCR that maps the stream onto the custom table. The table has to exist before
# the DCR, hence the depends_on.
#
# The azurerm module: azurerm can express everything this endpoint and rule need, so there is no
# gap for azapi to fill. The endpoint has no managed identity, because ARM takes none on
# Microsoft.Insights/dataCollectionEndpoints: a request with one is refused with
# CannotSetResourceIdentity, "The supported types are 'None'", on every API version up to
# 2024-03-11 (found in run 4 and repeated with az deployment group validate, which creates
# nothing). Runs 1 and 3 ingested through an endpoint with no identity in an Enforced perimeter.
module "data_collection" {
  source  = "libre-devops/data-collection/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  data_collection_endpoints = {
    (local.dce_name) = {
      description                   = "Logs ingestion for the private ASE proof, reached only through the private link scope."
      public_network_access_enabled = false

      # Explicit, because module 5.1.0 patches a system-assigned identity on by default, and ARM
      # refuses it. None means no patch.
      identity = { type = "None" }
    }
  }

  data_collection_rules = {
    (local.dcr_name) = {
      description              = "Maps the private ASE proof stream onto ${local.proof_table}."
      data_collection_endpoint = local.dce_name

      stream_declarations = {
        (local.proof_stream) = {
          columns = [
            { name = "TimeGenerated", type = "datetime" },
            { name = "App", type = "string" },
            { name = "Workflow", type = "string" },
            { name = "Message", type = "string" },
          ]
        }
      }

      destinations = {
        log_analytics = [
          { name = "proof", workspace_resource_id = module.log_analytics.workspace_ids[local.law_name] }
        ]
      }

      data_flows = [
        {
          streams       = [local.proof_stream]
          destinations  = ["proof"]
          transform_kql = "source"
          output_stream = local.proof_stream
        }
      ]
    }
  }

  depends_on = [module.log_analytics]
}

# The Azure Monitor private link scope: ingestion private only (the DCE, the workspace and
# Application Insights take data only through the scope's private endpoint), queries open.
module "monitor_private_link_scope" {
  source  = "libre-devops/monitor-private-link-scope/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  tags              = module.tags.tags

  private_link_scopes = {
    (local.ampls_name) = {
      ingestion_access_mode = "PrivateOnly"
      query_access_mode     = "Open"
    }
  }

  scoped_services = {
    (local.law_name)  = { scope = local.ampls_name, linked_resource_id = module.log_analytics.workspace_ids[local.law_name] }
    (local.dce_name)  = { scope = local.ampls_name, linked_resource_id = module.data_collection.data_collection_endpoint_ids[local.dce_name] }
    (local.appi_name) = { scope = local.ampls_name, linked_resource_id = module.application_insights.ids[local.appi_name] }
  }
}

# The scope's private endpoint. The module's zone table registers it in all five Azure Monitor
# zones, which is where the DCE's ingestion name and the Application Insights ingestion name
# resolve to private addresses. One scope per VNet's DNS: with ingestion PrivateOnly, Azure
# Monitor resources outside the scope cannot be reached from this VNet.
module "monitor_private_endpoint" {
  source  = "libre-devops/private-endpoint/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  private_dns_zone_ids_by_name = module.private_dns_zone.private_dns_zone_ids

  private_endpoints = {
    "ampls" = {
      subnet_id           = module.network.subnet_ids[local.snet_pep]
      auto_dns_zone_group = true
      private_service_connection = {
        private_connection_resource_id = module.monitor_private_link_scope.private_link_scope_ids[local.ampls_name]
        subresource_names              = ["azuremonitor"]
      }
    }
  }
}

# The host writes each storage connection string over ARM. Each app reads only its own
# secret over the private endpoint using a dedicated user-assigned identity.
module "keyvault" {
  source  = "libre-devops/keyvault/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  key_vaults = {
    (local.vault_name) = {
      public_network_access_enabled = false
      network_acls                  = { bypass = "None" }

      # Disposable proof only. Purge the vault and both secrets during teardown.
      purge_protection_enabled = false
    }
  }
}

module "vault_private_endpoint" {
  source  = "libre-devops/private-endpoint/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  private_dns_zone_ids_by_name = module.private_dns_zone.private_dns_zone_ids

  private_endpoints = {
    "vault" = {
      subnet_id           = module.network.subnet_ids[local.snet_pep]
      auto_dns_zone_group = true
      private_service_connection = {
        private_connection_resource_id = module.keyvault.ids[local.vault_name]
        subresource_names              = ["vault"]
      }
    }
  }
}

# The HOST: one Isolated v2 plan on the ASE and two apps on it. private_storage takes each app's
# runtime account off the public network and hands back its four storage private endpoint
# connections. An app on an ASE takes no virtual_network_subnet_id: it is already in the VNet.
#
# External mode sets each app's access restrictions to Microsoft's documented playbook pattern:
# public access on, unmatched traffic denied, and one Allow rule for the AzureSentinel service
# tag. public_network_access is set explicitly because Learn says an unset value turns public
# access off once the app has a private endpoint, which app 1 has in this mode. The scm site
# denies everything public by default (scm_ip_restriction_default_action) and does not inherit the
# main site's rules, so Sentinel's address range is not let into Kudu.
module "logic_app_standard" {
  source  = "libre-devops/logic-app-standard/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  service_plans = {
    (local.plan_name) = {
      sku_name                   = "I1v2"
      app_service_environment_id = module.app_service_environment.ids[local.ase_name]
    }
  }

  logic_apps = {
    for app in [local.logic_app_1, local.logic_app_2] : app => {
      service_plan_key     = local.plan_name
      private_storage      = true
      storage_key_vault_id = module.keyvault.ids[local.vault_name]

      # The system identity (the module's default) signs the Application Insights telemetry,
      # the posts to the DCE and, on app 2, the listCallbackUrl call to ARM.
      app_insights_connection_string       = module.application_insights.connection_strings[local.appi_name]
      app_insights_id                      = module.application_insights.ids[local.appi_name]
      grant_app_insights_metrics_publisher = true

      # An App Service Environment sets both of these on its apps. Declaring them keeps later plans
      # free of an in-place update of each app.
      vnet_content_share_enabled = true

      app_settings = {
        LOGS_INGESTION_URI     = local.logs_ingestion_uri
        WEBSITE_VNET_ROUTE_ALL = "1"
      }

      public_network_access = local.external ? "Enabled" : null

      # An Isolated v2 plan is a dedicated plan: without Always On the host idles and the
      # Recurrence triggers stop. 5.1.1 of the host module defaults this for Isolated plans;
      # set here so 5.1.0 behaves the same. Every other key is null or empty in internal mode, so
      # that mode plans exactly as it did before ase_mode existed.
      site_config = {
        always_on = true

        # Two settings the security review asked for that the host module does not default yet.
        # FTPS off: the content arrives through ARM ZipDeploy and FTP basic authentication is
        # already off, so nothing uses it. HTTP/2 on for the apps' own endpoints.
        ftps_state    = "Disabled"
        http2_enabled = true

        ip_restriction_default_action = local.external ? "Deny" : null
        ip_restrictions = local.external ? [{
          name        = "SentinelAccess"
          description = "Admits Microsoft Sentinel only: the playbook access restriction Microsoft documents."
          action      = "Allow"
          priority    = 1
          service_tag = "AzureSentinel"
        }] : []

        scm_ip_restriction_default_action = local.external ? var.scm_ip_restriction_default_action : null
        scm_use_main_ip_restriction       = local.external ? false : null
      }
    }
  }

  # Wait for storage, the vault, the Azure Monitor endpoint and the zone links so
  # the first start can reach storage and send telemetry privately.
  app_dependency_ids = concat(
    values(module.storage_private_endpoints.ids),
    values(module.vault_private_endpoint.ids),
    values(module.monitor_private_endpoint.ids),
    values(module.private_dns_zone.vnet_link_ids),
  )
}

# Blob, file, queue and table endpoints on each app's runtime account: eight endpoints.
module "storage_private_endpoints" {
  source  = "libre-devops/private-endpoint/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  private_dns_zone_ids_by_name = module.private_dns_zone.private_dns_zone_ids

  private_endpoints = {
    for k, connection in module.logic_app_standard.storage_private_endpoint_connections : k => {
      subnet_id                  = module.network.subnet_ids[local.snet_pep]
      auto_dns_zone_group        = true
      private_service_connection = connection
    }
  }
}

# External mode only: a private endpoint for app 1 (the sites sub-resource), which Learn allows on
# an ASE v3 once the ASE allows new private endpoint connections. Access restrictions are not
# evaluated for traffic through a private endpoint, so app 2's call reaches app 1 here although
# app 1's public address admits only Sentinel. No zone group: Learn documents the
# privatelink.azurewebsites.net zone for the multitenant service's names, and nothing for an ASE
# app's, so the record goes in a zone named after app 1's own host name instead (below).
module "app_1_private_endpoint" {
  source  = "libre-devops/private-endpoint/azurerm"
  version = "~> 5.1"
  count   = local.external ? 1 : 0

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  private_endpoints = {
    "app-1-sites" = {
      subnet_id           = module.network.subnet_ids[local.snet_pep]
      dns_zone_group_mode = "none"
      private_service_connection = {
        private_connection_resource_id = module.logic_app_standard.logic_app_ids[local.logic_app_1]
        subresource_names              = ["sites"]
      }
    }
  }
}

# The records in the ASE-domain zone. Internal mode: <ase>.appserviceenvironment.net resolves to
# the internal load balancer inside the VNet, for the apex, every app (*) and every scm site
# (*.scm). External mode: the zone is app 1's own host name, <app 1>.<ase>.p.azurewebsites.net,
# and its apex points at app 1's private endpoint, so app 2's call to app 1 stays in the VNet
# while every other name in the ASE's domain still resolves through public DNS.
module "ase_dns_records" {
  source  = "libre-devops/private-dns-records/azurerm"
  version = "~> 5.0"

  private_dns_zone_id = module.private_dns_zone.private_dns_zone_ids[local.external ? local.app_1_host : local.ase_zone]
  tags                = module.tags.tags

  a_records = local.external ? {
    "@" = { records = [module.app_1_private_endpoint[0].private_ip_addresses["app-1-sites"]] }
    } : {
    "@"     = { records = module.app_service_environment.internal_inbound_ip_addresses[local.ase_name] }
    "*"     = { records = module.app_service_environment.internal_inbound_ip_addresses[local.ase_name] }
    "*.scm" = { records = module.app_service_environment.internal_inbound_ip_addresses[local.ase_name] }
  }
}

# The apps fetch the package through the blob private endpoint using a user delegation SAS.
# The storage firewall denies by default with no bypass. The runner profile below can also
# admit subscription managed identities. Turn both runner flags off for private access only.
module "package_storage" {
  source  = "libre-devops/storage-account/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  storage_accounts = {
    (local.sa_name) = {
      public_network_access_enabled = var.allow_runner_ip

      # A service SAS is signed with the account key, so that path needs shared keys on.
      shared_access_key_enabled = var.package_sas_type == "service"

      network_rules = {
        default_action = "Deny"
        bypass         = ["None"]
        ip_rules       = var.allow_runner_ip ? [module.runner_ip.public_ip_address] : []
      }

      containers = {
        (local.container) = {}
      }
    }
  }
}

module "package_private_endpoint" {
  source  = "libre-devops/private-endpoint/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  private_dns_zone_ids_by_name = module.private_dns_zone.private_dns_zone_ids

  private_endpoints = {
    "package-blob" = {
      subnet_id           = module.network.subnet_ids[local.snet_pep]
      auto_dns_zone_group = true
      private_service_connection = {
        private_connection_resource_id = module.package_storage.ids[local.sa_name]
        subresource_names              = ["blob"]
      }
    }
  }
}

# Azure normally provisions the regional watcher with the first VNet. The flow log lives
# in the watcher group. Check that separately on destroy. App Service and Logic Apps are
# outside the documented coverage of VNet flow logs.
#
# No traffic analytics, on purpose. Learn (Network Watcher FAQ): it is "currently not supported"
# for a Log Analytics workspace in a network security perimeter, which is where internal mode puts
# the workspace, and it creates its own data collection endpoint and rule (NWTA-*) in the
# workspace's resource group, outside this configuration. Add a traffic_analytics block to the
# flow log where the workspace sits outside any perimeter.
#
# The watcher's id is written out, not read. Azure creates NetworkWatcher_<region> in
# NetworkWatcherRG with the first virtual network in a region, and a data source that waits for
# the network is read again whenever the network changes, which replaces the flow log.
locals {
  network_watcher_id = "/subscriptions/${data.azurerm_client_config.current.subscription_id}/resourceGroups/NetworkWatcherRG/providers/Microsoft.Network/networkWatchers/NetworkWatcher_${local.location}"
}

module "flow_log_storage" {
  source  = "libre-devops/storage-account/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  storage_accounts = {
    (local.fl_sa_name) = {
      public_network_access_enabled = false
      network_rules                 = { default_action = "Deny", bypass = ["AzureServices"] }
      # Network Watcher owns the retention policy. Keep this account outside the
      # perimeter because Enforced mode ignores the trusted service bypass.
    }
  }
}

module "flow_logs" {
  source = "git::https://github.com/libre-devops/terraform-azurerm-network-watcher-flow-logs.git?ref=2ccbf83dbf431f3efb2e38f0e16465afeb14be16"

  network_watcher_id = local.network_watcher_id
  location           = local.location
  tags               = module.tags.tags

  flow_logs = {
    "fl-${local.vnet_name}" = {
      target_resource_id = module.network.vnet_id
      storage_account_id = module.flow_log_storage.ids[local.fl_sa_name]
    }
  }
}

# The runner profile also admits callers that authenticate with a managed identity from this
# subscription. Learn: a subscription rule "allows inbound access authenticated using any managed
# identity from the subscription". Traffic between associated resources needs no rule when it uses
# managed identities, which is why every associated resource has one. The private profile gets no
# subscription rule: it would open the runtime accounts' and the DCE's public endpoints (see below).
locals {
  subscription_access_rules = var.allow_subscription_identities ? {
    "allow-subscription-inbound" = {
      direction        = "Inbound"
      subscription_ids = ["/subscriptions/${data.azurerm_client_config.current.subscription_id}"]
    }
  } : {}
}

# The perimeter includes the package and runtime accounts, the vault and, in internal mode,
# the workspace and DCE. Application Insights uses the workspace.
# Private endpoint traffic is outside the perimeter, so the apps are
# unaffected; what it governs is the public endpoints, and in Enforced mode it replaces each
# resource's own firewall and trusted-service exceptions.
#
# Two profiles, not one: under Enforced, a resource whose public network access is Disabled still
# admits what its profile's rules allow. Putting the runtime accounts, vault and DCE in the runner's
# profile would open them to the runner's IP, so they sit in a profile with no rules at all.
#
# External mode keeps the workspace and the DCE out. Learn says network security perimeters are
# not supported for a workspace enabled for Microsoft Sentinel (analytics rules are disabled),
# and Learning mode is still an association, so it does not help. The DCE leaves with its
# workspace: Learn documents nothing about a DCE in a perimeter feeding a workspace outside it,
# and says the perimeter blocks data leaving for resources outside it. The DCE stays private on
# its own: public network access off, ingestion only through the private link scope. The three
# application storage accounts and the vault stay in the perimeter in both modes.
module "nsp" {
  source  = "libre-devops/network-security-perimeter/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  network_security_perimeters = {
    (local.nsp_name) = {
      profiles = {
        # The package account (upload) and, in internal mode, the workspace (verification queries)
        # admit the runner, and managed identities from this subscription.
        "runner" = {
          access_rules = merge(
            var.allow_runner_ip ? {
              "allow-runner-inbound" = {
                direction        = "Inbound"
                address_prefixes = ["${module.runner_ip.public_ip_address}/32"]
              }
            } : {},
            local.subscription_access_rules,
          )
          associations = merge(
            { "package" = { resource_id = module.package_storage.ids[local.sa_name], access_mode = var.nsp_access_mode } },
            local.external ? {} : { "workspace" = { resource_id = module.log_analytics.workspace_ids[local.law_name], access_mode = var.nsp_access_mode } },
          )
        }

        # Private endpoints only.
        "private" = {
          associations = merge(
            { for app in [local.logic_app_1, local.logic_app_2] : "${app}-storage" => {
              resource_id = module.logic_app_standard.storage_account_ids[app]
              access_mode = var.nsp_access_mode
            } },
            { "vault" = { resource_id = module.keyvault.ids[local.vault_name], access_mode = var.nsp_access_mode } },
            local.external ? {} : { "dce" = { resource_id = module.data_collection.data_collection_endpoint_ids[local.dce_name], access_mode = var.nsp_access_mode } },
          )
        }
      }
    }
  }
}

# Send diagnostics to the same workspace. Run 3 identified the storage categories.
# The perimeter's access logs land in NSPAccessLogs, so the proof can show denied
# public attempts next to the rows the apps wrote (Microsoft samples these every 30 minutes).
# Storage accounts expose Capacity and Transaction, not AllMetrics, and keep their resource logs on
# each service (blob, queue, table, file), so those are listed by name. Left out on purpose:
# Application Insights, which is workspace-based and already writes to this workspace; and the
# private endpoints, their network interfaces and the private DNS zones, which only expose
# metrics. Diagnostic data reaches the workspace over Microsoft's own channel, which the private
# link scope's PrivateOnly ingestion does not govern.
locals {
  storage_diagnostic_services = {
    blob  = ["Capacity", "Transaction"]
    queue = ["Capacity", "Transaction"]
    table = ["Capacity", "Transaction"]
    file  = ["Capacity", "SLI", "Transaction"]
  }

  # Each app's runtime account uses all four services; the package account only holds blobs.
  storage_diagnostic_targets = merge(
    { for app in [local.logic_app_1, local.logic_app_2] : app => {
      id       = module.logic_app_standard.storage_account_ids[app]
      services = keys(local.storage_diagnostic_services)
    } },
    { (local.sa_name) = { id = module.package_storage.ids[local.sa_name], services = ["blob"] } },
    { (local.fl_sa_name) = { id = module.flow_log_storage.ids[local.fl_sa_name], services = ["blob"] } },
  )

  storage_diagnostic_settings = merge(
    { for k, t in local.storage_diagnostic_targets : "st-${k}" => {
      name               = "diag-${k}"
      target_resource_id = t.id
      enable_all_logs    = false
      enable_all_metrics = false
      enabled_metrics    = [{ category = "Capacity" }, { category = "Transaction" }]
    } },
    merge([for k, t in local.storage_diagnostic_targets : { for svc in t.services : "st-${k}-${svc}" => {
      name               = "diag-${svc}"
      target_resource_id = "${t.id}/${svc}Services/default"
      enable_all_logs    = false
      enabled_logs       = [for c in ["StorageRead", "StorageWrite", "StorageDelete"] : { category = c }]
      enable_all_metrics = false
      enabled_metrics    = [for m in local.storage_diagnostic_services[svc] : { category = m }]
    } }]...),
  )
}

module "diagnostics" {
  source  = "libre-devops/diagnostic-settings/azurerm"
  version = "~> 5.1"

  log_analytics_workspace_id = module.log_analytics.workspace_ids[local.law_name]

  diagnostic_settings = merge(local.storage_diagnostic_settings, {
    "nsp" = {
      target_resource_id = module.nsp.ids[local.nsp_name]
      enable_all_metrics = false
    }
    "vault" = {
      target_resource_id = module.keyvault.ids[local.vault_name]
    }
    "ase" = {
      target_resource_id = module.app_service_environment.ids[local.ase_name]
    }
    "plan" = {
      target_resource_id = module.logic_app_standard.service_plan_ids[local.plan_name]
      enable_all_logs    = false
    }
    "app-1" = {
      target_resource_id = module.logic_app_standard.logic_app_ids[local.logic_app_1]
    }
    "app-2" = {
      target_resource_id = module.logic_app_standard.logic_app_ids[local.logic_app_2]
    }
    "workspace" = {
      target_resource_id = module.log_analytics.workspace_ids[local.law_name]
    }
    "dcr" = {
      target_resource_id = module.data_collection.data_collection_rule_ids[local.dcr_name]
    }
    "vnet" = {
      target_resource_id = module.network.vnet_id
    }
    "nsg-ase" = {
      target_resource_id = module.nsg_ase.id
      enable_all_metrics = false
    }
    "nsg-pep" = {
      target_resource_id = module.nsg_pep.id
      enable_all_metrics = false
    }
  })
}

# The provider sets storage_use_azuread, so the package upload is an Entra data-plane write and
# whatever runs Terraform needs a blob data role on the package account.
data "azurerm_client_config" "current" {}

module "package_writer" {
  source  = "libre-devops/role-assignment/azurerm"
  version = "~> 5.0"

  role_assignments = {
    "package-writer" = {
      scope         = module.package_storage.ids[local.sa_name]
      principal_ids = [data.azurerm_client_config.current.object_id]
      role_names    = ["Storage Blob Data Contributor"]
    }
  }
}

# App 2's role on app 1: a custom role holding only the trigger callback URL action. The nearest
# built-in role, Logic Apps Standard Operator, carries Microsoft.Web/sites/hostruntime/*, which is
# every workflow's callback URL and run history on the app, plus start, stop and site write.
# Creating a role definition needs Microsoft.Authorization/roleDefinitions/write on the resource
# group (Owner; User Access Administrator is not enough). Role names are unique per tenant, so the
# name carries the resource group's.
locals {
  peer_caller_role = "Logic App Standard callback URL reader (${local.rg_name})"
}

module "peer_caller_role" {
  source  = "libre-devops/role-assignment/azurerm"
  version = "~> 5.1"

  role_definitions = {
    (local.peer_caller_role) = {
      scope       = module.rg.ids[local.rg_name]
      description = "Lists a Logic App Standard workflow trigger's callback URL through ARM, and nothing else."
      permissions = {
        actions = ["Microsoft.Web/sites/hostruntime/webhooks/api/workflows/triggers/listCallbackUrl/action"]
      }
    }
  }
}

# A new custom role takes a short while to become assignable (RBAC replication), so the assignment
# below waits for it rather than failing the first apply.
resource "time_sleep" "peer_caller_role" {
  create_duration = "60s"

  triggers = {
    role_definition_id = module.peer_caller_role.role_definition_ids[local.peer_caller_role]
  }
}

# What the apps' identities may do:
#   - both post rows to the DCR (Monitoring Metrics Publisher on the DCR is the logs ingestion
#     role);
#   - app 2 asks ARM for app 1's trigger callback URL, with the custom role above, scoped to app 1
#     only.
module "app_roles" {
  source  = "libre-devops/role-assignment/azurerm"
  version = "~> 5.0"

  role_assignments = {
    "dcr-publishers" = {
      scope = module.data_collection.data_collection_rule_ids[local.dcr_name]
      principal_ids = [
        module.logic_app_standard.identity_principal_ids[local.logic_app_1].system_assigned,
        module.logic_app_standard.identity_principal_ids[local.logic_app_2].system_assigned,
      ]
      role_names     = ["Monitoring Metrics Publisher"]
      principal_type = "ServicePrincipal"
    }
    "peer-caller" = {
      scope          = module.logic_app_standard.logic_app_ids[local.logic_app_1]
      principal_ids  = [module.logic_app_standard.identity_principal_ids[local.logic_app_2].system_assigned]
      role_ids       = [time_sleep.peer_caller_role.triggers.role_definition_id]
      principal_type = "ServicePrincipal"
    }
  }
}

# A new role assignment takes a while to reach the storage data plane, and the upload also needs
# the perimeter's runner rule and the package endpoint in place. The workflows modules read the
# account id through this resource, so both uploads wait for all three.
resource "time_sleep" "package_writer" {
  create_duration = "180s"

  triggers = {
    storage_account_id = module.package_storage.ids[local.sa_name]
  }

  depends_on = [
    module.package_writer,
    module.package_private_endpoint,
    module.nsp,
  ]
}

# A diagnostic setting on an app makes App Service update the site, and that restarts the app's
# deployment service: a ZipDeploy that lands in that window fails. The workflows modules read each
# app's id through this resource, so the content is deployed only after the diagnostic settings are
# written and the sites have settled.
resource "time_sleep" "apps_settled" {
  create_duration = "60s"

  triggers = {
    logic_app_1_id = module.logic_app_standard.logic_app_ids[local.logic_app_1]
    logic_app_2_id = module.logic_app_standard.logic_app_ids[local.logic_app_2]
  }

  depends_on = [module.diagnostics]
}

# EXTERNAL MODE ONLY, from here to the playbook wiring at the end: Microsoft Sentinel on the
# workspace, its health records, the connection the playbook uses, and the role grants.
#
# Sentinel on the existing workspace. Its onboarding_id carries the onboarding (and a short settle
# delay) to everything below that needs Sentinel present.
module "sentinel" {
  source  = "libre-devops/sentinel/azurerm"
  version = "~> 5.0"
  count   = local.external ? 1 : 0

  workspace_id = module.log_analytics.workspace_ids[local.law_name]
}

# Health monitoring, so SentinelHealth records each automation rule run and each playbook it
# triggers. Learn documents it as diagnostic settings; the target is the workspace's SentinelHealth
# settings resource, read here from the onboarding id so it waits for Sentinel. Diagnostic data
# reaches the workspace over Microsoft's own channel, which the private link scope's PrivateOnly
# ingestion does not govern.
module "sentinel_health" {
  source  = "libre-devops/diagnostic-settings/azurerm"
  version = "~> 5.1"
  count   = local.external ? 1 : 0

  log_analytics_workspace_id = module.log_analytics.workspace_ids[local.law_name]

  diagnostic_settings = {
    "sentinel-health" = {
      name               = "sentinel-health"
      target_resource_id = "${regex("(?i)^(.*)/providers/Microsoft\\.SecurityInsights/onboardingStates/[^/]+$", module.sentinel[0].onboarding_id)[0]}/providers/Microsoft.SecurityInsights/settings/SentinelHealth"
      enable_all_metrics = false
    }
  }
}

# Microsoft Sentinel's own service principal, Azure Security Insights, looked up by the
# application id Learn lists in its first-party service principal table. Automation rules run
# playbooks as this principal.
data "azuread_service_principal" "sentinel" {
  count     = local.external ? 1 : 0
  client_id = "98785600-1bb7-4fb9-b9fa-19afe2c8a360"
}

# The playbook's connection to Microsoft Sentinel: a V2 (Logic App Standard) azuresentinel
# connection that signs in with a managed identity (parameterValueType Alternative, Learn's shape
# for a single-authentication connector on Standard), and an access policy that lets app 1's
# system identity use it. Managed connectors run in Microsoft's multitenant connector service, so
# app 1 reaches it outbound on the public network; only the inbound side is restricted here.
module "sentinel_connection" {
  source  = "libre-devops/api-connection/azapi"
  version = "~> 5.1"
  count   = local.external ? 1 : 0

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  api_connections = {
    (local.sentinel_connection) = {
      managed_api_name     = "azuresentinel"
      kind                 = "V2"
      use_managed_identity = true
      access_policies = {
        (local.logic_app_1) = { object_id = module.logic_app_standard.identity_principal_ids[local.logic_app_1].system_assigned }
      }
    }
  }
}

# What external mode grants:
#   - app 1's identity: Microsoft Sentinel Responder on the workspace, the role Learn names for a
#     playbook that updates incidents (a comment is a write); Reader cannot comment;
#   - Sentinel's service principal: Microsoft Sentinel Automation Contributor on the resource group
#     that holds the playbook, which Learn requires before an automation rule can run it. The role
#     already carries the trigger read and listCallbackUrl actions on
#     Microsoft.Web/sites/hostruntime, so Sentinel gets no other role on the apps.
module "sentinel_roles" {
  source  = "libre-devops/role-assignment/azurerm"
  version = "~> 5.0"
  count   = local.external ? 1 : 0

  role_assignments = {
    "playbook-responder" = {
      scope          = module.log_analytics.workspace_ids[local.law_name]
      principal_ids  = [module.logic_app_standard.identity_principal_ids[local.logic_app_1].system_assigned]
      role_names     = ["Microsoft Sentinel Responder"]
      principal_type = "ServicePrincipal"
    }
    "sentinel-runs-playbooks" = {
      scope          = module.rg.ids[local.rg_name]
      principal_ids  = [data.azuread_service_principal.sentinel[0].object_id]
      role_names     = ["Microsoft Sentinel Automation Contributor"]
      principal_type = "ServicePrincipal"
    }
  }
}

# The CONTENT for app 1: the scheduled proof, and the workflow app 2 calls (over the internal load
# balancer, or in external mode through app 1's private endpoint). External mode adds the Sentinel
# playbook, a Stateful workflow (Sentinel does not run Stateless ones), and its connection. Each
# app's package gets its own blob prefix (and local zip path).
module "logic_app_1_workflows" {
  source = "../../"

  logic_app_id = time_sleep.apps_settled.triggers.logic_app_1_id

  package_storage = {
    storage_account_id = time_sleep.package_writer.triggers.storage_account_id
    container_name     = module.package_storage.containers["${local.sa_name}/${local.container}"].name
    sas_type           = var.package_sas_type
  }
  package_blob_prefix = local.logic_app_1

  extra_files = { "parameters.json" = local.parameters_json }

  # External mode: the Sentinel connection in connections.json. The connection's own sign-in to the
  # Microsoft Sentinel API (connectionProperties.authentication) uses the app's system identity
  # with the Azure Resource Manager audience the workflow designer writes for this connector.
  managed_api_connections = local.external ? {
    for k, c in module.sentinel_connection[0].standard_managed_api_connections : k => merge(c, {
      target_audience = "https://management.core.windows.net/"
    })
  } : {}

  workflows = merge({
    "private-proof" = {
      definition = templatefile("${path.module}/templates/private-proof.json.tftpl", { app_name = local.logic_app_1 })
    }
    "called-by-peer" = {
      definition = templatefile("${path.module}/templates/called-by-peer.json.tftpl", {
        app_name     = local.logic_app_1
        inbound_path = local.external ? "this app's private endpoint" : "the internal load balancer"
      })
    }
    }, local.external ? {
    (local.playbook_workflow) = {
      definition = templatefile("${path.module}/templates/sentinel-incident.json.tftpl", {
        app_name        = local.logic_app_1
        connection_name = local.sentinel_connection
      })
    }
  } : {})
}

# The CONTENT for app 2: the scheduled proof, and the workflow that calls app 1. The callback URL
# is fetched from ARM at run time with app 2's identity, so it never sits in Terraform state; only
# app 1's resource id goes into the template. The action's name and description say which path
# the call takes in each mode.
module "logic_app_2_workflows" {
  source = "../../"

  logic_app_id = time_sleep.apps_settled.triggers.logic_app_2_id

  package_storage = {
    storage_account_id = time_sleep.package_writer.triggers.storage_account_id
    container_name     = module.package_storage.containers["${local.sa_name}/${local.container}"].name
    sas_type           = var.package_sas_type
  }
  package_blob_prefix = local.logic_app_2

  extra_files = { "parameters.json" = local.parameters_json }

  workflows = {
    "private-proof" = {
      definition = templatefile("${path.module}/templates/private-proof.json.tftpl", { app_name = local.logic_app_2 })
    }
    "call-peer" = {
      definition = templatefile("${path.module}/templates/call-peer.json.tftpl", {
        app_name        = local.logic_app_2
        peer_app_id     = module.logic_app_standard.logic_app_ids[local.logic_app_1]
        peer_workflow   = "called-by-peer"
        peer_trigger    = "manual"
        web_api_version = var.web_api_version
        call_action     = local.external ? "Call_peer_over_its_private_endpoint" : "Call_peer_over_the_ILB"
        callback_host   = local.external ? "<app>.<ase>.p.azurewebsites.net" : "<app>.<ase>.appserviceenvironment.net"
        call_route      = local.external ? "a VNet-linked zone of exactly that name resolves to app 1's private endpoint, where app 1's access restrictions do not apply" : "the VNet-linked ASE zone resolves to the internal load balancer"
      })
    }
  }
}

# EXTERNAL MODE ONLY: the automation rule. A new role assignment takes a while to take effect, and
# the rule should name a playbook that already exists, so the rule reads the playbook's id through
# this resource, which waits for both grants, the deployed package and three minutes.
resource "time_sleep" "sentinel_roles" {
  count           = local.external ? 1 : 0
  create_duration = "180s"

  triggers = {
    playbook_id = "${module.logic_app_standard.logic_app_ids[local.logic_app_1]}/workflows/${local.playbook_workflow}"
  }

  depends_on = [
    module.sentinel_roles,
    module.logic_app_1_workflows,
  ]
}

# Every new incident runs the playbook. A Standard playbook is a workflow inside a site, so its id
# is the site id plus /workflows/<name> (the Microsoft.Web/sites/workflows type). The azurerm
# automation rule resource accepts only Microsoft.Logic/workflows ids (Consumption; open issue
# hashicorp/terraform-provider-azurerm#22381), so this is the azapi module, which passes the id
# through as logicAppResourceId. It is not on the Terraform Registry yet, hence the git source
# pinned to its 4.0.0 tag.
module "automation_rule" {
  source = "git::https://github.com/libre-devops/terraform-azapi-sentinel-automation-rules.git?ref=4.0.0"
  count  = local.external ? 1 : 0

  workspace_id           = module.log_analytics.workspace_ids[local.law_name]
  sentinel_onboarding_id = module.sentinel[0].onboarding_id

  automation_rules = {
    "run-sentinel-incident-playbook" = {
      display_name = "Run ${local.playbook_workflow} on ${local.logic_app_1}"
      order        = 1
      run_playbook_actions = [{
        order                 = 1
        logic_app_resource_id = time_sleep.sentinel_roles[0].triggers.playbook_id
        tenant_id             = data.azurerm_client_config.current.tenant_id
      }]
    }
  }
}
```

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) | >= 2.11.0, < 3.0.0 |
| <a name="requirement_azuread"></a> [azuread](#requirement\_azuread) | >= 3.0.0, < 4.0.0 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.0.0, < 6.0.0 |
| <a name="requirement_time"></a> [time](#requirement\_time) | >= 0.11.0, < 1.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_azuread"></a> [azuread](#provider\_azuread) | >= 3.0.0, < 4.0.0 |
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | >= 5.0.0, < 6.0.0 |
| <a name="provider_time"></a> [time](#provider\_time) | >= 0.11.0, < 1.0.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_app_1_private_endpoint"></a> [app\_1\_private\_endpoint](#module\_app\_1\_private\_endpoint) | libre-devops/private-endpoint/azurerm | ~> 5.1 |
| <a name="module_app_roles"></a> [app\_roles](#module\_app\_roles) | libre-devops/role-assignment/azurerm | ~> 5.0 |
| <a name="module_app_service_environment"></a> [app\_service\_environment](#module\_app\_service\_environment) | libre-devops/app-service-environment/azapi | ~> 5.0 |
| <a name="module_application_insights"></a> [application\_insights](#module\_application\_insights) | libre-devops/application-insights/azurerm | ~> 5.1 |
| <a name="module_ase_dns_records"></a> [ase\_dns\_records](#module\_ase\_dns\_records) | libre-devops/private-dns-records/azurerm | ~> 5.0 |
| <a name="module_automation_rule"></a> [automation\_rule](#module\_automation\_rule) | git::https://github.com/libre-devops/terraform-azapi-sentinel-automation-rules.git | 4.0.0 |
| <a name="module_data_collection"></a> [data\_collection](#module\_data\_collection) | libre-devops/data-collection/azurerm | ~> 5.1 |
| <a name="module_diagnostics"></a> [diagnostics](#module\_diagnostics) | libre-devops/diagnostic-settings/azurerm | ~> 5.1 |
| <a name="module_flow_log_storage"></a> [flow\_log\_storage](#module\_flow\_log\_storage) | libre-devops/storage-account/azurerm | ~> 5.2 |
| <a name="module_flow_logs"></a> [flow\_logs](#module\_flow\_logs) | git::https://github.com/libre-devops/terraform-azurerm-network-watcher-flow-logs.git | 2ccbf83dbf431f3efb2e38f0e16465afeb14be16 |
| <a name="module_keyvault"></a> [keyvault](#module\_keyvault) | libre-devops/keyvault/azurerm | ~> 5.1 |
| <a name="module_log_analytics"></a> [log\_analytics](#module\_log\_analytics) | libre-devops/log-analytics-workspace/azurerm | ~> 5.3 |
| <a name="module_logic_app_1_workflows"></a> [logic\_app\_1\_workflows](#module\_logic\_app\_1\_workflows) | ../../ | n/a |
| <a name="module_logic_app_2_workflows"></a> [logic\_app\_2\_workflows](#module\_logic\_app\_2\_workflows) | ../../ | n/a |
| <a name="module_logic_app_standard"></a> [logic\_app\_standard](#module\_logic\_app\_standard) | libre-devops/logic-app-standard/azurerm | ~> 5.2 |
| <a name="module_monitor_private_endpoint"></a> [monitor\_private\_endpoint](#module\_monitor\_private\_endpoint) | libre-devops/private-endpoint/azurerm | ~> 5.1 |
| <a name="module_monitor_private_link_scope"></a> [monitor\_private\_link\_scope](#module\_monitor\_private\_link\_scope) | libre-devops/monitor-private-link-scope/azurerm | ~> 5.0 |
| <a name="module_network"></a> [network](#module\_network) | libre-devops/network/azurerm | ~> 5.0 |
| <a name="module_nsg_ase"></a> [nsg\_ase](#module\_nsg\_ase) | libre-devops/nsg/azurerm | ~> 5.2 |
| <a name="module_nsg_pep"></a> [nsg\_pep](#module\_nsg\_pep) | libre-devops/nsg/azurerm | ~> 5.2 |
| <a name="module_nsg_pep_runner_rules"></a> [nsg\_pep\_runner\_rules](#module\_nsg\_pep\_runner\_rules) | libre-devops/nsg-rules/azurerm | ~> 5.1 |
| <a name="module_nsp"></a> [nsp](#module\_nsp) | libre-devops/network-security-perimeter/azurerm | ~> 5.0 |
| <a name="module_package_private_endpoint"></a> [package\_private\_endpoint](#module\_package\_private\_endpoint) | libre-devops/private-endpoint/azurerm | ~> 5.1 |
| <a name="module_package_storage"></a> [package\_storage](#module\_package\_storage) | libre-devops/storage-account/azurerm | ~> 5.2 |
| <a name="module_package_writer"></a> [package\_writer](#module\_package\_writer) | libre-devops/role-assignment/azurerm | ~> 5.0 |
| <a name="module_peer_caller_role"></a> [peer\_caller\_role](#module\_peer\_caller\_role) | libre-devops/role-assignment/azurerm | ~> 5.1 |
| <a name="module_private_dns_zone"></a> [private\_dns\_zone](#module\_private\_dns\_zone) | libre-devops/private-dns-zone/azurerm | ~> 5.2 |
| <a name="module_rg"></a> [rg](#module\_rg) | libre-devops/rg/azurerm | ~> 5.0 |
| <a name="module_runner_ip"></a> [runner\_ip](#module\_runner\_ip) | libre-devops/get-ip-address/external | ~> 4.0 |
| <a name="module_sentinel"></a> [sentinel](#module\_sentinel) | libre-devops/sentinel/azurerm | ~> 5.0 |
| <a name="module_sentinel_connection"></a> [sentinel\_connection](#module\_sentinel\_connection) | libre-devops/api-connection/azapi | ~> 5.1 |
| <a name="module_sentinel_health"></a> [sentinel\_health](#module\_sentinel\_health) | libre-devops/diagnostic-settings/azurerm | ~> 5.1 |
| <a name="module_sentinel_roles"></a> [sentinel\_roles](#module\_sentinel\_roles) | libre-devops/role-assignment/azurerm | ~> 5.0 |
| <a name="module_storage_private_endpoints"></a> [storage\_private\_endpoints](#module\_storage\_private\_endpoints) | libre-devops/private-endpoint/azurerm | ~> 5.1 |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/azurerm | ~> 4.0 |
| <a name="module_vault_private_endpoint"></a> [vault\_private\_endpoint](#module\_vault\_private\_endpoint) | libre-devops/private-endpoint/azurerm | ~> 5.1 |

## Resources

| Name | Type |
| ---- | ---- |
| [time_sleep.apps_settled](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.package_writer](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.peer_caller_role](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.sentinel_roles](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [azuread_service_principal.sentinel](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/data-sources/service_principal) | data source |
| [azurerm_client_config.current](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/client_config) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_allow_runner_ip"></a> [allow\_runner\_ip](#input\_allow\_runner\_ip) | Let the public IP of whatever runs Terraform reach the package account (firewall ip\_rules and a network security perimeter inbound rule) and, in internal mode, the workspace (perimeter inbound rule, for the verification queries; in external mode the workspace is outside the perimeter, see ase\_mode). Set false for a runner inside the VNet or a peered one: the package account's public endpoint is then off altogether, set allow\_subscription\_identities = false too to remove the remaining runner rule. The runner reaches the package through its private endpoint (see runner\_address\_prefixes). | `bool` | `true` | no |
| <a name="input_allow_subscription_identities"></a> [allow\_subscription\_identities](#input\_allow\_subscription\_identities) | Give the runner network security perimeter profile (the package account and, in internal mode, the workspace) an inbound rule for this subscription, which admits callers that authenticate with a managed identity from it. The private profile (runtime storage accounts, Key Vault and the internal DCE) never gets one, so those stay reachable only through private endpoints. Set false to leave the runner profile with only the runner IP rule (allow\_runner\_ip). | `bool` | `true` | no |
| <a name="input_ase_mode"></a> [ase\_mode](#input\_ase\_mode) | What the example proves. internal (the default) builds the fully private proof: an internal (ILB) ASE, no public endpoint on any app. external builds option 3: an external ASE whose apps answer on a public address restricted to the AzureSentinel service tag, Microsoft Sentinel onboarded on the workspace, and a Sentinel incident playbook on app 1 run by an automation rule; runtime storage, the package fetch and the DCE stay private. The ASE's load balancing mode is fixed at creation, so changing this replaces the ASE (hours). See the README's mode table. | `string` | `"internal"` | no |
| <a name="input_deny_other_outbound"></a> [deny\_other\_outbound](#input\_deny\_other\_outbound) | Deny every outbound connection the two NSGs do not allow by name (DenyAllOutbound at priority 4096 on both subnets). false leaves Azure's default outbound rules in charge, which is the first step when a deployment is built up one control at a time. | `bool` | `true` | no |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Branch this was deployed from, for the tag module. | `string` | `"local"` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository this was deployed from, for the tag module. | `string` | `"terraform-azapi-logic-app-standard-workflows"` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Short region code used in resource names. | `string` | `"uks"` | no |
| <a name="input_nsp_access_mode"></a> [nsp\_access\_mode](#input\_nsp\_access\_mode) | Access mode of every network security perimeter association. Enforced (the default) obeys only the perimeter's rules; Learning falls back to each resource's own firewall when no perimeter rule matches, for a live run that Enforced blocks unexpectedly. Private endpoint traffic is not subject to the perimeter in either mode. | `string` | `"Enforced"` | no |
| <a name="input_package_sas_type"></a> [package\_sas\_type](#input\_package\_sas\_type) | How the package SAS is signed. user\_delegation (the default) uses the Azure CLI on the runner and leaves shared key access off on the package account. service is signed by ARM with the account key, for runners without the Azure CLI, and turns shared key access on for the package account only. | `string` | `"user_delegation"` | no |
| <a name="input_runner_address_prefixes"></a> [runner\_address\_prefixes](#input\_runner\_address\_prefixes) | Address prefixes of a self-hosted runner inside the VNet or a peered one, allowed through the private endpoint subnet's NSG on 443 to upload the package. Use with allow\_runner\_ip = false; the runner's network also needs the privatelink.blob.core.windows.net zone. | `list(string)` | `[]` | no |
| <a name="input_scm_ip_restriction_default_action"></a> [scm\_ip\_restriction\_default\_action](#input\_scm\_ip\_restriction\_default\_action) | External mode only: what each app's scm (Kudu) site does with public traffic no rule matches. Deny (the default) closes the public scm site completely. Microsoft Learn does not say whether the ARM ZipDeploy this example uses reaches Kudu through those access restrictions; if a live run fails the deploy with Deny, set Allow and say so in the run's findings. Internal mode leaves the scm site alone: it is on the internal load balancer. | `string` | `"Deny"` | no |
| <a name="input_short"></a> [short](#input\_short) | Short organisation prefix used in resource names. | `string` | `"ldo"` | no |
| <a name="input_web_api_version"></a> [web\_api\_version](#input\_web\_api\_version) | Microsoft.Web api-version app 2's workflow uses for the listCallbackUrl call to ARM. | `string` | `"2024-04-01"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_ase_name"></a> [ase\_name](#output\_ase\_name) | The App Service Environment v3: internal in internal mode, external in external mode. |
| <a name="output_ase_zone"></a> [ase\_zone](#output\_ase\_zone) | The ASE's domain suffix: every app answers on <app>.<this>, and its scm site on <app>.scm.<this>. Internal mode: <ase>.appserviceenvironment.net, a VNet-linked private zone. External mode: <ase>.p.azurewebsites.net in public DNS, plus a private zone for app 1's host name alone. |
| <a name="output_data_collection_endpoint_id"></a> [data\_collection\_endpoint\_id](#output\_data\_collection\_endpoint\_id) | The DCE the workflows post to; its public network access is disabled. |
| <a name="output_deployment_ids"></a> [deployment\_ids](#output\_deployment\_ids) | Map of app name to its ZipDeploy deployment record id: GET it through ARM to read the status (4 is success). |
| <a name="output_logic_app_ids"></a> [logic\_app\_ids](#output\_logic\_app\_ids) | Map of app name to its resource id. |
| <a name="output_logs_ingestion_uri"></a> [logs\_ingestion\_uri](#output\_logs\_ingestion\_uri) | The logs ingestion URI the workflows read from the LOGS\_INGESTION\_URI app setting. |
| <a name="output_package_sha256"></a> [package\_sha256](#output\_package\_sha256) | Map of app name to its deployed package hash: the promotion and rollback record. |
| <a name="output_package_storage_account_name"></a> [package\_storage\_account\_name](#output\_package\_storage\_account\_name) | The deployment package account. The runner perimeter profile controls access to its public endpoint. |
| <a name="output_resource_group_name"></a> [resource\_group\_name](#output\_resource\_group\_name) | The proof resource group. The flow log lives in the regional Network Watcher group. |
| <a name="output_sentinel_automation_rule_id"></a> [sentinel\_automation\_rule\_id](#output\_sentinel\_automation\_rule\_id) | External mode: the automation rule that runs the playbook on every new incident; the workspace id is everything before /providers/Microsoft.SecurityInsights. Null in internal mode. |
| <a name="output_sentinel_connection_id"></a> [sentinel\_connection\_id](#output\_sentinel\_connection\_id) | External mode: the V2 azuresentinel connection the playbook uses. Null in internal mode. |
| <a name="output_sentinel_playbook_workflow_id"></a> [sentinel\_playbook\_workflow\_id](#output\_sentinel\_playbook\_workflow\_id) | External mode: the playbook, app 1's sentinel-incident workflow (site id plus /workflows/<name>), as the automation rule names it. Null in internal mode. |
| <a name="output_workspace_guid"></a> [workspace\_guid](#output\_workspace\_guid) | The Log Analytics workspace (customer) id, for az monitor log-analytics query. |
<!-- END_TF_DOCS -->
