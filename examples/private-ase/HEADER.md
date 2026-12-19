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
| DCE (public access off; ARM takes no identity on an endpoint) and logs ingestion DCR | `libre-devops/data-collection/azapi` |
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
  --analytics-query "LogicAppPrivateProof_CL | summarize rows = count(), last = max(TimeGenerated) by App, Workflow, Message"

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
   AzAPI for the ASE and DCE, add a private vault and diagnostics, sign packages by user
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
