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

Two Logic App Standard apps on an App Service Environment (ASE) v3, with as little as possible on
the public network. The apps reach their storage with a managed identity, so there are no storage
keys. They fetch their workflow package through a private endpoint, write rows to Log Analytics and
call each other inside the virtual network.

Every supporting resource comes from a libre-devops module, and this module deploys the workflows.
An ASE bills from its first hour, so the example is not part of the CI self-test.

## Do you need an ASE?

A Workflow Standard plan with VNet integration and private endpoints already takes Logic Apps off
the public network, for far less money and with changes that take minutes. The azurerm host
module's [`private` example](https://github.com/libre-devops/terraform-azurerm-logic-app-standard/tree/main/examples/private)
builds that. Choose an ASE v3 when you need one of these:

- compute that no other customer shares;
- network rules set once on a subnet (NSGs, routes, a firewall) that cover every app on it;
- runtime storage with shared key access turned off, which a Standard app
  [supports only on an ASE v3](https://learn.microsoft.com/azure/logic-apps/create-single-tenant-workflows-azure-portal#set-up-managed-identity-access-to-your-storage-account).

## Two modes

`ase_mode` picks the build. The mode is fixed when the ASE is created, so changing it later
replaces the ASE.

| | `internal` (default) | `external` |
|---|---|---|
| The apps answer on | An internal load balancer. There is no public address. | A public address that admits only the `AzureSentinel` service tag. |
| App 2 calls app 1 | Over the internal load balancer. | Through a private endpoint on app 1. |
| Microsoft Sentinel | Not built. | Enabled on the workspace, with a playbook on app 1 and an automation rule that runs it on every new incident. |

External mode exists because a Sentinel playbook starts from a trigger that Microsoft's cloud
calls, and that call needs a public address to land on. A playbook on an internal ASE cannot be
triggered.

![Libre DevOps - Internal ASE Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-Internal-mode.svg)

![Libre DevOps - External ASE Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-External-mode.svg)

## What it builds

- A virtual network with a subnet for the ASE and one for private endpoints, an NSG on each, and a
  VNet flow log.
- The ASE, one I1v2 plan and the two Logic Apps. The plan and the apps come from
  [`libre-devops/logic-app-standard/azapi`](https://registry.terraform.io/modules/libre-devops/logic-app-standard/azapi).
- A storage account for each app and a third for the deployment package. The apps reach all three
  through private endpoints.
- Two Log Analytics workspaces, Application Insights, a data collection endpoint and rule, and
  diagnostic settings on everything that supports them.
- A network security perimeter in `Enforced` mode around the storage accounts and one workspace.
- External mode only: Microsoft Sentinel, its connection, the playbook's role grants and the
  automation rule.

Each app runs `private-proof`, which writes a row to Log Analytics every five minutes. App 2 also
runs `call-peer`, which calls `called-by-peer` on app 1. In external mode app 1 runs
`sentinel-incident`, the playbook: it comments on the incident, reads it back and writes a row.

## No storage keys

The host module gives each app its own managed identity, with Storage Account Contributor, Storage
Blob Data Owner, Storage Queue Data Contributor and Storage Table Data Contributor on that app's
account and nothing else. Shared key access is off on both accounts and there is no file share, so
no key or connection string exists in an app setting, a vault or Terraform state. The module waits
three minutes after it grants the roles before it creates each app, because the host reads its
storage as soon as it starts.

## Cost and time

- An ASE v3 bills one I1v2 instance for every hour it exists, even when it is empty: about GBP 0.43
  an hour in UK South, or GBP 315 a month if you forget it. The plan here is that instance, so it
  is not charged twice.
- With the private endpoints and DNS zones, a month costs about GBP 355 in internal mode and
  GBP 360 in external mode, before logs. The private link scope adds about GBP 7.
- A full run (apply, check, destroy) takes 60 to 90 minutes and costs about GBP 1.
- In UK South the ASE took about 11 minutes to create and the plan about 16 more. Allow an hour:
  [an ASE can take that long](https://learn.microsoft.com/azure/app-service/environment/creation).
  The destroy took about 19 minutes.

Prices are UK South retail, pay as you go, before tax, from the
[Azure Retail Prices API](https://prices.azure.com/api/retail/prices).

## How to run

You need:

- Terraform 1.17 or later.
- The Azure CLI, signed in as the identity Terraform uses. It signs the link the apps fetch their
  package with (a user delegation SAS), so the package account needs no key. On a runner without
  the CLI, add `-var package_sas_type=service`.
- Permission to assign roles and to create a custom role. External mode also needs permission to
  read service principals in Microsoft Graph.

Resource names include the Terraform workspace name, and storage account names are global, so use
a new, short workspace name of lowercase letters and digits.

```bash
cd examples/private-ase
terraform init
terraform workspace new <name>
terraform apply                         # internal mode
terraform apply -var ase_mode=external  # or external mode
```

## Check it worked

Give it ten minutes after the apply: the first rows take a few minutes to show in a new table.

```bash
rg=$(terraform output -raw resource_group_name)
ws=$(terraform output -raw workspace_guid)

# The workflows are writing rows. call-peer has no line: called-by-peer writes the row for its call.
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "LogicAppPrivateProof_CL | summarize rows = count(), latest = max(TimeGenerated) by App, Workflow"

# The storage accounts: sharedKey is false on every one.
az storage account list --resource-group "$rg" --output table \
  --query "[].{name:name, publicAccess:publicNetworkAccess, sharedKey:allowSharedKeyAccess}"
```

In external mode, raise a test incident and read the playbook's comment on it a minute later. The
second command prints `<p>Handled by <app 1> on the ASE</p>`.

```bash
rule=$(terraform output -raw sentinel_automation_rule_id)
sentinel="https://management.azure.com${rule%%/automationRules/*}"
incident=$(cat /proc/sys/kernel/random/uuid)

az rest --method put --url "${sentinel}/incidents/${incident}?api-version=2025-09-01" \
  --body '{"properties": {"title": "private-ase example test incident", "severity": "Informational", "status": "New"}}' \
  --query properties.incidentNumber

az rest --method get --url "${sentinel}/incidents/${incident}/comments?api-version=2025-09-01" \
  --query "value[].properties.message" --output tsv
```

If no comment arrives, look at `SentinelHealth` in the workspace. It records each run of the
automation rule and why a playbook failed.

## Things to know

**Managed connectors do not run on the ASE.** They run in Microsoft's shared connector service.
Internal mode uses none. External mode uses one, Microsoft Sentinel, and the ASE subnet's NSG allows
outbound 443 to `AzureConnectors.UKSouth` for it.

**Sentinel rules cannot read the workspace inside the perimeter.** In external mode Sentinel is on
the main workspace, outside the perimeter. The storage accounts' logs go to the second workspace,
inside it, because an `Enforced` perimeter delivers a member's logs only to a workspace in the same
perimeter. An analytics rule that names the inside workspace is refused when you save it. To alert
on one account's logs, set that account's perimeter association to `Learning` and add a second
diagnostic setting that sends its logs to the main workspace.

**Logs are slow to start.** A new diagnostic setting can take up to 90 minutes to deliver its
first rows. That includes the second setting above.

**The flow log stays empty.** VNet flow logs do not record App Service or private endpoint
traffic, which is all this network holds. It is there for whatever you add later.

**Nothing here needs a firewall or a route table.** Every path the apps use is allowed by name in
the NSGs, and everything else is denied. If you add a firewall, the egress diagram lists what it
has to allow.

## Azure Monitor: no private link scope by default

The apps send rows and telemetry to Azure Monitor's public endpoints with a Microsoft Entra token,
through one NSG rule for the `AzureMonitor` service tag. Local authentication is off, and only the
two apps hold the role that can write rows.

`-var monitor_private_link=true` builds an Azure Monitor private link scope (AMPLS) and sends that
traffic through its private endpoint instead, with public ingestion off. Use it only where the
network keeps its private DNS to itself. On shared private DNS, the usual hub and spoke
arrangement, the scope's zones answer for every Azure Monitor resource, so every network on that
DNS starts sending its workspace queries and Application Insights telemetry to your scope, and in
Private Only mode those are refused for anything outside it. One workload's scope becomes
everyone's.

![Libre DevOps - AMPLS Shared DNS Diagram](https://raw.githubusercontent.com/libre-devops/terraform-azapi-logic-app-standard-workflows/main/docs/diagrams/export/private-ase-Why-no-private-link-scope.svg)

Set this before the first apply. Taking the scope off a built stack works, but replace the data
collection rule and endpoint in the same apply, or the endpoint can go on refusing public calls.
In internal mode the change also replaces the second workspace, so export what you need from it
first.

```bash
terraform apply -var monitor_private_link=false \
  -replace='module.data_collection.azurerm_monitor_data_collection_rule.this["dcr-ldo-uks-<name>-002"]' \
  -replace='module.data_collection.azurerm_monitor_data_collection_endpoint.this["dce-ldo-uks-<name>-002"]'
```

After that apply the workflows' rows can be refused with 403 for up to 30 minutes, until the new
rule's role assignments take effect. The runs succeed again without a change.

## The switches

| Variable | Default | Change it when |
|---|---|---|
| `ase_mode` | `internal` | You need Sentinel playbooks: `external`. |
| `monitor_private_link` | `false` | Azure Monitor traffic has to stay on a private endpoint, and the network keeps its private DNS to itself: `true`. |
| `package_sas_type` | `user_delegation` | The runner has no Azure CLI: `service`, which turns shared key access on for the package account only. |
| `allow_runner_ip` | `true` | The runner is inside the network: `false`, with its subnet in `runner_address_prefixes`. |
| `allow_subscription_identities` | `true` | Only the runner's IP should reach the package account: `false`. |
| `scm_ip_restriction_default_action` | `Deny` | A deployment of your own needs the scm site in external mode: `Allow`. |
| `nsp_access_mode` | `Enforced` | You are finding a fault: `Learning` logs what the perimeter would deny instead of denying it. |
| `deny_other_outbound` | `true` | You are finding a fault: `false` lets Azure's default outbound rules apply. |

If the workflows do not run and you cannot see why, apply with the perimeter, the outbound deny and
the package signer relaxed. Then turn them back on one apply at a time, and check the workflows
after each.

```bash
terraform apply -var nsp_access_mode=Learning -var deny_other_outbound=false -var package_sas_type=service
```

Changing `package_sas_type` on a built stack also needs
`-replace=module.logic_app_1_workflows.azapi_resource_action.deploy` and the same for
`logic_app_2_workflows`, so each app fetches its package again.

## Diagrams

The pages come from
[`docs/diagrams/private-ase.drawio`](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/private-ase.drawio).
`just diagrams` in the repository root exports them.

| Diagram | Shows |
|---|---|
| [Internal mode](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-Internal-mode.svg) | The default build. |
| [External mode](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-External-mode.svg) | The build with Microsoft Sentinel. |
| [Internal mode, with AMPLS](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-Internal-mode--with-AMPLS.svg) | Internal mode with the private link scope. |
| [External mode, with AMPLS](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-External-mode--with-AMPLS.svg) | External mode with the private link scope. |
| [Network boundary, ingress](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-Network-boundary--ingress.svg) | What reaches the deployment from outside, and what is refused. |
| [Network boundary, egress](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-Network-boundary--egress.svg) | What leaves the apps, by NSG rule. |
| [The controls](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-The-controls.svg) | Where each switch acts, with every NSG rule. |
| [Turning the controls on](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-Turning-the-controls-on.svg) | The fault-finding steps above. |
| [Why no private link scope](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-Why-no-private-link-scope.svg) | The shared DNS problem. |
| [Without a private link scope](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-Without-a-private-link-scope.svg) | The public Azure Monitor path the default build uses. |
| [One apply, step by step](https://github.com/libre-devops/terraform-azapi-logic-app-standard-workflows/blob/main/docs/diagrams/export/private-ase-One-apply--step-by-step.svg) | The order Terraform builds in, and the waits. |

## Teardown

Run `terraform destroy` in the same workspace as soon as you have finished, including after a
failed apply. Then check nothing is left. The flow log has its own check because it lives under the
shared regional Network Watcher, outside the resource group.

```bash
terraform state list                                  # prints nothing
az group exists --name "rg-ldo-uks-<name>-002"        # false
az network watcher flow-log list --location uksouth \
  --query "[?name=='fl-vnet-ldo-uks-<name>-002'].name" --output tsv   # prints nothing
```
