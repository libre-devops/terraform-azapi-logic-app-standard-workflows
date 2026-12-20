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

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
# Two Logic App Standard apps on an App Service Environment v3. ase_mode picks the build:
#
#   internal  (the default) An internal ASE: the apps have no public address.
#   external  An external ASE for Microsoft Sentinel playbooks: a public address that admits only
#             the AzureSentinel service tag.
#
# An ASE bills from its first hour, so this is not part of the CI self-test. Destroy it when you
# have finished. Blocks are ordered by dependency, top to bottom.
locals {
  location = "uksouth"

  external = var.ase_mode == "external"

  rg_name   = "rg-${var.short}-${var.loc}-${terraform.workspace}-002"
  vnet_name = "vnet-${var.short}-${var.loc}-${terraform.workspace}-002"
  snet_ase  = "snet-ase-${local.vnet_name}"
  snet_pep  = "snet-pep-${local.vnet_name}"
  nsg_ase   = "nsg-ase-${var.short}-${var.loc}-${terraform.workspace}-002"
  nsg_pep   = "nsg-pep-${var.short}-${var.loc}-${terraform.workspace}-002"
  ase_name  = "ase-${var.short}-${var.loc}-${terraform.workspace}-002"
  plan_name = "asp-${var.short}-${var.loc}-${terraform.workspace}-002"

  # The ASE's domain: every app's host name is <app>.<this suffix>.
  ase_zone = local.external ? "${local.ase_name}.p.azurewebsites.net" : "${local.ase_name}.appserviceenvironment.net"

  # App 2 calls app 1. In external mode app 1 also hosts the Sentinel playbook.
  logic_app_1 = "logic-${var.short}-${var.loc}-${terraform.workspace}-11"
  logic_app_2 = "logic-${var.short}-${var.loc}-${terraform.workspace}-12"

  # External mode only: app 1's host name, the playbook workflow and its Sentinel connection.
  app_1_host          = "${local.logic_app_1}.${local.ase_zone}"
  playbook_workflow   = "sentinel-incident"
  sentinel_connection = "azuresentinel"

  sa_name    = "st${var.short}${var.loc}${terraform.workspace}002"
  fl_sa_name = "stfl${var.short}${var.loc}${terraform.workspace}002"
  container  = "deployments"
  law_name   = "law-${var.short}-${var.loc}-${terraform.workspace}-002"
  appi_name  = "appi-${var.short}-${var.loc}-${terraform.workspace}-002"
  dce_name   = "dce-${var.short}-${var.loc}-${terraform.workspace}-002"
  dcr_name   = "dcr-${var.short}-${var.loc}-${terraform.workspace}-002"
  ampls_name = "ampls-${var.short}-${var.loc}-${terraform.workspace}-002"
  nsp_name   = "nsp-${var.short}-${var.loc}-${terraform.workspace}-002"

  # The main workspace and the DCE cannot be inside the perimeter in external mode (Sentinel is on
  # the workspace) or without the private link scope (the apps call the DCE's public endpoint).
  monitor_outside = local.external || !var.monitor_private_link

  # One workspace inside the perimeter and one outside (see the diagnostics below).
  second_law_name = "${local.monitor_outside ? "law-nsp" : "law-diag"}-${var.short}-${var.loc}-${terraform.workspace}-002"
  nsp_law_name    = local.monitor_outside ? local.second_law_name : local.law_name
  diag_law_name   = local.monitor_outside ? local.law_name : local.second_law_name

  address_space = "10.40.0.0/23"
  ase_prefix    = "10.40.0.0/24"
  pep_prefix    = "10.40.1.0/25"

  # The custom table the workflows write to, and the DCR stream that feeds it.
  proof_table  = "LogicAppPrivateProof_CL"
  proof_stream = "Custom-${local.proof_table}"

  # Storage zones, the zone for the app-to-app call (the ASE's own zone in internal mode, app 1's
  # host name in external mode) and, with the private link scope, the Azure Monitor zones. Without
  # the scope those must not exist: they would answer for every Azure Monitor resource.
  private_dns_zones = concat([
    "privatelink.blob.core.windows.net",
    "privatelink.queue.core.windows.net",
    "privatelink.table.core.windows.net",
    local.external ? local.app_1_host : local.ase_zone,
    ], var.monitor_private_link ? [
    "privatelink.agentsvc.azure-automation.net",
    "privatelink.monitor.azure.com",
    "privatelink.ods.opinsights.azure.com",
    "privatelink.oms.opinsights.azure.com",
  ] : [])

  # The logs ingestion URI goes into an app setting, so a rebuilt DCR does not change the package.
  logs_ingestion_uri = format(
    "%s/dataCollectionRules/%s/streams/%s?api-version=2023-01-01",
    module.data_collection.data_collection_endpoints[local.dce_name].logs_ingestion_endpoint,
    module.data_collection.data_collection_rule_immutable_ids[local.dcr_name],
    local.proof_stream,
  )

  # The workflows read that app setting through parameters.json.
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

  # LastUpdated changes on every plan, which would update every resource and replace the flow log.
  include_timestamp_tags = false
}

