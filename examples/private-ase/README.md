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

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
# Two Logic App Standard apps on an App Service Environment v3, in one of two modes (ase_mode):
#
#   internal  (the default) An internal (ILB) ASE. Runtime storage, the deployment package, the
#             Azure Monitor ingestion path and app-to-app calls all go through the VNet.
#   external  An external ASE for Microsoft Sentinel playbooks: the apps answer on a public address
#             that admits only the AzureSentinel service tag, Sentinel is onboarded on the
#             workspace, and an automation rule runs an incident playbook on app 1. Runtime
#             storage, the package fetch and the DCE stay private, and app 2 reaches app 1 through
#             app 1's private endpoint.
#
# Every supporting resource comes from a libre-devops module; this module (source "../../")
# deploys the workflows.
#
# Not part of the CI self-test: an ASE v3 bills at least one I1v2 instance an hour, about GBP 315 a
# month, even when it is empty. Read the README's "Cost and time" and "How to verify" before
# applying, and destroy straight after the checks. Blocks are ordered by dependency, top to bottom.
locals {
  location = "uksouth"

  # External mode builds the Sentinel playbook variant (see the header).
  external = var.ase_mode == "external"

  rg_name   = "rg-${var.short}-${var.loc}-${terraform.workspace}-002"
  vnet_name = "vnet-${var.short}-${var.loc}-${terraform.workspace}-002"
  snet_ase  = "snet-ase-${local.vnet_name}"
  snet_pep  = "snet-pep-${local.vnet_name}"
  nsg_ase   = "nsg-ase-${var.short}-${var.loc}-${terraform.workspace}-002"
  nsg_pep   = "nsg-pep-${var.short}-${var.loc}-${terraform.workspace}-002"
  ase_name  = "ase-${var.short}-${var.loc}-${terraform.workspace}-002"
  plan_name = "asp-${var.short}-${var.loc}-${terraform.workspace}-002"

  # The ASE's domain suffix, every app's default host name being <app>.<suffix>. There is one per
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

  # The main workspace and the DCE are inside the perimeter only where they can be: not in external
  # mode, where Microsoft Sentinel is enabled on the workspace, and not without the private link
  # scope, where the apps reach the DCE on its public endpoint.
  monitor_outside = local.external || !var.monitor_private_link

  # Two workspaces, because a perimeter decides what a workspace can receive (see the diagnostics
  # below): one inside the perimeter and one outside. Where the main workspace is inside, the
  # second one is outside, and the other way round.
  second_law_name = "${local.monitor_outside ? "law-nsp" : "law-diag"}-${var.short}-${var.loc}-${terraform.workspace}-002"
  nsp_law_name    = local.monitor_outside ? local.second_law_name : local.law_name
  diag_law_name   = local.monitor_outside ? local.law_name : local.second_law_name

  address_space = "10.40.0.0/23"
  ase_prefix    = "10.40.0.0/24"
  pep_prefix    = "10.40.1.0/25"

  # The custom table the workflows write to, and the DCR stream that feeds it.
  proof_table  = "LogicAppPrivateProof_CL"
  proof_stream = "Custom-${local.proof_table}"

  # Storage (blob, file, queue, table) for the runtime and package accounts; the vault and the ASE
  # domain; and, with the Azure Monitor private link scope, its five (blob is shared with storage).
  # Without the scope its zones must not exist: a linked Azure Monitor zone answers for every
  # Azure Monitor resource, in the scope or not.
  # Internal mode: the ASE's own zone, which makes its apps and their scm sites resolve to the
  # internal load balancer. External mode: an external ASE's apps are in public DNS already, so
  # the only zone is app 1's own host name, pointing at its private endpoint for app 2's calls.
  private_dns_zones = concat([
    "privatelink.blob.core.windows.net",
    "privatelink.file.core.windows.net",
    "privatelink.queue.core.windows.net",
    "privatelink.table.core.windows.net",
    "privatelink.vaultcore.azure.net",
    local.external ? local.app_1_host : local.ase_zone,
    ], var.monitor_private_link ? [
    "privatelink.agentsvc.azure-automation.net",
    "privatelink.monitor.azure.com",
    "privatelink.ods.opinsights.azure.com",
    "privatelink.oms.opinsights.azure.com",
  ] : [])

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

  # LastUpdated changes on every plan. Left on, each later apply (a control turned on, say) would
  # update every resource's tags and replace the flow log.
  include_timestamp_tags = false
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
    # The ASE's own subnet: delegated, nothing else in it, the recommended /24. Private (no
    # default outbound access) by the network module's default; that setting does not
    # apply to a subnet delegated to a PaaS service, so the ASE keeps its own outbound addresses.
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


# The NSG module denies inbound by default. Both NSGs turn off its broad outbound service tags, and
# deny_other_outbound denies all other outbound traffic. NSGs allow response traffic.
#
# ASE subnet: app traffic on 80 and 443 from the VNet (which covers app-to-app calls through the
# internal load balancer), and the Azure Load Balancer health probe on 80, the one rule an ASE v3
# needs to stay operational. An ASE v3 has no management inbound.
#
# External mode adds HTTPS from the AzureSentinel service tag, so the apps' own access restrictions
# (AzureSentinel only, below) are the second layer, not the only one.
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

    # TCP 20000-30000 between the Standard nodes, needed once the plan has more than one instance.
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
    # (TCP 20000-30000), and the ASE's infrastructure, which scales inside this subnet.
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
    # blob, Key Vault, the Azure Monitor private link scope (DCE and Application Insights) and, in
    # external mode, app 1's sites endpoint.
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

    # Managed identity tokens: the identity endpoint is one of an app's outbound dependencies.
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

    # App 2's call-peer workflow asks management.azure.com for app 1's callback URL, and in external
    # mode the playbook reads the incident from the Microsoft Sentinel API there.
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
    # External mode: the Microsoft Sentinel connection runs in the managed connector service, so the
    # subnet has to reach every managed connector address in the region. The AzureConnectors tag
    # can be regional.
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
    } : {}, var.monitor_private_link ? {} : {
    # Without the private link scope the DCE and Application Insights are reached on their public
    # endpoints, which the AzureMonitor service tag covers.
    "AllowAzureMonitorOutbound" = {
      priority                   = 250
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = "AzureMonitor"
    }
  })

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
# DNS by the platform, and private endpoints are allowed for apps, which an app on an ASE v3 needs
# before it can have one.
#
# 5.0.1 or later: its outputs wait for the ASE's networking configuration write, so the plan is
# created only after that write has finished. A plan whose create overlaps a write on its ASE can
# stay in "Creating" with no worker.
module "app_service_environment" {
  source  = "libre-devops/app-service-environment/azapi"
  version = "~> 5.0, >= 5.0.1"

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
    # Ingestion from public networks is off while the private link scope carries it.
    (local.law_name) = {
      retention_in_days              = 30
      internet_ingestion_access_type = var.monitor_private_link ? "Disabled" : "Enabled"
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

    # The second workspace takes diagnostic settings only, so ingestion from the internet is off.
    (local.second_law_name) = {
      retention_in_days              = 30
      internet_ingestion_access_type = "Disabled"
      internet_query_access_type     = "Enabled"
    }
  }
}

