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

Two Logic App Standard apps on an App Service Environment (ASE) v3, with private runtime storage, a
private package fetch, ingestion into Log Analytics through a data collection endpoint (DCE), and an
app-to-app call that stays inside the virtual network. The DCE is private by default, behind an
Azure Monitor private link scope; `monitor_private_link = false` builds the same stack without the
scope (see [Azure Monitor without a private link scope](#azure-monitor-without-a-private-link-scope)).
Every supporting resource comes from a libre-devops module; this module deploys the workflows. The
example is not part of the CI self-test, because an ASE bills from its first hour.

## When to use this shape

A Workflow Standard (WS) plan with VNet integration and private endpoints already takes Logic Apps
off the public network, for far less money and with changes that take minutes; the host module's
[`private` example](https://github.com/libre-devops/terraform-azurerm-logic-app-standard/tree/main/examples/private)
is that shape. Choose an ASE v3 when you need single-tenant compute, or network controls set once on
the ASE subnet (NSGs, routes, a firewall) that cover every app's inbound and outbound traffic. An
ASE is slow to create and bills at least one I1v2 instance an hour even when it is empty.

## Modes

`ase_mode` picks one of two builds.

| | `internal` (default) | `external` |
|---|---|---|
| ASE | Internal (ILB), load balancing mode `Web, Publishing`. Domain `<ase>.appserviceenvironment.net`. | External, load balancing mode `None`, private endpoints for apps allowed. Domain `<ase>.p.azurewebsites.net`, in public DNS. |
| Inbound to the apps | The internal load balancer only. No public address. | A public address. The ASE subnet's NSG admits 443 from `AzureSentinel`; each app denies unmatched traffic and allows only `AzureSentinel`; each scm site denies all public traffic. |
| App-to-app call | App 2 to app 1 over the internal load balancer, through the ASE's private zone. | App 2 to app 1 through app 1's private endpoint, through a private zone named after app 1's host name. Access restrictions do not apply there. |
| Microsoft Sentinel | None. | Onboarded on the workspace, with health monitoring; a V2 `azuresentinel` connection; a `sentinel-incident` playbook on app 1; an automation rule that runs it on every new incident. |
| Network security perimeter | The two runtime accounts, package account, vault, main workspace and DCE. | The two runtime accounts, package account, vault and a second workspace. The main workspace and the DCE stay out (see [External mode](#external-mode-sentinel-playbooks)). |
| Log Analytics | The main workspace inside the perimeter, and a second one outside it (see [Logs and the perimeter](#logs-and-the-perimeter)). | The main workspace, with Microsoft Sentinel, outside the perimeter, and a second one inside it. |
| Runtime storage, package fetch | Private. | Private. |
| DCE and Application Insights ingestion | Private, through the Azure Monitor private link scope; public with `monitor_private_link = false`. | The same. |

An ASE's load balancing mode is set when it is created, so changing `ase_mode` on a built
environment replaces the ASE. Pick the mode before applying.

The diagrams in this README are draw.io's, from
[`docs/diagrams/private-ase.drawio`](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/private-ase.drawio):
`just diagrams`, in the repository root, exports each page to `docs/diagrams/export` as an SVG with
the diagram embedded, which GitHub shows and draw.io still edits.

Internal mode:

![Libre DevOps - Internal ASE Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-Internal-mode.svg)

External mode:

![Libre DevOps - External ASE Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-External-mode.svg)

External mode without the Azure Monitor private link scope (`monitor_private_link = false`):

![Libre DevOps - External ASE Without AMPLS Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-External-mode--no-AMPLS.svg)

## Cost and time

- **Time.** Allow about an hour for an ASE v3 to create, and several hours when zone redundant or
  under regional demand. In UK South the ASE took about 11 minutes, and the first Isolated v2 plan
  on it about 17 minutes more before it had a worker. Each app then takes about 30 seconds to create
  and each ZipDeploy about 35 seconds. There is no published figure for a delete; Azure deleted the
  ASE in 7 to 9 minutes, and a full destroy took 18 to 19 minutes.
- **Floor.** An ASE v3 bills at least one Windows I1v2 instance per hour even when it is empty. The
  one I1v2 plan here is that instance, so the charge is not added twice.
- **Prices.** UK South retail prices, pay as you go, before tax:

  | Meter | Price | Here |
  |---|---|---|
  | App Service Isolated v2, Windows I1v2 | GBP 0.4308 (USD 0.565) per hour | 1 instance |
  | Private endpoint | GBP 0.0076 (USD 0.01) per hour | 11 endpoints (12 in external mode); one fewer without the private link scope |
  | Private DNS zone | GBP 0.3813 (USD 0.50) per month, plus GBP 0.305 per million queries | 10 zones; 6 without the private link scope |
  | Log Analytics ingestion | GBP 2.196 per GB after the free allowance | a few rows |
  | Microsoft Sentinel, pay-as-you-go analysis (external mode) | GBP 4.1023 (USD 5.38) per GB | a few rows |
  | Logic Apps Standard connector action (external mode) | GBP 0.0001 (USD 0.000125) per call | two per incident |

- **Budget.** Allow 60 to 90 minutes and roughly GBP 1 to 2 for a short internal-mode run at low
  volume, including the destroy. Vault operations, flow log storage and ingestion add to it. A month
  with the I1v2 and the private endpoints costs about GBP 376 in internal mode or GBP 382 in external
  mode, before the other services; a forgotten I1v2 instance alone is about GBP 315 a month.
- **External mode.** The first 10 GB a day ingested into a workspace newly enabled for Sentinel is
  free for 31 days, Log Analytics ingestion and Sentinel analysis both, with a limit of 20
  workspaces per tenant. The Sentinel connector's calls are managed connector operations, billed
  per call at the Standard connector rate; the playbook itself runs on the I1v2 already counted.
- **No meter.** NSGs, the network security perimeter, the Azure Monitor private link scope, the DCE,
  the DCR, API connections and automation rules have no meter in the retail price list. A network
  security perimeter has no published price either, so treat it as free but unconfirmed.

Destroy straight after the checks, and check that nothing is left behind (see [Teardown](#teardown)).

Sources: [Azure Retail Prices API](https://prices.azure.com/api/retail/prices),
[Create an ASE](https://learn.microsoft.com/azure/app-service/environment/creation),
[Sentinel billing, free trial](https://learn.microsoft.com/azure/sentinel/billing#free-trial),
[Logic Apps pricing model](https://learn.microsoft.com/azure/logic-apps/logic-apps-pricing),
[Microsoft Sentinel connector class](https://learn.microsoft.com/connectors/azuresentinel/).

## What it builds

| Part | Module |
|---|---|
| VNet with an ASE subnet (delegated, /24) and a private endpoint subnet, both private subnets (no default outbound access) | `libre-devops/network/azurerm` |
| One NSG per subnet; an optional rule for a VNet runner; external mode: inbound 443 from `AzureSentinel` | `libre-devops/nsg/azurerm`, `libre-devops/nsg-rules/azurerm` |
| ASE v3. Internal mode: its `<ase>.appserviceenvironment.net` zone and `@`, `*`, `*.scm` records. External mode: a zone named after app 1's host name, its `@` record on app 1's private endpoint | `libre-devops/app-service-environment/azapi`, `libre-devops/private-dns-zone/azurerm`, `libre-devops/private-dns-records/azurerm` |
| One I1v2 Windows plan on the ASE, two Logic Apps with private runtime storage and Always On; external mode: access restrictions | `libre-devops/logic-app-standard/azurerm` |
| Eight runtime storage private endpoints, one package blob endpoint, one vault endpoint and one Azure Monitor endpoint (not with `monitor_private_link = false`), plus a `sites` endpoint for app 1 in external mode | `libre-devops/private-endpoint/azurerm` |
| Package account with a `deployments` container, and a separate flow log account | `libre-devops/storage-account/azurerm` |
| RBAC vault with private DNS at `privatelink.vaultcore.azure.net` | `libre-devops/keyvault/azurerm` |
| VNet flow log to its own storage account | `libre-devops/network-watcher-flow-logs/azurerm` |
| The main workspace with the `LogicAppPrivateProof_CL` table, and a second workspace on the other side of the perimeter; workspace-based Application Insights | `libre-devops/log-analytics-workspace/azurerm`, `libre-devops/application-insights/azurerm` |
| DCE (public access off unless `monitor_private_link = false`; no managed identity) and logs ingestion DCR | `libre-devops/data-collection/azurerm` |
| Azure Monitor private link scope, ingestion private only (not with `monitor_private_link = false`) | `libre-devops/monitor-private-link-scope/azurerm` |
| Network security perimeter | `libre-devops/network-security-perimeter/azurerm` |
| Diagnostic settings for the perimeter, the vault, the ASE, the plan, both apps, both workspaces, the DCR, the VNet, both NSGs, and each storage account and its services, split between the two workspaces (see [Logs and the perimeter](#logs-and-the-perimeter)). Application Insights, private endpoints and private DNS zones are left out: see the comment in `main.tf` | `libre-devops/diagnostic-settings/azurerm` |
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
1's default host name: in internal mode `<app 1>.<ase>.appserviceenvironment.net`, which the
VNet-linked ASE zone resolves to the internal load balancer; in external mode
`<app 1>.<ase>.p.azurewebsites.net`, which a VNet-linked zone of that exact name resolves to app 1's
private endpoint. The URL is fetched at run time, so it is never in Terraform state, and secure
inputs and outputs keep its SAS out of run history.

In external mode app 1 also runs `sentinel-incident`, the playbook: Sentinel incident trigger, a
comment on the incident ("Handled by `<app 1>` on the ASE"), then a row to the DCE,
`sentinel incident <number>`.

The workflows read the logs ingestion URI from the `LOGS_INGESTION_URI` app setting through
`parameters.json` (`@appsetting()` is documented there), so a rebuilt DCR changes an app setting,
not the package.

## What is private, and what still needs the runner's IP

The runtime accounts, the vault and, by default, the DCE and ingestion paths use private endpoints.
In internal mode the apps and their scm sites sit behind the internal load balancer. In external
mode both main sites accept public HTTPS from `AzureSentinel` only, both scm sites deny public
access, and app 2 reaches app 1 through app 1's private endpoint.

Two things an ASE does not change:

- **Runtime storage keys.** The two runtime accounts keep shared keys on, because the host
  authenticates to its storage with the account key. The host module writes each connection string
  to the private vault through ARM, and each app reads only its own secret with a dedicated
  user-assigned identity. Terraform state still holds the keys: protect it as a secret.
- **Managed connectors.** Managed API connections run in Microsoft's multitenant connector service,
  not on the ASE. The internal workflows use built-in triggers and actions only (Recurrence,
  Request, and HTTP with a managed identity). External mode uses one managed connector, Microsoft
  Sentinel, which has no built-in equivalent, and allows outbound 443 to `AzureConnectors.UKSouth`
  for it.

### Network rules

The NSG module denies inbound by default, and both NSGs turn off its broad outbound allows.

- **ASE subnet, inbound:** 80 and 443 from the VNet, the Azure Load Balancer health probe on 80,
  TCP 20000 to 30000 within the subnet for worker traffic, and in external mode 443 from
  `AzureSentinel`.
- **ASE subnet, outbound:** its own subnet, the private endpoint subnet on TCP 443 and 445,
  Microsoft Entra ID and ARM on TCP 443, in external mode `AzureConnectors.UKSouth` on TCP 443, and
  with `monitor_private_link = false` `AzureMonitor` on TCP 443.
- **Private endpoint subnet, inbound:** 443 and 445 from the ASE subnet, and 443 from
  `runner_address_prefixes` when it is set.
- With `deny_other_outbound` (the default), both NSGs deny every other outbound connection at
  priority 4096. Return traffic is allowed: NSGs are stateful.

### Access from the runner

- Sign in to the Azure CLI as the Terraform identity. The package upload and the user delegation
  SAS need blob data access, and the example grants that identity Storage Blob Data Contributor on
  the package account. ZipDeploy starts through ARM, and the apps fetch the package through the
  blob private endpoint.
- The runner also needs `Microsoft.KeyVault/vaults/secrets/write` (the host module writes the
  connection strings through ARM, so no vault data role), permission to assign roles and to create
  the custom role, and permission to purge the vault. Purge protection is off on this vault so the
  example can be destroyed cleanly; keep it on for a vault that lasts.
- The perimeter's runner profile holds the package account and the workspace inside the perimeter.
  By default it admits the runner's public IP (`allow_runner_ip`) and callers that authenticate with a
  managed identity from this subscription (`allow_subscription_identities`). For a runner inside
  the VNet or a peered one, set both to `false`, pass the runner's subnet in
  `runner_address_prefixes`, and resolve `privatelink.blob.core.windows.net` privately.
- The private profile has no access rules. It holds the two runtime accounts, the vault and, where
  the main workspace is inside the perimeter, the DCE. A workspace outside the perimeter takes
  queries from any network that can sign in.
- Neither mode sets the optional `SecuredByPerimeter` value for a resource's public network access.

### Logs and the perimeter

An enforced perimeter decides what a workspace inside it can receive, so the example builds two
workspaces and splits the diagnostic settings between them:

- **The workspace inside the perimeter** takes the perimeter's access logs (`NSPAccessLogs`) and the
  resource logs of the perimeter's members: every storage service of the runtime and package
  accounts, the vault, and the workspace itself. A member's resource logs are only delivered to a
  destination in the same perimeter.
- **The workspace outside the perimeter** takes every metric, and the logs of everything that is not
  a member: the ASE, the plan, both apps, the DCR, the VNet, both NSGs and the flow log account. A
  workspace inside a perimeter takes neither storage metrics nor the logs of a resource outside it.

In internal mode the main workspace is the one inside, and the second (`law-diag-...`) is outside.
In external mode, or in either mode with `monitor_private_link = false`, the main workspace is
outside and the second (`law-nsp-...`) is inside. The outputs `perimeter_workspace_guid` and
`outside_workspace_guid` name them. The workspace inside admits queries only from what the runner
profile allows. A new or changed diagnostic setting can take up to 90 minutes to deliver its first
rows.

In external mode Microsoft Sentinel is enabled on the main workspace, outside the perimeter, and
its analytics rules cannot use the workspace inside. A rule whose query names that workspace with
`workspace()` is refused when it is saved, with "Make sure you have the necessary permissions on all
the workspaces in your query", for as long as the workspace is associated with the perimeter in
`Enforced` mode. `Learning` mode does not reliably lift the refusal. A person with a role on both
workspaces can still run the same query by hand from an address the runner profile allows.

To alert on one member's resource logs, send them to the Sentinel workspace as well. For the vault's
audit log: set the vault's association to `Learning` (its `access_mode` in the `nsp` module call),
and add a second diagnostic setting on the vault that sends `AuditEvent` to the main workspace. Its
rows then arrive in both workspaces. An `Enforced` member delivers its logs only inside the
perimeter, so setting the association back stops the copy. In `Learning` mode the perimeter records
what it would have denied for that member instead of denying it, so the member's own firewall is
what protects it; the vault here has public network access off and is reached through its private
endpoint either way.

Sources:
[Perimeter logging limitations](https://learn.microsoft.com/azure/private-link/network-security-perimeter-concepts#logging-limitations),
[Perimeter diagnostic logs](https://learn.microsoft.com/azure/private-link/network-security-perimeter-diagnostic-logs),
[Azure Monitor with a network security perimeter](https://learn.microsoft.com/azure/azure-monitor/fundamentals/network-security-perimeter),
[Perimeter access modes](https://learn.microsoft.com/azure/private-link/network-security-perimeter-concepts#access-modes-in-network-security-perimeter),
[Sentinel across workspaces](https://learn.microsoft.com/azure/sentinel/extend-sentinel-across-workspaces-tenants),
[Diagnostic settings, expected latency](https://learn.microsoft.com/azure/azure-monitor/platform/diagnostic-settings).

### Flow log coverage

The VNet flow log sits under the regional Network Watcher in `NetworkWatcherRG` and writes to its
own storage account, which has public access and shared keys off, admits trusted Azure services and
stays outside the perimeter. App Service and Logic Apps are among the
[services that don't support VNet flow logs](https://learn.microsoft.com/azure/network-watcher/vnet-flow-logs-overview#incompatible-services),
and [capturing traffic at private endpoint NICs isn't supported](https://learn.microsoft.com/azure/network-watcher/vnet-flow-logs-overview#private-link-service-support).
This example's VNet holds only the ASE and private endpoints, so its flow log records nothing and
Network Watcher never creates the `insights-logs-flowlogflowevent` container: an empty flow log
storage account is the expected result. The flow log is there for workloads added to the network
later, such as virtual machines. For this example, the NSG rules, the workflow results, private
ingestion and the perimeter's access logs show the traffic paths.

There is no traffic analytics. It is not supported for a Log Analytics workspace in a network
security perimeter
([Network Watcher FAQ](https://learn.microsoft.com/azure/network-watcher/frequently-asked-questions)),
so a `traffic_analytics` block on the flow log has to name the workspace outside the perimeter.

## The controls and their variables

| Variable | Default | Other value |
|---|---|---|
| `nsp_access_mode` | `Enforced`: every perimeter association obeys only the perimeter's rules. | `Learning`: a request no perimeter rule matches falls back to the resource's own firewall. Private endpoint traffic is outside the perimeter either way. |
| `deny_other_outbound` | `true`: both NSGs deny every outbound connection they do not allow by name (`DenyAllOutbound`, priority 4096). | `false`: Azure's default outbound rules apply. |
| `package_sas_type` | `user_delegation`: the Azure CLI on the runner signs the package SAS, and shared key access stays off on the package account. | `service`: ARM signs the SAS with the account key, for a runner without the Azure CLI. Turns shared key access on for the package account only. |
| `allow_runner_ip` | `true`: the runner's public IP reaches the package account (firewall and perimeter rule) and the workspace inside the perimeter (perimeter rule). | `false`: the package account's public endpoint is off, for a runner inside the VNet or a peered one (`runner_address_prefixes`). |
| `allow_subscription_identities` | `true`: the runner profile admits callers that authenticate with a managed identity from this subscription. | `false`: the runner profile keeps only the runner IP rule. |
| `scm_ip_restriction_default_action` | `Deny`: in external mode each scm (Kudu) site refuses public traffic that no rule matches. | `Allow`: for a deploy that fails with `Deny` (see [External mode](#external-mode-sentinel-playbooks)). Internal mode does not use it. |
| `monitor_private_link` | `true`: the DCE, the main workspace and Application Insights take ingestion only through an Azure Monitor private link scope. | `false`: no scope. The three take ingestion on their public endpoints with Microsoft Entra ID, and the ASE subnet's NSG allows TCP 443 to `AzureMonitor` (see [Azure Monitor without a private link scope](#azure-monitor-without-a-private-link-scope)). |

Where each control acts, with every NSG rule:

![Libre DevOps - ASE Controls Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-The-controls.svg)

### Turning the controls on in steps

`nsp_access_mode`, `deny_other_outbound` and `package_sas_type` default to their secure values. If
the workflows do not run and the cause is not clear, find the control it belongs to: apply with all
three relaxed, then set them back one per apply in this order, checking that the workflows run after
each step (see [How to verify](#how-to-verify)). In external mode add `-var ase_mode=external` to
every command.

```bash
# 1. All three relaxed.
terraform apply -var nsp_access_mode=Learning -var deny_other_outbound=false -var package_sas_type=service

# 2. Perimeter Enforced.
terraform apply -var deny_other_outbound=false -var package_sas_type=service

# 3. Outbound deny on.
terraform apply -var package_sas_type=service

# 4. User delegation SAS: back to the defaults.
terraform apply \
  -replace=module.logic_app_1_workflows.azapi_resource_action.deploy \
  -replace=module.logic_app_2_workflows.azapi_resource_action.deploy
```

Changing `package_sas_type` on a deployed stack, in either direction, needs the two `-replace`
options, so each app fetches its package again with the new signature.

What is open at each of the four steps:

![Libre DevOps - ASE Control Steps Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-Turning-the-controls-on.svg)

## External mode (Sentinel playbooks)

A Sentinel playbook starts from the Microsoft Sentinel incident trigger, a managed webhook trigger.
Managed webhook triggers run in the public cloud and need a public endpoint to receive calls, so a
playbook on an internal ASE cannot be triggered; for Standard workflows with private endpoints,
Sentinel requires an access restriction policy.

In this example Sentinel reaches the playbook on the external ASE's public address: the ASE subnet's
NSG admits 443 from the `AzureSentinel` service tag, and app 1 allows that tag alone with one access
restriction rule (`SentinelAccess`, Allow, priority 1). The automation rule runs the playbook as
Sentinel's service principal (Azure Security Insights), which holds Microsoft Sentinel Automation
Contributor on the resource group; that role carries the trigger read and `listCallbackUrl` actions
on Standard workflows.

What external mode changes:

- **ASE:** load balancing mode `None`, with new private endpoint connections allowed, which an app
  on an ASE v3 needs before it can have one. Its apps are in public DNS under
  `<ase>.p.azurewebsites.net`, so the ASE private zone is not built.
- **NSG:** inbound 443 from `AzureSentinel` to the ASE subnet, and outbound 443 to
  `AzureConnectors.UKSouth` for the Sentinel connector.
- **Access restrictions** on both apps: public network access `Enabled`, set explicitly because an
  unset value means disabled once the app has a private endpoint; unmatched traffic denied; one
  Allow rule, `SentinelAccess`. Each scm site denies unmatched traffic, has no rules and
  does not use the main site's, so Sentinel's ranges do not reach Kudu.
- **App-to-app call:** app 1 gets a `sites` private endpoint, and access restrictions are not
  evaluated for traffic through a private endpoint. App 2 calls
  `<app 1>.<ase>.p.azurewebsites.net`, which a VNet-linked zone of exactly that name resolves to
  the endpoint. Every other name in the ASE's domain resolves through public DNS.
- **Sentinel:** onboarded on the workspace, with health monitoring, so `SentinelHealth` records every
  automation rule run. A V2 `azuresentinel` connection signs in with a managed identity, with an
  access policy for app 1's system identity. The Stateful `sentinel-incident` workflow on app 1
  comments on each new incident through that connection, reads the incident back from the Sentinel
  API through Azure Resource Manager with app 1's own identity and no connector, and writes a row
  with the incident number to the DCE.
- **Roles:** app 1's identity gets Microsoft Sentinel Responder on the workspace, the role for a
  playbook that updates incidents. Sentinel's service principal, looked up by the application id of
  Azure Security Insights, gets Microsoft Sentinel Automation Contributor on the resource group,
  which an automation rule needs to run a playbook there.
  Nothing is granted to people: those who attach or run playbooks need their own roles.
- **Automation rule:** run the playbook when an incident is created. A Standard playbook's id is the
  site id plus `/workflows/sentinel-incident`. The rule comes from
  `terraform-azapi-sentinel-automation-rules` 4.0.0 by git tag, because that module is not on the
  Terraform Registry yet.
- **Network security perimeter:** the main workspace and the DCE leave it, because a perimeter is
  not supported for a workspace enabled for Sentinel. The DCE stays private on its own, with public
  network access off and ingestion only through the private link scope. A second workspace goes
  inside the perimeter for its access logs and its members' resource logs (see
  [Logs and the perimeter](#logs-and-the-perimeter)).

`scm_ip_restriction_default_action` is `Deny` by default, which closes each scm site to public
traffic. The ARM ZipDeploy this module sends works with `Deny`; set it to `Allow` if a deploy of
your own fails with it.

What Sentinel can reach, what reaches Sentinel, and what allows each path:

| Path | Allowed by |
|------|------------|
| Sentinel runs the playbook, from the automation rule or from **Run playbook** on an incident | NSG inbound 443 from `AzureSentinel`, the `SentinelAccess` access restriction, Automation Contributor on the resource group |
| The playbook comments on the incident through the connector | NSG outbound 443 to `AzureConnectors.UKSouth`, the connection's access policy, Responder on the workspace |
| The playbook reads the incident from the Sentinel API | NSG outbound 443 to `AzureResourceManager`, app 1's identity, Responder on the workspace |
| Analytics rules over the apps' logs and the rows the workflows write | Those land in the main workspace, where Sentinel is enabled |
| Analytics rules over the perimeter's access logs and its members' resource logs | Not available: see [Logs and the perimeter](#logs-and-the-perimeter) |

No path needs a firewall or a route table.

The network boundary of external mode, in two pages: ingress, what reaches the deployment from
outside and what each boundary refuses, and egress, what leaves the apps and by which NSG rule. Each
numbered arrow is explained in the legend under it. Dashed grey marks what this example does not
build: Microsoft Defender XDR, its incidents and its APIs, and a route table that sends the ASE
subnet's outbound traffic to an Azure Firewall, with the firewall rules the apps would need.

Route tables on an ASE v3 subnet are supported without restriction, and all outbound application
traffic can go to an egress firewall such as Azure Firewall, which must then allow the apps'
dependencies
([network routing](https://learn.microsoft.com/azure/app-service/environment/networking#network-routing)).
With 0.0.0.0/0 sent to next hop None on the ASE subnet, Sentinel's call still ran the playbook on
the external inbound address while the apps' own outbound calls timed out: replies on that address
do not follow the subnet's default route. That behaviour is not documented, and a firewall as the
next hop was not tested.

![Libre DevOps - External ASE Ingress Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-Network-boundary--ingress.svg)

![Libre DevOps - External ASE Egress Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-Network-boundary--egress.svg)

Sources:
[Standard inbound through private endpoints](https://learn.microsoft.com/azure/logic-apps/secure-single-tenant-workflow-virtual-network-private-endpoint#considerations-for-inbound-traffic-through-private-endpoints),
[Supported logic app types](https://learn.microsoft.com/azure/sentinel/automation/logic-apps-playbooks#supported-logic-app-types),
[Define an access restriction policy](https://learn.microsoft.com/azure/sentinel/automation/define-playbook-access-restrictions),
[Automation Contributor actions](https://learn.microsoft.com/azure/role-based-access-control/built-in-roles/security#microsoft-sentinel-automation-contributor),
[Create an ASE](https://learn.microsoft.com/azure/app-service/environment/creation),
[Service tags](https://learn.microsoft.com/azure/virtual-network/service-tags-overview),
[App Service access restrictions](https://learn.microsoft.com/azure/app-service/overview-access-restrictions),
[App Service private endpoints](https://learn.microsoft.com/azure/app-service/overview-private-endpoint),
[Turn on health monitoring](https://learn.microsoft.com/azure/sentinel/enable-monitoring),
[Managed identity connections on Standard](https://learn.microsoft.com/azure/logic-apps/authenticate-with-managed-identity),
[Microsoft Sentinel connector reference](https://learn.microsoft.com/connectors/azuresentinel/),
[First-party service principals](https://learn.microsoft.com/entra/identity/monitoring-health/reference-service-principal-table),
[Playbook prerequisites](https://learn.microsoft.com/azure/sentinel/automation/automate-responses-with-playbooks#prerequisites),
[Automation rules](https://learn.microsoft.com/azure/sentinel/automate-incident-handling-with-automation-rules),
[Web Apps, Get Workflow](https://learn.microsoft.com/rest/api/appservice/web-apps/get-workflow),
[Network security perimeter, Sentinel limitations](https://learn.microsoft.com/azure/private-link/network-security-perimeter-concepts#microsoft-sentinel-limitations),
[Network security perimeter access modes](https://learn.microsoft.com/azure/private-link/network-security-perimeter-concepts#access-modes-in-network-security-perimeter),
[ASE network routing](https://learn.microsoft.com/azure/app-service/environment/networking#network-routing),
[ASE v3 feature differences](https://learn.microsoft.com/azure/app-service/environment/overview#feature-differences),
[NSG security rules](https://learn.microsoft.com/azure/virtual-network/network-security-groups-overview#security-rules),
[Default route](https://learn.microsoft.com/azure/virtual-network/virtual-networks-udr-overview#default-route),
[Private endpoint network policies](https://learn.microsoft.com/azure/private-link/disable-private-endpoint-network-policy),
[Private endpoint NSG considerations](https://learn.microsoft.com/azure/private-link/private-endpoint-overview#nsg-more-considerations),
[Deploy Azure Firewall](https://learn.microsoft.com/azure/firewall/tutorial-firewall-deploy-portal),
[Hub-spoke network topology](https://learn.microsoft.com/azure/architecture/networking/architecture/hub-spoke),
[Azure Firewall service tags](https://learn.microsoft.com/azure/firewall/service-tags),
[Azure Firewall features](https://learn.microsoft.com/azure/firewall/features),
[Azure Firewall with a load balancer, asymmetric routing](https://learn.microsoft.com/azure/firewall/integrate-lb#asymmetric-routing),
[Logic Apps firewall considerations](https://learn.microsoft.com/azure/logic-apps/logic-apps-limits-and-config#firewall-ip-configuration-considerations),
[Domain names for firewall access](https://learn.microsoft.com/azure/logic-apps/create-single-tenant-workflows-azure-portal#find-domain-names-for-firewall-access),
[Authenticate playbooks to Microsoft Sentinel](https://learn.microsoft.com/azure/sentinel/automation/authenticate-playbooks-to-sentinel),
[Microsoft Defender ATP connector](https://learn.microsoft.com/connectors/wdatp/),
[Access the Defender XDR APIs](https://learn.microsoft.com/defender-xdr/api-access),
[Defender XDR, list incidents](https://learn.microsoft.com/defender-xdr/api-list-incidents),
[Graph security API](https://learn.microsoft.com/graph/api/resources/security-api-overview).

## Azure Monitor without a private link scope

`monitor_private_link = false` builds the same stack with no Azure Monitor private link scope
(AMPLS). Use it where the virtual network shares its private DNS with other networks, which is the
usual hub and spoke arrangement.

Why a scope is not always yours to deploy:

- **Its DNS zones answer for every Azure Monitor resource.** A scope's private endpoint needs five
  zones (`privatelink.monitor.azure.com`, `privatelink.oms.opinsights.azure.com`,
  `privatelink.ods.opinsights.azure.com`, `privatelink.agentsvc.azure-automation.net` and
  `privatelink.blob.core.windows.net`). Workspace queries and Application Insights ingestion use
  endpoints that every workspace and component shares, so once the zones are linked, every network
  on that DNS sends that traffic to the scope's private addresses, whether or not the resource is
  in the scope.
- **Private Only reaches further.** In Private Only mode, a call on those shared endpoints to a
  resource outside the scope is refused, from every network that shares the DNS, in any
  subscription or tenant. Workspace ingestion has an endpoint per workspace and is not affected.
- **One scope per DNS, one scope per network.** A second scope on the same DNS overrides the first
  one's zones, and a virtual network can connect to only one scope.

So one workload's scope becomes the scope of every workload on that DNS. Where the DNS is shared it
is a decision for the whole platform, not something an application stack can add for itself.

![Libre DevOps - AMPLS Shared DNS Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-Why-no-private-link-scope.svg)

What the switch changes:

- No scope, no Azure Monitor private endpoint and none of the four Azure Monitor zones. The blob
  zone stays, for storage.
- The DCE, the main workspace and Application Insights accept ingestion on their public endpoints.
  Local authentication stays off, so every call needs a Microsoft Entra token, and only the two
  apps' identities hold Monitoring Metrics Publisher on the DCR.
- The ASE subnet's NSG gains `AllowAzureMonitorOutbound` (priority 250, TCP 443, the `AzureMonitor`
  service tag). Everything not allowed by name is still denied. With a firewall as the next hop,
  allow the same tag there.
- The main workspace and the DCE sit outside the network security perimeter in both ASE modes,
  because the apps call the DCE's public endpoint. The second workspace is the one inside (see
  [Logs and the perimeter](#logs-and-the-perimeter)).

What is given up: the path uses Microsoft's public endpoint, and the `AzureMonitor` tag covers every
tenant's Azure Monitor, so the network no longer limits which Azure Monitor resources the subnet
can reach. Authentication and the role on the DCR decide who can write.

![Libre DevOps - Azure Monitor Without AMPLS Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-Without-a-private-link-scope.svg)

Set the switch before the first apply. Changing it on a deployed stack flips the DCE's public
network access in place, and the DCE can go on refusing public calls with
`PublicNetworkAccessDisabled`. Replacing the DCR and the DCE together clears it (a DCE cannot be
deleted while a DCR names it). In external mode add `-var ase_mode=external`:

```bash
terraform apply -var monitor_private_link=false \
  -replace='module.data_collection.azurerm_monitor_data_collection_rule.this["dcr-ldo-uks-<workspace>-002"]' \
  -replace='module.data_collection.azurerm_monitor_data_collection_endpoint.this["dce-ldo-uks-<workspace>-002"]'
```

One apply is enough, and the plan after it is empty. What to expect on a deployed stack:

- **403 from the new DCR.** The role assignments on the replaced DCR are new, so an app's calls
  can return 403 for up to 30 minutes. The runs succeed again without a change.
- **In internal mode the logs move.** The main workspace leaves the perimeter, a new `law-nsp-...`
  workspace is created inside it, and `law-diag-...` is destroyed with its data, so export what
  you need from it first. Resource logs go on arriving in the previous workspace until the changed
  diagnostic settings take effect, which can take up to 90 minutes.

Sources:
[Design a private link setup](https://learn.microsoft.com/azure/azure-monitor/fundamentals/private-link-design),
[Azure Monitor private link, shared endpoints](https://learn.microsoft.com/azure/azure-monitor/fundamentals/private-link-security),
[Configure a private link](https://learn.microsoft.com/azure/azure-monitor/fundamentals/private-link-configure),
[Logs Ingestion API](https://learn.microsoft.com/azure/azure-monitor/logs/logs-ingestion-api-overview),
[Service tags](https://learn.microsoft.com/azure/virtual-network/service-tags-overview).

## How to run

Prerequisites:

- Terraform 1.17 or later, and the Azure CLI signed in as the identity Terraform uses: the default
  package signer runs `az storage blob generate-sas --as-user`.
- The permissions in [Access from the runner](#access-from-the-runner).
- External mode only: permission to read service principals in Microsoft Graph, for the `azuread`
  lookup of Sentinel's service principal. Internal mode reads nothing through that provider.
- `jq` and `curl` for the checks in [How to verify](#how-to-verify).

Resource names include the Terraform workspace name, and storage account names are global, so use a
new, short workspace name of lowercase letters and digits.

```bash
cd examples/private-ase
terraform init
terraform workspace new <name>
terraform apply                         # internal mode
terraform apply -var ase_mode=external  # or external mode
```

Terraform orders one apply as below; the times are the ones in [Cost and time](#cost-and-time).

![Libre DevOps - ASE Apply Steps Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-One-apply--step-by-step.svg)

## How to verify

### Internal mode

Run these read-only checks from `examples/private-ase` after the apply. The first row in the new
custom table can take about three minutes to appear, later rows a few seconds. Allow up to 30
minutes if rows are missing: a new role grant on the DCR can return 403 for that long, and the
perimeter's access logs are sampled every 30 minutes.

```bash
rg=$(terraform output -raw resource_group_name)
ws=$(terraform output -raw workspace_guid)
pws=$(terraform output -raw perimeter_workspace_guid)

# 1. The content landed: each app's ZipDeploy record. Status 4 is success.
for id in $(terraform output -json logic_app_ids | jq -r '.[]'); do
  az rest --method get \
    --url "https://management.azure.com${id}/deployments?api-version=2024-04-01" \
    --query "value[].{id:name, status:properties.status, complete:properties.complete, end:properties.end_time}" \
    --output table
done

# 2. Rows arrived through the DCE: a private-proof row from each app, and called-by-peer
#    rows from app 1 whose Message is "called by <app 2>" (the app-to-app call).
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "LogicAppPrivateProof_CL | summarize rows = count(), latest = max(TimeGenerated) by App, Workflow, Message"

# 3. The DCE's public endpoint: prints Disabled, or Enabled with monitor_private_link = false.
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

# 6. In the workspace inside the perimeter: the perimeter's access logs, then its members' resource
#    logs. Intra-Perimeter rows are members writing to the workspace, Public rows with Allowed are
#    the runner reaching the package account and the workspace, and Denied rows are public attempts
#    the perimeter refused.
az monitor log-analytics query --workspace "$pws" --output table \
  --analytics-query "NSPAccessLogs | summarize events = sum(coalesce(Count, 1)) by Category, TrafficType, ResultAction, resource=tostring(split(ServiceResourceId, '/')[-1])"
az monitor log-analytics query --workspace "$pws" --output table \
  --analytics-query "union withsource=Source StorageBlobLogs, StorageQueueLogs, StorageTableLogs, StorageFileLogs | summarize rows = count(), latest = max(TimeGenerated) by Source, AccountName"
```

Check each workflow's latest run as well as the rows: all four internal workflows should succeed.

To see a denial land in step 6, send one anonymous read to the package account from any network
other than the runner's (a phone hotspot will do). It returns 403 and is logged as
`NspPublicInboundPerimeterRulesDenied`:

```bash
curl -s -o /dev/null -w '%{http_code}\n' \
  "https://$(terraform output -raw package_storage_account_name).blob.core.windows.net/deployments?restype=container&comp=list"
```

### Security settings

Read-only checks for either mode, which avoid printing app settings or state. Record the resource
names before destroying. Expected results: the vault uses RBAC with public access disabled; each
app's [vault references](https://learn.microsoft.com/rest/api/appservice/web-apps/get-app-settings-key-vault-references)
belong to this vault and resolve (if the listing omits the status, check the reference in the app's
configuration); both workspaces have local authentication disabled; the ASE has a system-assigned
identity and internal encryption; both NSGs have `DenyAllOutbound` (with `deny_other_outbound`);
both apps have FTPS disabled, HTTP/2 on and Always On; the flow log is enabled. In step 4 above,
both runtime accounts keep shared keys on for the host, and the flow log account and (with the
default `package_sas_type`) the package account report shared keys off.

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
# Flow log delivery, read through ARM because the account has no public endpoint. Network Watcher
# creates this container with its first write; with only the ASE and private endpoints in the VNet
# there is none, so an empty result is expected (see Flow log coverage).
flowsa=$(az storage account list -g "$rg" --query "[?starts_with(name, 'stfl')].name | [0]" -o tsv)
az storage container-rm list --storage-account "$flowsa" -g "$rg" --query "[?name=='insights-logs-flowlogflowevent'].name" -o tsv
```

### External mode

Steps 1 to 6 above apply unchanged, and step 5 prints `None`. The main workspace is outside the
perimeter in this mode, so its queries work from any network that can sign in. Creating the test
incident is a write: the caller needs Microsoft Sentinel Responder or Contributor on the workspace.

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
  --body '{"properties": {"title": "private-ase example test incident", "severity": "Informational", "status": "New"}}' \
  --query "{number:properties.incidentNumber, created:properties.createdTimeUtc}" --output table

# 10. A few minutes later: the playbook's comment on the incident, "Handled by <app 1> on the ASE".
az rest --method get \
  --url "https://management.azure.com${wsid}/providers/Microsoft.SecurityInsights/incidents/${incident}/comments?api-version=2025-09-01" \
  --query "value[].{created:properties.createdTimeUtc, message:properties.message}" --output table

# 11. The playbook's row through the DCE: Message "sentinel incident <number>". The number comes
#     from the playbook's own read of the incident through Azure Resource Manager.
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "LogicAppPrivateProof_CL | where Workflow == 'sentinel-incident' | project TimeGenerated, App, Message"

# 12. Sentinel's own record of the automation rule run and the playbook it triggered.
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "SentinelHealth | where SentinelResourceType == 'Automation rule' | project TimeGenerated, OperationName, SentinelResourceName, Status, Description, ExtendedProperties"

# 13. The playbook's latest run and its three actions, read through Azure Resource Manager because
#     the app is closed to the runner: Add_comment_to_incident, Read_incident_from_Sentinel and
#     Send_incident_row_to_DCE should all be Succeeded.
runs="https://management.azure.com${app1}/hostruntime/runtime/webhooks/workflow/api/management/workflows/sentinel-incident/runs"
run=$(az rest --method get --url "${runs}?api-version=2024-04-01&\$top=1" --query "value[0].name" --output tsv)
az rest --method get --url "${runs}/${run}/actions?api-version=2024-04-01" \
  --query "value[].{action:name, status:properties.status, code:properties.code}" --output table
```

Reading the results:

- **A comment and a row:** the playbook ran. Sentinel reached it through the `AzureSentinel`
  restriction, the playbook updated the incident through the connection, read it back from the
  Sentinel API with app 1's identity, and its row reached the workspace through the DCE.
- **`Access control configuration restricts Microsoft Sentinel`** in `SentinelHealth`: the access
  restriction blocked Sentinel.
- **`Microsoft Sentinel is missing permissions to run it`:** the Automation Contributor grant has not
  propagated yet, or Sentinel's service principal was looked up wrongly.
- **No `Automation rule run` event at all:** the rule did not fire. "When incident is created"
  covers an incident created by hand only while the workspace is not onboarded to the Microsoft
  Defender portal, and many new customers have been onboarded to it automatically. In that case,
  run the playbook on the incident directly. The caller needs Microsoft Sentinel
  Playbook Operator on the resource group, and `SentinelHealth` then logs `Playbook was triggered`:

```bash
az rest --method post \
  --url "https://management.azure.com${wsid}/providers/Microsoft.SecurityInsights/incidents/${incident}/runPlaybook?api-version=2025-09-01" \
  --body "{\"logicAppsResourceId\": \"${playbook}\", \"tenantId\": \"$(az account show --query tenantId --output tsv)\"}"
```

To see an incident raised by an analytics rule instead of by hand, save a scheduled rule over the
rows the workflows write. It raises an alert and an incident about five minutes later, and the
automation rule runs the playbook on it. Delete the rule once the incident has its comment, or it
raises another incident every five minutes. Saving the rule needs Microsoft Sentinel Contributor on
the workspace.

```bash
az rest --method put \
  --url "https://management.azure.com${wsid}/providers/Microsoft.SecurityInsights/alertRules/private-ase-test?api-version=2025-09-01" \
  --body '{"kind": "Scheduled", "properties": {"displayName": "private-ase example test rule", "description": "Test rule for the private-ase example.", "enabled": true, "severity": "Informational", "query": "LogicAppPrivateProof_CL | where Workflow == \"private-proof\" | summarize Rows = count() by App", "queryFrequency": "PT5M", "queryPeriod": "PT1H", "triggerOperator": "GreaterThan", "triggerThreshold": 0, "suppressionEnabled": false, "suppressionDuration": "PT1H", "tactics": [], "techniques": [], "eventGroupingSettings": {"aggregationKind": "SingleAlert"}, "incidentConfiguration": {"createIncident": true, "groupingConfiguration": {"enabled": false, "reopenClosedIncident": false, "lookbackDuration": "PT5H", "matchingMethod": "AllEntities"}}}}' \
  --query "{rule:name, enabled:properties.enabled}" --output table

az rest --method delete \
  --url "https://management.azure.com${wsid}/providers/Microsoft.SecurityInsights/alertRules/private-ase-test?api-version=2025-09-01"
```

The test incidents stay in the workspace until the stack is destroyed.

Sources:
[Create incidents manually, and through the API](https://learn.microsoft.com/azure/sentinel/create-incident-manually),
[Incidents, Create Or Update](https://learn.microsoft.com/rest/api/securityinsights/incidents/create-or-update),
[Incident Comments, List](https://learn.microsoft.com/rest/api/securityinsights/incident-comments/list),
[Incidents, Run Playbook](https://learn.microsoft.com/rest/api/securityinsights/incidents/run-playbook),
[Alert Rules, Create Or Update](https://learn.microsoft.com/rest/api/securityinsights/alert-rules/create-or-update),
[Scheduled analytics rules](https://learn.microsoft.com/azure/sentinel/scheduled-rules-overview),
[Automation rule triggers](https://learn.microsoft.com/azure/sentinel/automate-incident-handling-with-automation-rules),
[Monitor automation health](https://learn.microsoft.com/azure/sentinel/monitor-automation-health),
[SentinelHealth columns](https://learn.microsoft.com/azure/sentinel/health-table-reference),
[Access restriction 403](https://learn.microsoft.com/azure/app-service/app-service-ip-restrictions).

## Teardown

Run `terraform destroy` in the same workspace straight after the checks, including after a failed
apply. The provider block purges the vault and the workspaces on destroy, and lets the resource group
delete take the smart detector rule and action group that Application Insights creates outside
state. Then check that state is empty and that the resource group, ASE, custom role, role
assignments, smart detector rule and action group have gone, and look for this example's names among
the deleted workspaces and deleted vaults. The regional Network Watcher is shared and stays, so check
the example's flow log separately. The commands below use `rg`, `flow` and `vault` from the checks
above.

```bash
terraform state list
az group exists --name "$rg"
az network watcher flow-log list --location uksouth --query "length([?name=='$flow'])" -o tsv
az keyvault list-deleted --query "length([?name=='$vault'])" -o tsv
```