module "rg" {
  source  = "libre-devops/rg/azurerm"
  version = "~> 5.0"

  resource_groups = [{ name = local.rg_name, location = local.location, tags = module.tags.tags }]
}

# The public IP of whatever runs Terraform. It is the one public address let in, for the package
# upload and the queries.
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
    # The ASE's own subnet: delegated, with nothing else in it.
    (local.snet_ase) = {
      address_prefixes = [local.ase_prefix]
      delegations      = ["Microsoft.Web/hostingEnvironments"]
    }

    # Every private endpoint. Network policies are on, so the NSG below applies to them.
    (local.snet_pep) = {
      address_prefixes                  = [local.pep_prefix]
      private_endpoint_network_policies = "Enabled"
    }
  }
}


# ASE subnet. Inbound: app traffic from the VNet and the load balancer's health probe, which an
# ASE v3 needs. External mode adds HTTPS from the AzureSentinel service tag. Outbound: only what
# is allowed by name below, while deny_other_outbound is on.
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

    # TCP 20000-30000 between the plan's instances, needed once there is more than one.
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

    # Inside the ASE's own subnet: app to app, instance to instance and the ASE's infrastructure.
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

    # Every private endpoint, all HTTPS. There is no file share, so nothing uses SMB.
    "AllowPrivateEndpointsOutbound" = {
      priority                   = 210
      direction                  = "Outbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
      source_address_prefix      = local.ase_prefix
      destination_address_prefix = local.pep_prefix
    }

    # Managed identity tokens.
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

    # App 2 asks ARM for app 1's callback URL. In external mode the playbook reads the incident.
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
    # Everything else.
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
    # The Microsoft Sentinel connector runs in Microsoft's shared connector service.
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
    # Without the private link scope the DCE and Application Insights are reached publicly.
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

# Private endpoint subnet: HTTPS from the ASE subnet and nothing else.
module "nsg_pep" {
  source  = "libre-devops/nsg/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  name                         = local.nsg_pep
  apply_default_outbound_rules = false