# Workspace-based Application Insights for both apps: Entra ingestion only (no instrumentation
# key). With the private link scope there is no ingestion from the internet, so the apps'
# telemetry also goes through the scope.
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
      internet_ingestion_enabled = !var.monitor_private_link
      internet_query_enabled     = true
    }
  }
}

# The data collection endpoint the workflows post to, with its public endpoint off while the
# private link scope carries the calls, and the logs ingestion DCR that maps the stream onto the
# custom table. The table has to exist before the DCR, hence the depends_on. Either way a call
# needs a Microsoft Entra token and the Monitoring Metrics Publisher role on the DCR.
module "data_collection" {
  source  = "libre-devops/data-collection/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  data_collection_endpoints = {
    (local.dce_name) = {
      description                   = "Logs ingestion for the private ASE proof."
      public_network_access_enabled = !var.monitor_private_link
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
#
# monitor_private_link = false builds neither the scope nor its endpoint and zones. The scope's
# private DNS zones answer for every Azure Monitor resource, so in a network whose private DNS is
# shared a scope changes how every workload on that DNS reaches Azure Monitor (see the header).
module "monitor_private_link_scope" {
  source  = "libre-devops/monitor-private-link-scope/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  tags              = module.tags.tags

  private_link_scopes = var.monitor_private_link ? {
    (local.ampls_name) = {
      ingestion_access_mode = "PrivateOnly"
      query_access_mode     = "Open"
    }
  } : {}

  scoped_services = var.monitor_private_link ? {
    (local.law_name)  = { scope = local.ampls_name, linked_resource_id = module.log_analytics.workspace_ids[local.law_name] }
    (local.dce_name)  = { scope = local.ampls_name, linked_resource_id = module.data_collection.data_collection_endpoint_ids[local.dce_name] }
    (local.appi_name) = { scope = local.ampls_name, linked_resource_id = module.application_insights.ids[local.appi_name] }
  } : {}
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

  private_endpoints = var.monitor_private_link ? {
    "ampls" = {
      subnet_id           = module.network.subnet_ids[local.snet_pep]
      auto_dns_zone_group = true
      private_service_connection = {
        private_connection_resource_id = module.monitor_private_link_scope.private_link_scope_ids[local.ampls_name]
        subresource_names              = ["azuremonitor"]
      }
    }
  } : {}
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

      # A disposable example vault: purge protection off, so destroy can purge it.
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
# tag. public_network_access is set explicitly because an unset value turns public
# access off once the app has a private endpoint, which app 1 has in this mode. The scm site
# denies everything public by default (scm_ip_restriction_default_action) and does not inherit the
# main site's rules, so Sentinel's address range is not let into Kudu.
module "logic_app_standard" {
  source  = "libre-devops/logic-app-standard/azurerm"
  version = "~> 5.2, >= 5.2.1"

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

      app_settings = {
        LOGS_INGESTION_URI = local.logs_ingestion_uri
      }

      public_network_access = local.external ? "Enabled" : null

      # An Isolated v2 plan is a dedicated plan: without Always On the host idles and the
      # Recurrence triggers stop. The access restriction keys below are null or empty in internal
      # mode.
      site_config = {
        always_on = true

        # FTPS off: the content arrives through ARM ZipDeploy and FTP basic authentication is off,
        # so nothing uses it. HTTP/2 on for the apps' own endpoints.
        ftps_state    = "Disabled"
        http2_enabled = true

        ip_restriction_default_action = local.external ? "Deny" : null
        ip_restrictions = local.external ? [{
          # App Service refuses a description longer than 64 characters, or one with a comma or
          # a semicolon in it.
          name        = "SentinelAccess"
          description = "Admits only Microsoft Sentinel so it can run the playbook."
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

# External mode only: a private endpoint for app 1 (the sites sub-resource), which an ASE v3
# supports once it allows new private endpoint connections. Access restrictions are not
# evaluated for traffic through a private endpoint, so app 2's call reaches app 1 here although
# app 1's public address admits only Sentinel. No zone group: privatelink.azurewebsites.net is
# the zone for the multitenant service's names and there is none for an ASE app's, so the record
# goes in a zone named after app 1's own host name instead (below).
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

# The apps fetch the package through the blob private endpoint, with a user delegation SAS by
# default (package_sas_type). The storage firewall denies by default with no bypass. The runner
# profile below can also admit subscription managed identities. Turn both runner flags off for
# private access only.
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

# The VNet flow log, for workloads added to the network later, such as virtual machines. Flow logs
# do not cover App Service or Logic Apps, or traffic at private endpoint NICs, so with only the ASE
# and private endpoints in this VNet it records nothing.
#
# No traffic analytics: it is not supported for a Log Analytics workspace in a network security
# perimeter, so a traffic_analytics block would have to name the workspace outside the perimeter.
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
  source  = "libre-devops/network-watcher-flow-logs/azurerm"
  version = "~> 5.0"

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
# subscription.
# Traffic between associated resources needs no rule when it uses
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

# The perimeter governs the public endpoints of the package and runtime accounts, the vault, the
# workspace inside it and, where the main workspace is inside, the DCE; in Enforced mode it
# replaces each resource's own firewall and trusted-service exceptions. Private endpoint traffic
# is outside it, so the apps are unaffected.
#
# Two profiles: under Enforced, a resource whose public network access is Disabled still admits
# what its profile's rules allow, so the runtime accounts, vault and DCE sit in their own profile
# with no rules, not in the runner's.
#
# External mode keeps the main workspace and the DCE out: network security perimeters are not
# supported for a workspace enabled for Microsoft Sentinel, and a Learning mode association is
# still an association. The DCE leaves with its workspace, since a perimeter blocks data leaving
# for resources outside it, and stays private on its own: public network access off, ingestion only
# through the private link scope. The workspace inside the perimeter is then the second one.
# Without the private link scope they are out in both modes: the apps then call the DCE's public
# endpoint, which a profile with no rules would refuse.
module "nsp" {
  source  = "libre-devops/network-security-perimeter/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  network_security_perimeters = {
    (local.nsp_name) = {
      profiles = {
        # The package account (upload) and the workspace inside the perimeter (verification
        # queries) admit the runner, and managed identities from this subscription.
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
          associations = {
            "package"   = { resource_id = module.package_storage.ids[local.sa_name], access_mode = var.nsp_access_mode }
            "workspace" = { resource_id = module.log_analytics.workspace_ids[local.nsp_law_name], access_mode = var.nsp_access_mode }
          }
        }

        # Private endpoints only.
        "private" = {
          associations = merge(
            { for app in [local.logic_app_1, local.logic_app_2] : "${app}-storage" => {
              resource_id = module.logic_app_standard.storage_account_ids[app]
              access_mode = var.nsp_access_mode
            } },
            { "vault" = { resource_id = module.keyvault.ids[local.vault_name], access_mode = var.nsp_access_mode } },
            local.monitor_outside ? {} : { "dce" = { resource_id = module.data_collection.data_collection_endpoint_ids[local.dce_name], access_mode = var.nsp_access_mode } },
          )
        }
      }
    }
  }
}

# Diagnostics, split by what a network security perimeter lets through. A member's resource logs
# need a destination in the same perimeter, and only a resource that supports perimeters, and is
# in the same one, can log to a destination inside it. So:
# - the workspace inside the perimeter takes the perimeter's access logs (NSPAccessLogs, which
#   Microsoft samples every 30 minutes) and the resource logs of its members: every storage
#   service of the runtime and package accounts, the vault, and the workspace itself;
# - the workspace outside takes everything else: every metric (storage metrics are not delivered
#   to a workspace inside) and every resource that is not a member.
# Sent the other way, these stop arriving when the perimeter is enforced.
#
# Storage accounts expose Capacity and Transaction, not AllMetrics, and keep their resource logs on
# each service (blob, queue, table, file), so those are listed by name. Left out: Application
# Insights, which is workspace-based and already writes to the main workspace; and the private
# endpoints, their network interfaces and the private DNS zones, which only expose metrics.
# Diagnostic data reaches a workspace over Microsoft's own channel, which the private link scope's
# PrivateOnly ingestion does not govern.
locals {
  nsp_law_id = module.log_analytics.workspace_ids[local.nsp_law_name]

  storage_diagnostic_services = {
    blob  = ["Capacity", "Transaction"]
    queue = ["Capacity", "Transaction"]
    table = ["Capacity", "Transaction"]
    file  = ["Capacity", "SLI", "Transaction"]
  }
  storage_log_categories = [for c in ["StorageRead", "StorageWrite", "StorageDelete"] : { category = c }]

  # Each app's runtime account uses all four services; the package account only holds blobs. The
  # flow log account is not in the perimeter.
  storage_diagnostic_targets = merge(
    { for app in [local.logic_app_1, local.logic_app_2] : app => {
      id       = module.logic_app_standard.storage_account_ids[app]
      services = keys(local.storage_diagnostic_services)
      member   = true
    } },
    { (local.sa_name) = { id = module.package_storage.ids[local.sa_name], services = ["blob"], member = true } },
    { (local.fl_sa_name) = { id = module.flow_log_storage.ids[local.fl_sa_name], services = ["blob"], member = false } },
  )

  # One entry per storage service, with whether its logs go to the workspace inside the perimeter.
  storage_diagnostic_service_targets = merge([for k, t in local.storage_diagnostic_targets : {
    for svc in t.services : "${k}-${svc}" => {
      id          = "${t.id}/${svc}Services/default"
      service     = svc
      logs_inside = t.member
    }
  }]...)

  storage_diagnostic_settings = merge(
    # The account: metrics only.
    { for k, t in local.storage_diagnostic_targets : "st-${k}" => {
      name               = "diag-${k}"
      target_resource_id = t.id
      enable_all_logs    = false
      enable_all_metrics = false
      enabled_metrics    = [{ category = "Capacity" }, { category = "Transaction" }]
    } },
    # Each service, to the workspace outside: its metrics, and its logs unless they go inside.
    { for k, s in local.storage_diagnostic_service_targets : "st-${k}" => {
      name               = "diag-${s.service}"
      target_resource_id = s.id
      enable_all_logs    = false
      enabled_logs       = s.logs_inside ? [] : local.storage_log_categories
      enable_all_metrics = false
      enabled_metrics    = [for m in local.storage_diagnostic_services[s.service] : { category = m }]
    } },
    # A member's resource logs, to the workspace inside.
    { for k, s in local.storage_diagnostic_service_targets : "st-${k}-logs" => {
      name                       = "diag-${s.service}-logs"
      target_resource_id         = s.id
      log_analytics_workspace_id = local.nsp_law_id
      enable_all_logs            = false
      enabled_logs               = local.storage_log_categories
      enable_all_metrics         = false
    } if s.logs_inside },
  )
}

module "diagnostics" {
  source  = "libre-devops/diagnostic-settings/azurerm"
  version = "~> 5.1"

  # The default destination is the workspace outside the perimeter.
  log_analytics_workspace_id = module.log_analytics.workspace_ids[local.diag_law_name]

  diagnostic_settings = merge(local.storage_diagnostic_settings, {
    # Into the workspace inside the perimeter: the perimeter's access logs and its members' logs.
    "nsp" = {
      target_resource_id         = module.nsp.ids[local.nsp_name]
      log_analytics_workspace_id = local.nsp_law_id
      enable_all_metrics         = false
    }
    "vault" = {
      target_resource_id         = module.keyvault.ids[local.vault_name]
      log_analytics_workspace_id = local.nsp_law_id
      enable_all_metrics         = false
    }
    (local.monitor_outside ? "second-workspace" : "workspace") = {
      target_resource_id         = local.nsp_law_id
      log_analytics_workspace_id = local.nsp_law_id
      enable_all_metrics         = false
    }

    # Into the workspace outside: the members' metrics, and everything that is not a member.
    "vault-metrics" = {
      name               = "diag-${local.vault_name}-metrics"
      target_resource_id = module.keyvault.ids[local.vault_name]
      enable_all_logs    = false
    }
    "workspace-metrics" = {
      name               = "diag-${local.nsp_law_name}-metrics"
      target_resource_id = local.nsp_law_id
      enable_all_logs    = false
    }
    (local.monitor_outside ? "workspace" : "second-workspace") = {
      target_resource_id = module.log_analytics.workspace_ids[local.diag_law_name]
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
# group. Role names are unique per tenant, so the name carries the resource group's.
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
# triggers. It is a diagnostic setting; the target is the workspace's SentinelHealth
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
# application id in Microsoft's first-party service principal table. Automation rules run
# playbooks as this principal.
data "azuread_service_principal" "sentinel" {
  count     = local.external ? 1 : 0
  client_id = "98785600-1bb7-4fb9-b9fa-19afe2c8a360"
}

# The playbook's connection to Microsoft Sentinel: a V2 (Logic App Standard) azuresentinel
# connection that signs in with a managed identity (parameterValueType Alternative, the shape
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
#   - app 1's identity: Microsoft Sentinel Responder on the workspace, the role for a
#     playbook that updates incidents (a comment is a write); Reader cannot comment;
#   - Sentinel's service principal: Microsoft Sentinel Automation Contributor on the resource group
#     that holds the playbook, which an automation rule needs before it can run it. The role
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
        app_name             = local.logic_app_1
        connection_name      = local.sentinel_connection
        sentinel_api_version = var.sentinel_api_version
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
# is the site id plus /workflows/<name> (the Microsoft.Web/sites/workflows type). The module is not
# on the Terraform Registry yet, hence the git source pinned to its 4.0.0 tag.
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
| <a name="module_app_service_environment"></a> [app\_service\_environment](#module\_app\_service\_environment) | libre-devops/app-service-environment/azapi | ~> 5.0, >= 5.0.1 |
| <a name="module_application_insights"></a> [application\_insights](#module\_application\_insights) | libre-devops/application-insights/azurerm | ~> 5.1 |
| <a name="module_ase_dns_records"></a> [ase\_dns\_records](#module\_ase\_dns\_records) | libre-devops/private-dns-records/azurerm | ~> 5.0 |
| <a name="module_automation_rule"></a> [automation\_rule](#module\_automation\_rule) | git::https://github.com/libre-devops/terraform-azapi-sentinel-automation-rules.git | 4.0.0 |
| <a name="module_data_collection"></a> [data\_collection](#module\_data\_collection) | libre-devops/data-collection/azurerm | ~> 5.2 |
| <a name="module_diagnostics"></a> [diagnostics](#module\_diagnostics) | libre-devops/diagnostic-settings/azurerm | ~> 5.1 |
| <a name="module_flow_log_storage"></a> [flow\_log\_storage](#module\_flow\_log\_storage) | libre-devops/storage-account/azurerm | ~> 5.2 |
| <a name="module_flow_logs"></a> [flow\_logs](#module\_flow\_logs) | libre-devops/network-watcher-flow-logs/azurerm | ~> 5.0 |
| <a name="module_keyvault"></a> [keyvault](#module\_keyvault) | libre-devops/keyvault/azurerm | ~> 5.1 |
| <a name="module_log_analytics"></a> [log\_analytics](#module\_log\_analytics) | libre-devops/log-analytics-workspace/azurerm | ~> 5.3 |
| <a name="module_logic_app_1_workflows"></a> [logic\_app\_1\_workflows](#module\_logic\_app\_1\_workflows) | ../../ | n/a |
| <a name="module_logic_app_2_workflows"></a> [logic\_app\_2\_workflows](#module\_logic\_app\_2\_workflows) | ../../ | n/a |
| <a name="module_logic_app_standard"></a> [logic\_app\_standard](#module\_logic\_app\_standard) | libre-devops/logic-app-standard/azurerm | ~> 5.2, >= 5.2.1 |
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
| <a name="input_ase_mode"></a> [ase\_mode](#input\_ase\_mode) | The ASE's mode. internal (the default) builds an internal (ILB) ASE with no public endpoint on any app. external builds an external ASE for Microsoft Sentinel playbooks: the apps answer on a public address restricted to the AzureSentinel service tag, Microsoft Sentinel is onboarded on the workspace, and an automation rule runs an incident playbook on app 1; runtime storage, the package fetch and the DCE stay private. The ASE's load balancing mode is fixed at creation, so changing this replaces the ASE. See the README's mode table. | `string` | `"internal"` | no |
| <a name="input_deny_other_outbound"></a> [deny\_other\_outbound](#input\_deny\_other\_outbound) | Deny every outbound connection the two NSGs do not allow by name (DenyAllOutbound at priority 4096 on both subnets). false leaves Azure's default outbound rules in charge, for turning the controls on one at a time. | `bool` | `true` | no |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Branch this was deployed from, for the tag module. | `string` | `"local"` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository this was deployed from, for the tag module. | `string` | `"terraform-azapi-logic-app-standard-workflows"` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Short region code used in resource names. | `string` | `"uks"` | no |
| <a name="input_monitor_private_link"></a> [monitor\_private\_link](#input\_monitor\_private\_link) | Reach Azure Monitor through an Azure Monitor private link scope (the default): the DCE, the main workspace and Application Insights take ingestion only through the scope's private endpoint. false builds no scope, private endpoint or Azure Monitor private DNS zone: the three accept ingestion on their public endpoints, authenticated with Microsoft Entra ID, the ASE subnet's NSG allows HTTPS to the AzureMonitor service tag, and the main workspace and the DCE stay outside the perimeter. Use false where the virtual network shares its private DNS with other networks: a scope's zones answer for every Azure Monitor resource, not only the ones in the scope. | `bool` | `true` | no |
| <a name="input_nsp_access_mode"></a> [nsp\_access\_mode](#input\_nsp\_access\_mode) | Access mode of every network security perimeter association. Enforced (the default) obeys only the perimeter's rules; Learning falls back to each resource's own firewall when no perimeter rule matches, which helps to find a request that Enforced blocks. Private endpoint traffic is not subject to the perimeter in either mode. | `string` | `"Enforced"` | no |
| <a name="input_package_sas_type"></a> [package\_sas\_type](#input\_package\_sas\_type) | How the package SAS is signed. user\_delegation (the default) uses the Azure CLI on the runner and leaves shared key access off on the package account. service is signed by ARM with the account key, for runners without the Azure CLI, and turns shared key access on for the package account only. | `string` | `"user_delegation"` | no |
| <a name="input_runner_address_prefixes"></a> [runner\_address\_prefixes](#input\_runner\_address\_prefixes) | Address prefixes of a self-hosted runner inside the VNet or a peered one, allowed through the private endpoint subnet's NSG on 443 to upload the package. Use with allow\_runner\_ip = false; the runner's network also needs the privatelink.blob.core.windows.net zone. | `list(string)` | `[]` | no |
| <a name="input_scm_ip_restriction_default_action"></a> [scm\_ip\_restriction\_default\_action](#input\_scm\_ip\_restriction\_default\_action) | External mode only: what each app's scm (Kudu) site does with public traffic no rule matches. Deny (the default) closes the public scm site completely. The ARM ZipDeploy this example uses works with Deny; set Allow if a deploy of your own fails with it. Internal mode leaves the scm site alone: it is on the internal load balancer. | `string` | `"Deny"` | no |
| <a name="input_sentinel_api_version"></a> [sentinel\_api\_version](#input\_sentinel\_api\_version) | External mode only: Microsoft.SecurityInsights api-version the playbook uses to read the incident back from Azure Resource Manager. | `string` | `"2025-09-01"` | no |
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
| <a name="output_outside_workspace_guid"></a> [outside\_workspace\_guid](#output\_outside\_workspace\_guid) | The workspace (customer) id of the workspace outside the perimeter, which holds metrics and the resource logs of everything that is not a perimeter member. In external mode it is the main workspace. |
| <a name="output_package_sha256"></a> [package\_sha256](#output\_package\_sha256) | Map of app name to its deployed package hash: the promotion and rollback record. |
| <a name="output_package_storage_account_name"></a> [package\_storage\_account\_name](#output\_package\_storage\_account\_name) | The deployment package account. The runner perimeter profile controls access to its public endpoint. |
| <a name="output_perimeter_workspace_guid"></a> [perimeter\_workspace\_guid](#output\_perimeter\_workspace\_guid) | The workspace (customer) id of the workspace inside the perimeter, which holds the perimeter's access logs and its members' resource logs. In internal mode it is the main workspace. |
| <a name="output_resource_group_name"></a> [resource\_group\_name](#output\_resource\_group\_name) | The example's resource group. The flow log lives in the regional Network Watcher group. |
| <a name="output_sentinel_automation_rule_id"></a> [sentinel\_automation\_rule\_id](#output\_sentinel\_automation\_rule\_id) | External mode: the automation rule that runs the playbook on every new incident; the workspace id is everything before /providers/Microsoft.SecurityInsights. Null in internal mode. |
| <a name="output_sentinel_connection_id"></a> [sentinel\_connection\_id](#output\_sentinel\_connection\_id) | External mode: the V2 azuresentinel connection the playbook uses. Null in internal mode. |
| <a name="output_sentinel_playbook_workflow_id"></a> [sentinel\_playbook\_workflow\_id](#output\_sentinel\_playbook\_workflow\_id) | External mode: the playbook, app 1's sentinel-incident workflow (site id plus /workflows/<name>), as the automation rule names it. Null in internal mode. |
| <a name="output_workspace_guid"></a> [workspace\_guid](#output\_workspace\_guid) | The main Log Analytics workspace (customer) id, for az monitor log-analytics query: the proof rows and, in external mode, Microsoft Sentinel. |
<!-- END_TF_DOCS -->