  security_rules = merge({
    "AllowHttpsFromAse" = {
      priority                   = 100
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "443"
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

# A runner inside the VNet (allow_runner_ip = false) needs its own way in to the package endpoint.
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

# Every zone, linked to the VNet. In a hub and spoke estate these live in the hub: pass the hub's
# zone ids to the private-endpoint module instead.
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

# The ASE. Internal mode: the apps and their scm sites answer on the internal load balancer.
# External mode: they answer on a public address, and apps may have private endpoints.
# 5.0.1 or later, so the plan is created only after the ASE has finished its own writes.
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

# The main workspace and the custom table the workflows write to. Queries stay open so the rows
# can be read from outside.
module "log_analytics" {
  source  = "libre-devops/log-analytics-workspace/azurerm"
  version = "~> 5.3"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  log_analytics_workspaces = {
    # Public ingestion is off while the private link scope carries it.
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

    # The second workspace takes diagnostic settings only.
    (local.second_law_name) = {
      retention_in_days              = 30
      internet_ingestion_access_type = "Disabled"
      internet_query_access_type     = "Enabled"
    }
  }
}

# Workspace-based Application Insights for both apps. Ingestion needs a Microsoft Entra token.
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

# The data collection endpoint the workflows post to, and the rule that maps their stream onto the
# custom table. The table has to exist first, hence the depends_on.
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

# The Azure Monitor private link scope: ingestion only through its private endpoint, queries open.
# Built only with monitor_private_link = true; the README says when that is safe.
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

# The scope's private endpoint, registered in the Azure Monitor zones.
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

# The host: one Isolated v2 plan on the ASE and two apps on it, with no storage keys. Each app
# reaches its runtime account with an identity the module creates and gives the storage roles to.
# private_storage takes each account off the public network and returns its private endpoint
# connections.
#
# External mode: public access on, everything denied except the AzureSentinel service tag, and the
# scm site closed. public_network_access is set by name because an unset value turns public access
# off once the app has a private endpoint.
module "logic_app_standard" {
  source  = "libre-devops/logic-app-standard/azapi"
  version = "~> 5.0"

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
      service_plan_key = local.plan_name
      private_storage  = true

      # The system identity signs the telemetry, the posts to the DCE and app 2's call to ARM.
      app_insights_connection_string       = module.application_insights.connection_strings[local.appi_name]
      app_insights_id                      = module.application_insights.ids[local.appi_name]
      grant_app_insights_metrics_publisher = true

      app_settings = {
        LOGS_INGESTION_URI = local.logs_ingestion_uri
      }

      public_network_access = local.external ? "Enabled" : null

      # Without Always On a dedicated plan's host idles and the Recurrence triggers stop.
      site_config = {
        always_on = true

        # Nothing uses FTP: the content arrives through ARM.
        ftps_state    = "Disabled"
        http2_enabled = true

        ip_restriction_default_action = local.external ? "Deny" : null
        ip_restrictions = local.external ? [{
          # App Service refuses a description over 64 characters, or one with a comma or semicolon.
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

  # The first start needs the private endpoints and the DNS links in place.
  app_dependency_ids = concat(
    values(module.storage_private_endpoints.ids),
    values(module.monitor_private_endpoint.ids),
    values(module.private_dns_zone.vnet_link_ids),
  )
}

# Blob, queue and table endpoints on each app's runtime account.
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

# External mode only: a private endpoint on app 1 for app 2's call. Access restrictions do not
# apply to traffic through a private endpoint. There is no privatelink zone for an ASE app's name,
# so the record goes in a zone named after app 1's host name (below).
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

# Internal mode: the ASE's zone points every app and scm site at the internal load balancer.
# External mode: a zone named after app 1's host name points at its private endpoint, and every
# other name in the ASE's domain still resolves publicly.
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

# The package account. The apps fetch through its blob private endpoint. The firewall denies by
# default with no bypass, and admits only the runner's IP.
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

# The VNet flow log. Flow logs do not record App Service or private endpoint traffic, so it stays
# empty until something else joins the network. There is no traffic analytics: it does not support
# a workspace inside a network security perimeter.
#
# The watcher's id is written out, not read: a data source would be read again whenever the
# network changes, which replaces the flow log.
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
      # Kept outside the perimeter, which ignores the trusted services bypass Network Watcher uses.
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

# The runner profile can also admit callers with a managed identity from this subscription. The
# private profile never gets this rule: it would open the runtime accounts' public endpoints.
locals {
  subscription_access_rules = var.allow_subscription_identities ? {
    "allow-subscription-inbound" = {
      direction        = "Inbound"
      subscription_ids = ["/subscriptions/${data.azurerm_client_config.current.subscription_id}"]
    }
  } : {}
}

# The perimeter governs its members' public endpoints: in Enforced mode it replaces each member's
# own firewall. Private endpoint traffic is outside it, so the apps are unaffected.
#
# Two profiles: the runner's, which admits the runner, and a private one with no rules for the
# runtime accounts and the DCE.
#
# The main workspace and the DCE are members only where they can be (see monitor_outside).
module "nsp" {
  source  = "libre-devops/network-security-perimeter/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  network_security_perimeters = {
    (local.nsp_name) = {
      profiles = {
        # The package account and the workspace inside the perimeter admit the runner.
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
            local.monitor_outside ? {} : { "dce" = { resource_id = module.data_collection.data_collection_endpoint_ids[local.dce_name], access_mode = var.nsp_access_mode } },
          )
        }
      }
    }
  }
}

# Diagnostics, split by what a perimeter lets through. A member's resource logs are delivered only
# to a workspace in the same perimeter, so:
# - the workspace inside takes the perimeter's access logs and its members' resource logs;
# - the workspace outside takes every metric and everything that is not a member.
#
# Storage logs are set on each service (blob, queue, table). Left out: Application Insights, which
# already writes to the main workspace, and private endpoints and DNS zones, which only have metrics.
locals {
  nsp_law_id = module.log_analytics.workspace_ids[local.nsp_law_name]

  storage_diagnostic_services = {
    blob  = ["Capacity", "Transaction"]
    queue = ["Capacity", "Transaction"]
    table = ["Capacity", "Transaction"]
  }
  storage_log_categories = [for c in ["StorageRead", "StorageWrite", "StorageDelete"] : { category = c }]

  # The runtime accounts use blob, queue and table; the package account only blobs. The flow log
  # account is not a member.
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
    (local.monitor_outside ? "second-workspace" : "workspace") = {
      target_resource_id         = local.nsp_law_id
      log_analytics_workspace_id = local.nsp_law_id
      enable_all_metrics         = false
    }

    # Into the workspace outside: the members' metrics, and everything that is not a member.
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

# The package upload is a Microsoft Entra data-plane write, so whatever runs Terraform needs a
# blob data role on the package account.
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

# App 2's role on app 1: a custom role with only the trigger callback URL action. The nearest
# built-in role, Logic Apps Standard Operator, also allows run history, start, stop and site
# write. Role names are unique per tenant, so the name carries the resource group's.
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

# A new custom role takes a moment to become assignable.
resource "time_sleep" "peer_caller_role" {
  create_duration = "60s"

  triggers = {
    role_definition_id = module.peer_caller_role.role_definition_ids[local.peer_caller_role]
  }
}

# Both apps may post rows to the DCR. App 2 may ask ARM for app 1's callback URL, nothing more.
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

# A new role takes a while to reach the storage data plane. The workflows modules read the account
# id through this resource, so the uploads wait for the role, the perimeter rule and the endpoint.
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

# A diagnostic setting on an app restarts its deployment service, and a ZipDeploy that lands then
# fails. The workflows modules read each app's id through this resource, so they deploy after it.
resource "time_sleep" "apps_settled" {
  create_duration = "60s"

  triggers = {
    logic_app_1_id = module.logic_app_standard.logic_app_ids[local.logic_app_1]
    logic_app_2_id = module.logic_app_standard.logic_app_ids[local.logic_app_2]
  }

  depends_on = [module.diagnostics]
}

# External mode only, from here to the end: Microsoft Sentinel on the workspace, its health
# records, the playbook's connection and the role grants.
module "sentinel" {
  source  = "libre-devops/sentinel/azurerm"
  version = "~> 5.0"
  count   = local.external ? 1 : 0

  workspace_id = module.log_analytics.workspace_ids[local.law_name]
}

# Health monitoring, so SentinelHealth records each automation rule run and the playbook it starts.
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

# Microsoft Sentinel's own service principal (Azure Security Insights). Automation rules run
# playbooks as this principal.
data "azuread_service_principal" "sentinel" {
  count     = local.external ? 1 : 0
  client_id = "98785600-1bb7-4fb9-b9fa-19afe2c8a360"
}

# The playbook's connection to Microsoft Sentinel, signed in with a managed identity, with an access
# policy for app 1's identity. The connector runs in Microsoft's shared service, so app 1 reaches
# it outbound on the public network.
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

# App 1's identity gets Microsoft Sentinel Responder on the workspace, which a playbook needs to
# comment on an incident. Sentinel's service principal gets Microsoft Sentinel Automation
# Contributor on the resource group, which an automation rule needs to run a playbook there.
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

# The content for app 1: the scheduled proof and the workflow app 2 calls. External mode adds the
# Sentinel playbook, which has to be a Stateful workflow, and its connection.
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

  # The Sentinel connection in connections.json, with the audience the designer writes for it.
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

# The content for app 2: the scheduled proof and the workflow that calls app 1. The callback URL is
# fetched from ARM at run time, so it never sits in Terraform state.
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

# External mode only. The rule reads the playbook's id through this resource, so it waits for the
# role grants, the deployed package and three minutes for the grants to take effect.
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

# Every new incident runs the playbook. A Standard playbook's id is the site id plus /workflows/<name>.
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
| <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) | >= 2.12.0, < 3.0.0 |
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
| <a name="module_log_analytics"></a> [log\_analytics](#module\_log\_analytics) | libre-devops/log-analytics-workspace/azurerm | ~> 5.3 |
| <a name="module_logic_app_1_workflows"></a> [logic\_app\_1\_workflows](#module\_logic\_app\_1\_workflows) | ../../ | n/a |
| <a name="module_logic_app_2_workflows"></a> [logic\_app\_2\_workflows](#module\_logic\_app\_2\_workflows) | ../../ | n/a |
| <a name="module_logic_app_standard"></a> [logic\_app\_standard](#module\_logic\_app\_standard) | libre-devops/logic-app-standard/azapi | ~> 5.0 |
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
| <a name="input_allow_runner_ip"></a> [allow\_runner\_ip](#input\_allow\_runner\_ip) | Let the public IP of whatever runs Terraform reach the package account and the workspace inside the perimeter. Set false for a runner inside the VNet or a peered one, with runner\_address\_prefixes. | `bool` | `true` | no |
| <a name="input_allow_subscription_identities"></a> [allow\_subscription\_identities](#input\_allow\_subscription\_identities) | Let callers with a managed identity from this subscription reach the package account and the workspace inside the perimeter. The runtime storage accounts never get this rule. | `bool` | `true` | no |
| <a name="input_ase_mode"></a> [ase\_mode](#input\_ase\_mode) | internal (the default) builds an internal ASE with no public address. external builds an external ASE for Microsoft Sentinel playbooks, with a public address that admits only the AzureSentinel service tag. Changing it replaces the ASE. | `string` | `"internal"` | no |
| <a name="input_deny_other_outbound"></a> [deny\_other\_outbound](#input\_deny\_other\_outbound) | Deny every outbound connection the two NSGs do not allow by name. false leaves Azure's default outbound rules in place, for finding a fault. | `bool` | `true` | no |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Branch this was deployed from, for the tag module. | `string` | `"local"` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository this was deployed from, for the tag module. | `string` | `"terraform-azapi-logic-app-standard-workflows"` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Short region code used in resource names. | `string` | `"uks"` | no |
| <a name="input_monitor_private_link"></a> [monitor\_private\_link](#input\_monitor\_private\_link) | Build an Azure Monitor private link scope and send rows and telemetry through it. false builds none: the apps reach Azure Monitor's public endpoints with a Microsoft Entra token. Use true only where the network keeps its private DNS to itself. | `bool` | `false` | no |
| <a name="input_nsp_access_mode"></a> [nsp\_access\_mode](#input\_nsp\_access\_mode) | Access mode of every network security perimeter association. Enforced obeys only the perimeter's rules. Learning logs what the perimeter would deny and falls back to each resource's own firewall, for finding a fault. | `string` | `"Enforced"` | no |
| <a name="input_package_sas_type"></a> [package\_sas\_type](#input\_package\_sas\_type) | How the package link is signed. user\_delegation uses the Azure CLI on the runner and keeps shared key access off on the package account. service is signed by ARM with the account key, for a runner without the Azure CLI, and turns shared key access on for the package account only. | `string` | `"user_delegation"` | no |
| <a name="input_runner_address_prefixes"></a> [runner\_address\_prefixes](#input\_runner\_address\_prefixes) | Address prefixes of a runner inside the VNet or a peered one, allowed to the private endpoint subnet on 443. Use with allow\_runner\_ip = false. The runner's network also needs the privatelink.blob.core.windows.net zone. | `list(string)` | `[]` | no |
| <a name="input_scm_ip_restriction_default_action"></a> [scm\_ip\_restriction\_default\_action](#input\_scm\_ip\_restriction\_default\_action) | External mode only: what each app's scm (Kudu) site does with public traffic. Deny closes it, and the ARM ZipDeploy this example uses still works. Set Allow if a deployment of your own needs the scm site. | `string` | `"Deny"` | no |
| <a name="input_sentinel_api_version"></a> [sentinel\_api\_version](#input\_sentinel\_api\_version) | External mode only: the Microsoft.SecurityInsights api-version the playbook uses to read the incident. | `string` | `"2025-09-01"` | no |
| <a name="input_short"></a> [short](#input\_short) | Short organisation prefix used in resource names. | `string` | `"ldo"` | no |
| <a name="input_web_api_version"></a> [web\_api\_version](#input\_web\_api\_version) | The Microsoft.Web api-version app 2's workflow uses to ask ARM for the callback URL. | `string` | `"2024-04-01"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_ase_name"></a> [ase\_name](#output\_ase\_name) | The App Service Environment's name. |
| <a name="output_ase_zone"></a> [ase\_zone](#output\_ase\_zone) | The ASE's domain suffix: every app answers on <app>.<this>. |
| <a name="output_data_collection_endpoint_id"></a> [data\_collection\_endpoint\_id](#output\_data\_collection\_endpoint\_id) | The data collection endpoint the workflows post to. |
| <a name="output_deployment_ids"></a> [deployment\_ids](#output\_deployment\_ids) | Map of app name to its ZipDeploy record id. Read it through ARM for the status (4 is success). |
| <a name="output_logic_app_ids"></a> [logic\_app\_ids](#output\_logic\_app\_ids) | Map of app name to its resource id. |
| <a name="output_logs_ingestion_uri"></a> [logs\_ingestion\_uri](#output\_logs\_ingestion\_uri) | The logs ingestion URI the workflows read from the LOGS\_INGESTION\_URI app setting. |
| <a name="output_outside_workspace_guid"></a> [outside\_workspace\_guid](#output\_outside\_workspace\_guid) | The workspace (customer) id of the workspace outside the perimeter, which holds metrics and the logs of everything that is not a member. In external mode it is the main workspace. |
| <a name="output_package_sha256"></a> [package\_sha256](#output\_package\_sha256) | Map of app name to the hash of its deployed package. |
| <a name="output_package_storage_account_name"></a> [package\_storage\_account\_name](#output\_package\_storage\_account\_name) | The deployment package account. |
| <a name="output_perimeter_workspace_guid"></a> [perimeter\_workspace\_guid](#output\_perimeter\_workspace\_guid) | The workspace (customer) id of the workspace inside the perimeter, which holds the perimeter's access logs and its members' logs. In internal mode it is the main workspace. |
| <a name="output_resource_group_name"></a> [resource\_group\_name](#output\_resource\_group\_name) | The example's resource group. |
| <a name="output_sentinel_automation_rule_id"></a> [sentinel\_automation\_rule\_id](#output\_sentinel\_automation\_rule\_id) | External mode: the automation rule that runs the playbook on every new incident. Null in internal mode. |
| <a name="output_sentinel_connection_id"></a> [sentinel\_connection\_id](#output\_sentinel\_connection\_id) | External mode: the azuresentinel connection the playbook uses. Null in internal mode. |
| <a name="output_sentinel_playbook_workflow_id"></a> [sentinel\_playbook\_workflow\_id](#output\_sentinel\_playbook\_workflow\_id) | External mode: the playbook's id, app 1's sentinel-incident workflow. Null in internal mode. |
| <a name="output_workspace_guid"></a> [workspace\_guid](#output\_workspace\_guid) | The main workspace (customer) id, for az monitor log-analytics query. |
<!-- END_TF_DOCS -->
