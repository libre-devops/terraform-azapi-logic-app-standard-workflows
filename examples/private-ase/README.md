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

Two Logic App Standard apps on an internal (ILB) App Service Environment v3, fully private: runtime
storage, the deployment package fetch, the Azure Monitor ingestion path and an app-to-app call all
stay inside the VNet. Every supporting resource comes from a libre-devops Registry module; this
module deploys the workflows. Not part of the CI self-test.

## Cost and time

Read this before applying.

- **Time.** An ASE v3 takes 2 to 4 hours to create (Microsoft Learn says "more than one hour") and
  over an hour to delete. A proof run, apply to destroy, is about 8 hours of wall clock.
- **Floor.** An ASE v3 bills at least one Windows I1v2 instance per hour even when it is empty. The
  one I1v2 plan here is that instance, so the charge is not added twice.
- **Prices.** UK South retail prices from the
  [Azure Retail Prices API](https://prices.azure.com/api/retail/prices) on 18 December 2026, pay as
  you go, before tax:

  | Meter | Price | Here |
  |---|---|---|
  | App Service Isolated v2, Windows I1v2 | GBP 0.4308 (USD 0.565) per hour | 1 instance |
  | Private endpoint | GBP 0.0076 (USD 0.01) per hour | 10 endpoints |
  | Private DNS zone | GBP 0.3813 (USD 0.50) per month, plus GBP 0.305 per million queries | 9 zones |
  | Log Analytics ingestion | GBP 2.196 per GB after the free allowance | a few rows |

- **One 8 hour run:** about GBP 3.45 for the I1v2, GBP 0.61 for the endpoints, up to GBP 3.43 for
  the zones, and pennies for storage, ingestion and queries: under GBP 8 (about USD 10).
- **Forgotten for a month:** about GBP 315 for the I1v2 and GBP 55 for the endpoints.
- **No meter.** NSGs, the network security perimeter, the Azure Monitor private link scope, the DCE
  and the DCR have no meter in the retail price list. Microsoft Learn publishes no price for a
  network security perimeter either, so treat it as free but unconfirmed.

Destroy straight after the proof, and check that nothing is left behind.

## Why an App Service Environment, and why private

Microsoft's own comparison says private inbound access, or removing public exposure, does not on its
own need an ASE: a Workflow Standard (WS) plan with VNet integration and private endpoints gets
there. An ASE is for the rest of the list below.

| | WS plan, VNet integration, private endpoints | Internal ASE v3 |
|---|---|---|
| Compute | Dedicated workers, but the front ends and file servers are shared with other customers. | Single tenant: the whole environment, front ends included, is yours. Dedicated hosts are optional (I1v2 to I3v2, at extra cost). |
| Inbound | A private endpoint per app on the shared front ends, with public access turned off per app. The scm site uses the same endpoint through its own DNS record. | No public endpoint at all: every app and scm site answers on your internal load balancer's IP in the ASE subnet. |
| Outbound | Regional VNet integration, with route-all set per app. | All outbound traffic leaves from the ASE subnet by default, so one route table or firewall covers every app. |
| NSGs | Inbound through the private endpoint's subnet, outbound through the integration subnet. | Inbound and outbound on the ASE subnet, including the platform's non-HTTP ports. |
| Storage keys | Must stay on: Learn says key access cannot be disabled for Standard on the Workflow Service Plan. | Can be disabled once host storage authenticates with a managed identity (see the first caveat). |
| Scale | WS1 to WS3. | Isolated v2: I1v2 to I6v2 and memory-optimised I1mv2 to I5mv2 in UK South, up to 100 instances per plan and 200 per ASE. |
| Cost floor | Per plan instance. | One Windows I1v2 billed even when the ASE is empty: GBP 0.4308 an hour, about GBP 315 a month (UK South retail, 18 December 2026). |
| Change speed | Minutes. | Hours to create, slow to delete, and slower to scale out than the multitenant service. |

### Why it is a common enterprise pattern

- **Security baselines map straight onto it.** No public endpoints, all egress through a firewall,
  dedicated compute, and no shared-key storage (the built-in Azure Policy "Storage accounts should
  prevent shared key access"). An ASE gives the first three at environment level and makes the
  fourth possible.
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
  closed as not planned. The keyless path needs a host built with azapi. This example keeps keys on.
- **An ASE does not make managed API connectors private.** Managed connections are hosted in
  Microsoft's global, multitenant connector service and reached through each connection's
  `connectionRuntimeUrl`. For a fully private workflow use the built-in connectors, which run in the
  same process as the Logic Apps runtime: HTTP with a managed identity (as here), Service Bus, Blob
  and Key Vault among them.

### Where the reasons show up in this example

- **The internal ASE:** single-tenant compute, no public inbound, and environment-level networking.
- **Private runtime storage:** each app's account has public access off and four private
  endpoints, the shape the storage-key and firewall baselines expect.
- **Private package fetch:** the apps pull their package through a blob private endpoint; the only
  public address the package account admits is the runner's, and none with a VNet runner.
- **Private DCE and private link scope:** the DCE has no public endpoint and ingestion is private
  only, so a row in the workspace can only have arrived through the VNet.
- **App-to-app call over the internal load balancer:** inbound traffic between apps never leaves the
  ASE's VNet.
- **NSGs:** the subnet-level inbound control an ASE supports, with only the required ports open.
- **Network security perimeter:** one place that governs the public endpoints of the PaaS resources
  and logs every allowed and denied access.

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

## What it builds

| Part | Module |
|---|---|
| VNet with an ASE subnet (delegated, /24) and a private endpoint subnet | `libre-devops/network/azurerm` |
| One NSG per subnet; an optional rule for a VNet runner | `libre-devops/nsg/azurerm`, `libre-devops/nsg-rules/azurerm` |
| Internal ASE v3, its `<ase>.appserviceenvironment.net` zone and `@`, `*`, `*.scm` records | `libre-devops/app-service-environment/azurerm`, `libre-devops/private-dns-zone/azurerm`, `libre-devops/private-dns-records/azurerm` |
| One I1v2 Windows plan on the ASE, two Logic Apps with private runtime storage and Always On | `libre-devops/logic-app-standard/azurerm` |
| Eight runtime storage private endpoints, one package blob endpoint, one Azure Monitor endpoint | `libre-devops/private-endpoint/azurerm` |
| Package account with its `deployments` container | `libre-devops/storage-account/azurerm` |
| Workspace with the `LogicAppPrivateProof_CL` table; workspace-based Application Insights | `libre-devops/log-analytics-workspace/azurerm`, `libre-devops/application-insights/azurerm` |
| DCE (public access off) and logs ingestion DCR | `libre-devops/data-collection/azurerm` |
| Azure Monitor private link scope, ingestion private only | `libre-devops/monitor-private-link-scope/azurerm` |
| Network security perimeter and its access logs | `libre-devops/network-security-perimeter/azurerm`, `libre-devops/diagnostic-settings/azurerm` |
| Role grants (package writer, DCR publishers, the peer caller) | `libre-devops/role-assignment/azurerm` |
| The runner's IP | `libre-devops/get-ip-address/external` |
| The workflows, one package per app | this module |

App 1 runs `private-proof` (every five minutes, one row to the DCE) and `called-by-peer` (a Request
trigger that writes a row naming its caller). App 2 runs `private-proof` and `call-peer`, which asks
ARM for app 1's trigger callback URL with its own identity and posts to it. That URL's host is
`<app 1>.<ase>.appserviceenvironment.net`, which the VNet-linked ASE zone resolves to the internal
load balancer. The URL is fetched at run time, so it is never in Terraform state, and secure inputs
and outputs keep its SAS out of run history.

The workflows read the logs ingestion URI from the `LOGS_INGESTION_URI` app setting through
`parameters.json` (`@appsetting()` is documented there), so a rebuilt DCR changes an app setting,
not the package.

## What is private, and what still needs the runner's IP

- **Never public:** the apps and their scm sites (internal load balancer only), both runtime
  accounts, the DCE, Application Insights ingestion and workspace ingestion.
- **Public for the runner only:** the package upload is a data-plane write from wherever Terraform
  runs, so with `allow_runner_ip = true` (the default) the package account admits the runner's
  egress IP: firewall default Deny, no trusted-service bypass, and a perimeter inbound rule for that
  one address. The same rule lets the runner query the workspace for the proof below.
- **No network path needed:** minting the package SAS and starting ZipDeploy are ARM calls.

For a runner inside the VNet (or a peered one), set `allow_runner_ip = false` and pass its subnet
in `runner_address_prefixes`. The package account's public endpoint is then off, the perimeter has
no inbound rule, and the private endpoint subnet's NSG admits the runner on 443. The runner's
network must resolve `privatelink.blob.core.windows.net` to the private endpoint, and the
verification queries then run from inside the network too.

If the perimeter in Enforced mode blocks something unexpected during a live run, set
`nsp_access_mode = "Learning"`: each resource then falls back to its own firewall when no perimeter
rule matches, and the access logs show what Enforced would have denied.

## How to verify

Run these from `examples/private-ase` after the apply, from the runner's IP (the perimeter admits
nothing else to the workspace). Every command reads; none changes anything. Allow up to 30 minutes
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
#    rows from app 1 whose Message is "called by <app 2>" (the app-to-app call over the ILB).
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "LogicAppPrivateProof_CL | summarize rows = count(), last = max(TimeGenerated) by App, Workflow, Message"

# 3. The DCE has no public endpoint: prints Disabled.
az rest --method get \
  --url "https://management.azure.com$(terraform output -raw data_collection_endpoint_id)?api-version=2023-03-11" \
  --query properties.networkAcls.publicNetworkAccess --output tsv

# 4. The runtime accounts are off the public network; the package account denies by default with
#    no bypass.
az storage account list --resource-group "$rg" --output table \
  --query "[].{name:name, publicNetworkAccess:publicNetworkAccess, defaultAction:networkRuleSet.defaultAction, bypass:networkRuleSet.bypass}"

# 5. The ASE is internal.
az appservice ase show --name "$(terraform output -raw ase_name)" --resource-group "$rg" \
  --query "{name:name, internalLoadBalancingMode:internalLoadBalancingMode}" --output table

# 6. The perimeter's access logs: Private rows (NspPrivateInboundAllowed) for the runtime accounts
#    show the apps reaching storage through their private endpoints; Denied rows show public
#    attempts the perimeter refused.
az monitor log-analytics query --workspace "$ws" --output table \
  --analytics-query "NSPAccessLogs | summarize events = sum(coalesce(Count, 1)) by Category, TrafficType, ResultAction, ServiceResourceId"
```

To see a denial land in step 6, send one anonymous read to the package account from any network
other than the runner's (a phone hotspot will do). It returns 403 and is logged as
`NspPublicInboundPerimeterRulesDenied`:

```bash
curl -s -o /dev/null -w '%{http_code}\n' \
  "https://$(terraform output -raw package_storage_account_name).blob.core.windows.net/deployments?restype=container&comp=list"
```

## What only a live run proves

Validated and planned against a real subscription (104 resources); never applied. These rest on
Microsoft's documentation, not an observed run:

- that ARM ZipDeploy reaches the Kudu site of an app on an internal ASE, and that the apps fetch
  the package through the blob private endpoint;
- that the ASE builds on this subnet with default outbound access on and the NSGs in place;
- that rows reach the workspace through the DCE and the private link scope with ingestion private
  only, and that Application Insights telemetry follows the same path;
- that the callback URL's host is the ASE domain, resolves to the internal load balancer, and
  presents a certificate the HTTP action accepts;
- that the perimeter in Enforced mode lets the upload and the queries in from the runner's IP and
  leaves the private endpoints alone, and that Application Insights data still lands in a
  workspace inside the perimeter;
- that the subscription has Isolated v2 capacity in UK South.

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
# Two Logic App Standard apps on an internal (ILB) App Service Environment v3, with nothing on a
# public endpoint that does not have to be: runtime storage, the deployment package, the Azure
# Monitor ingestion path and app-to-app calls all go through the VNet. Every supporting resource
# comes from a libre-devops Registry module; this module (source "../../") deploys the workflows.
#
# COST AND TIME: read before applying. Not part of the CI self-test, on purpose.
#   - An ASE v3 takes 2 to 4 hours to create (Microsoft Learn says "more than one hour") and over
#     an hour to delete. A proof run, apply to destroy, is about 8 hours of wall clock.
#   - An ASE v3 bills at least one Windows I1v2 instance per hour, even when it is empty; the one
#     I1v2 plan below is that instance, so the charge is not added twice.
#   - UK South retail prices from https://prices.azure.com/api/retail/prices on 18 Dec 2026
#     (pay as you go, before tax): Windows I1v2 GBP 0.4308 (USD 0.565) per hour; a private
#     endpoint GBP 0.0076 (USD 0.01) per hour, ten here; a private DNS zone GBP 0.3813
#     (USD 0.50) per month, nine here, plus GBP 0.305 per million queries; Log Analytics ingestion
#     GBP 2.196 per GB after the free allowance.
#   - An 8 hour run: about GBP 3.45 for the I1v2, GBP 0.61 for the endpoints, up to GBP 3.43 for
#     the zones, pennies for storage, ingestion and queries: under GBP 8 (about USD 10).
#     Forgotten for a month it is about GBP 315 for the I1v2 and GBP 55 for the endpoints.
#   - NSGs, the network security perimeter, the private link scope, the DCE and the DCR have no
#     meter in the retail price list.
#   - Destroy straight after the proof, and check that nothing is left behind.
#
# Read the README's "How to verify" before applying: the proof is read-only commands against
# what this builds, not the apply succeeding. Blocks are ordered by dependency, top to bottom.
locals {
  location = "uksouth"

  rg_name   = "rg-${var.short}-${var.loc}-${terraform.workspace}-002"
  vnet_name = "vnet-${var.short}-${var.loc}-${terraform.workspace}-002"
  snet_ase  = "snet-ase-${local.vnet_name}"
  snet_pep  = "snet-pep-${local.vnet_name}"
  nsg_ase   = "nsg-ase-${var.short}-${var.loc}-${terraform.workspace}-002"
  nsg_pep   = "nsg-pep-${var.short}-${var.loc}-${terraform.workspace}-002"
  ase_name  = "ase-${var.short}-${var.loc}-${terraform.workspace}-002"
  ase_zone  = "${local.ase_name}.appserviceenvironment.net"
  plan_name = "asp-${var.short}-${var.loc}-${terraform.workspace}-002"

  # App 1 runs the scheduled proof and takes calls from app 2; app 2 runs the scheduled proof and
  # calls app 1 over the ASE's internal load balancer.
  logic_app_1 = "logic-${var.short}-${var.loc}-${terraform.workspace}-11"
  logic_app_2 = "logic-${var.short}-${var.loc}-${terraform.workspace}-12"

  sa_name    = "st${var.short}${var.loc}${terraform.workspace}002"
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
  # private link scope's five (blob is shared with storage); and the ASE's own zone, which makes
  # its apps and their scm sites resolve to the internal load balancer.
  private_dns_zones = [
    "privatelink.agentsvc.azure-automation.net",
    "privatelink.blob.core.windows.net",
    "privatelink.file.core.windows.net",
    "privatelink.monitor.azure.com",
    "privatelink.ods.opinsights.azure.com",
    "privatelink.oms.opinsights.azure.com",
    "privatelink.queue.core.windows.net",
    "privatelink.table.core.windows.net",
    local.ase_zone,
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
    # inbound (the internal load balancer) and outbound traffic both start here. Microsoft
    # documents no requirement either way on default outbound access for an ASE v3 subnet (the
    # ASE has its own worker outbound addresses), so it stays on rather than test an untried
    # combination in a multi-hour apply. A real deployment adds a NAT gateway or a route to a
    # firewall, which the ASE supports without restriction.
    (local.snet_ase) = {
      address_prefixes                = [local.ase_prefix]
      delegations                     = ["Microsoft.Web/hostingEnvironments"]
      default_outbound_access_enabled = true
    }

    # Every private endpoint: runtime storage, the package account and the Azure Monitor private
    # link scope. Private endpoint network policies on, so the NSG below applies to them.
    (local.snet_pep) = {
      address_prefixes                  = [local.pep_prefix]
      private_endpoint_network_policies = "Enabled"
    }
  }
}

# One NSG per subnet. The nsg module adds a deny-all inbound at priority 4096 and leaves outbound
# open, so only the allows below let traffic in.
#
# ASE subnet: app traffic on 80 and 443 from the VNet (which covers app-to-app calls through the
# internal load balancer), and the Azure Load Balancer health probe on 80, which Microsoft lists
# as the one rule an ASE v3 needs to stay operational. An ASE v3 has no management inbound.
module "nsg_ase" {
  source  = "libre-devops/nsg/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  name = local.nsg_ase

  security_rules = {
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
  }

  subnet_associations = { (local.snet_ase) = module.network.subnet_ids[local.snet_ase] }
}

# Private endpoint subnet: HTTPS (blob, queue, table, Azure Monitor) and SMB (the Azure Files
# content share) from the ASE subnet, nothing else.
module "nsg_pep" {
  source  = "libre-devops/nsg/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  name = local.nsg_pep

  security_rules = {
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
  }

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

# The internal ASE. Its apps have no public endpoint at all: they answer on the internal load
# balancer's IP in the ASE subnet, and so do their scm (Kudu) sites.
module "app_service_environment" {
  source  = "libre-devops/app-service-environment/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  tags              = module.tags.tags

  app_service_environments = {
    (local.ase_name) = {
      subnet_id                    = module.network.subnet_ids[local.snet_ase]
      internal_load_balancing_mode = "Web, Publishing"
      cluster_settings = {
        "DisableTls1.0" = "1"
      }
    }
  }
}

# <ase>.appserviceenvironment.net resolves to the internal load balancer inside the VNet: the
# apex, every app (*) and every scm site (*.scm).
module "ase_dns_records" {
  source  = "libre-devops/private-dns-records/azurerm"
  version = "~> 5.0"

  private_dns_zone_id = module.private_dns_zone.private_dns_zone_ids[local.ase_zone]
  tags                = module.tags.tags

  a_records = {
    "@"     = { records = module.app_service_environment.internal_inbound_ip_addresses[local.ase_name] }
    "*"     = { records = module.app_service_environment.internal_inbound_ip_addresses[local.ase_name] }
    "*.scm" = { records = module.app_service_environment.internal_inbound_ip_addresses[local.ase_name] }
  }
}

# The workspace and the custom table the proof rows land in. Ingestion from the internet is off,
# so rows only arrive through the private link scope; queries stay open (and the perimeter lets
# the runner's IP in) so the proof can be read from outside.
module "log_analytics" {
  source  = "libre-devops/log-analytics-workspace/azurerm"
  version = "~> 5.1"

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
module "data_collection" {
  source  = "libre-devops/data-collection/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  data_collection_endpoints = {
    (local.dce_name) = {
      description                   = "Logs ingestion for the private ASE proof, reached only through the private link scope."
      public_network_access_enabled = false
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

# The HOST: one Isolated v2 plan on the ASE and two apps on it. private_storage takes each app's
# runtime account off the public network and hands back its four storage private endpoint
# connections. An app on an ASE takes no virtual_network_subnet_id: it is already in the VNet.
module "logic_app_standard" {
  source  = "libre-devops/logic-app-standard/azurerm"
  version = "~> 5.1"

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

      # The system identity (the module's default) signs the Application Insights telemetry,
      # the posts to the DCE and, on app 2, the listCallbackUrl call to ARM.
      app_insights_connection_string       = module.application_insights.connection_strings[local.appi_name]
      app_insights_id                      = module.application_insights.ids[local.appi_name]
      grant_app_insights_metrics_publisher = true

      app_settings = {
        LOGS_INGESTION_URI = local.logs_ingestion_uri
      }

      # An Isolated v2 plan is a dedicated plan: without Always On the host idles and the
      # Recurrence triggers stop. 5.1.1 of the host module defaults this for Isolated plans;
      # set here so 5.1.0 behaves the same.
      site_config = {
        always_on = true
      }
    }
  }

  # The apps wait for their storage endpoints, the Azure Monitor endpoint and the zone links, so
  # the first start can reach storage and send telemetry privately.
  app_dependency_ids = concat(
    values(module.storage_private_endpoints.ids),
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

# The deployment package account, kept apart from the runtime accounts. Shared keys stay on
# because the package SAS is a service SAS, signed with the account key. The firewall denies by
# default with no trusted-service bypass: the ASE apps fetch the package through the blob private
# endpoint below, and the only public address let in is the runner's, for the upload. With
# allow_runner_ip = false (a runner inside the VNet) the public endpoint is off altogether.
module "package_storage" {
  source  = "libre-devops/storage-account/azurerm"
  version = "~> 5.1"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  storage_accounts = {
    (local.sa_name) = {
      shared_access_key_enabled     = true
      public_network_access_enabled = var.allow_runner_ip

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

# A network security perimeter around the PaaS resources that support one: the three storage
# accounts, the workspace and the DCE (Application Insights is covered through its workspace, as
# Microsoft documents). Private endpoint traffic is not subject to the perimeter, so the apps are
# unaffected; what it governs is the public endpoints, and in Enforced mode it replaces each
# resource's own firewall and trusted-service exceptions.
#
# Two profiles, not one: under Enforced, a resource whose public network access is Disabled still
# admits what its profile's rules allow. Putting the runtime accounts and the DCE in the runner's
# profile would open them to the runner's IP, so they sit in a profile with no rules at all.
module "nsp" {
  source  = "libre-devops/network-security-perimeter/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  network_security_perimeters = {
    (local.nsp_name) = {
      profiles = {
        # The package account (upload) and the workspace (verification queries) admit the runner.
        "runner" = {
          access_rules = var.allow_runner_ip ? {
            "allow-runner-inbound" = {
              direction        = "Inbound"
              address_prefixes = ["${module.runner_ip.public_ip_address}/32"]
            }
          } : {}
          associations = {
            "package"   = { resource_id = module.package_storage.ids[local.sa_name], access_mode = var.nsp_access_mode }
            "workspace" = { resource_id = module.log_analytics.workspace_ids[local.law_name], access_mode = var.nsp_access_mode }
          }
        }

        # Private endpoints only.
        "private" = {
          associations = merge(
            { for app in [local.logic_app_1, local.logic_app_2] : "${app}-storage" => {
              resource_id = module.logic_app_standard.storage_account_ids[app]
              access_mode = var.nsp_access_mode
            } },
            { "dce" = { resource_id = module.data_collection.data_collection_endpoint_ids[local.dce_name], access_mode = var.nsp_access_mode } },
          )
        }
      }
    }
  }
}

# The perimeter's access logs into the same workspace (table NSPAccessLogs), so the proof can show
# denied public attempts next to the rows the apps wrote. Microsoft samples these every 30 minutes.
module "nsp_diagnostics" {
  source  = "libre-devops/diagnostic-settings/azurerm"
  version = "~> 5.1"

  log_analytics_workspace_id = module.log_analytics.workspace_ids[local.law_name]

  diagnostic_settings = {
    "nsp" = {
      target_resource_id = module.nsp.ids[local.nsp_name]
      enable_all_metrics = false
    }
  }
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

# What the apps' identities may do:
#   - both post rows to the DCR (Monitoring Metrics Publisher on the DCR is the logs ingestion
#     role);
#   - app 2 asks ARM for app 1's trigger callback URL. Logic Apps Standard Operator is the
#     narrowest built-in role with the listCallbackUrl action (through
#     Microsoft.Web/sites/hostruntime/*), scoped to app 1 only. It also carries start, stop and
#     site write on that one app; a custom role holding only
#     Microsoft.Web/sites/hostruntime/webhooks/api/workflows/triggers/listCallbackUrl/action is
#     tighter where custom roles are allowed.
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
      role_names     = ["Logic Apps Standard Operator"]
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

# The CONTENT for app 1: the scheduled proof, and the workflow app 2 calls over the internal load
# balancer. Each app's package gets its own blob prefix (and local zip path).
module "logic_app_1_workflows" {
  source = "../../"

  logic_app_id = module.logic_app_standard.logic_app_ids[local.logic_app_1]

  package_storage = {
    storage_account_id = time_sleep.package_writer.triggers.storage_account_id
    container_name     = module.package_storage.containers["${local.sa_name}/${local.container}"].name
  }
  package_blob_prefix = local.logic_app_1

  extra_files = { "parameters.json" = local.parameters_json }

  workflows = {
    "private-proof" = {
      definition = templatefile("${path.module}/templates/private-proof.json.tftpl", { app_name = local.logic_app_1 })
    }
    "called-by-peer" = {
      definition = templatefile("${path.module}/templates/called-by-peer.json.tftpl", { app_name = local.logic_app_1 })
    }
  }
}

# The CONTENT for app 2: the scheduled proof, and the workflow that calls app 1. The callback URL
# is fetched from ARM at run time with app 2's identity, so it never sits in Terraform state; only
# app 1's resource id goes into the template.
module "logic_app_2_workflows" {
  source = "../../"

  logic_app_id = module.logic_app_standard.logic_app_ids[local.logic_app_2]

  package_storage = {
    storage_account_id = time_sleep.package_writer.triggers.storage_account_id
    container_name     = module.package_storage.containers["${local.sa_name}/${local.container}"].name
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
      })
    }
  }
}
```

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) | >= 2.5.0, < 3.0.0 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.0.0, < 6.0.0 |
| <a name="requirement_time"></a> [time](#requirement\_time) | >= 0.11.0, < 1.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | >= 5.0.0, < 6.0.0 |
| <a name="provider_time"></a> [time](#provider\_time) | >= 0.11.0, < 1.0.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_app_roles"></a> [app\_roles](#module\_app\_roles) | libre-devops/role-assignment/azurerm | ~> 5.0 |
| <a name="module_app_service_environment"></a> [app\_service\_environment](#module\_app\_service\_environment) | libre-devops/app-service-environment/azurerm | ~> 5.0 |
| <a name="module_application_insights"></a> [application\_insights](#module\_application\_insights) | libre-devops/application-insights/azurerm | ~> 5.1 |
| <a name="module_ase_dns_records"></a> [ase\_dns\_records](#module\_ase\_dns\_records) | libre-devops/private-dns-records/azurerm | ~> 5.0 |
| <a name="module_data_collection"></a> [data\_collection](#module\_data\_collection) | libre-devops/data-collection/azurerm | ~> 5.0 |
| <a name="module_log_analytics"></a> [log\_analytics](#module\_log\_analytics) | libre-devops/log-analytics-workspace/azurerm | ~> 5.1 |
| <a name="module_logic_app_1_workflows"></a> [logic\_app\_1\_workflows](#module\_logic\_app\_1\_workflows) | ../../ | n/a |
| <a name="module_logic_app_2_workflows"></a> [logic\_app\_2\_workflows](#module\_logic\_app\_2\_workflows) | ../../ | n/a |
| <a name="module_logic_app_standard"></a> [logic\_app\_standard](#module\_logic\_app\_standard) | libre-devops/logic-app-standard/azurerm | ~> 5.1 |
| <a name="module_monitor_private_endpoint"></a> [monitor\_private\_endpoint](#module\_monitor\_private\_endpoint) | libre-devops/private-endpoint/azurerm | ~> 5.1 |
| <a name="module_monitor_private_link_scope"></a> [monitor\_private\_link\_scope](#module\_monitor\_private\_link\_scope) | libre-devops/monitor-private-link-scope/azurerm | ~> 5.0 |
| <a name="module_network"></a> [network](#module\_network) | libre-devops/network/azurerm | ~> 5.0 |
| <a name="module_nsg_ase"></a> [nsg\_ase](#module\_nsg\_ase) | libre-devops/nsg/azurerm | ~> 5.1 |
| <a name="module_nsg_pep"></a> [nsg\_pep](#module\_nsg\_pep) | libre-devops/nsg/azurerm | ~> 5.1 |
| <a name="module_nsg_pep_runner_rules"></a> [nsg\_pep\_runner\_rules](#module\_nsg\_pep\_runner\_rules) | libre-devops/nsg-rules/azurerm | ~> 5.1 |
| <a name="module_nsp"></a> [nsp](#module\_nsp) | libre-devops/network-security-perimeter/azurerm | ~> 5.0 |
| <a name="module_nsp_diagnostics"></a> [nsp\_diagnostics](#module\_nsp\_diagnostics) | libre-devops/diagnostic-settings/azurerm | ~> 5.1 |
| <a name="module_package_private_endpoint"></a> [package\_private\_endpoint](#module\_package\_private\_endpoint) | libre-devops/private-endpoint/azurerm | ~> 5.1 |
| <a name="module_package_storage"></a> [package\_storage](#module\_package\_storage) | libre-devops/storage-account/azurerm | ~> 5.1 |
| <a name="module_package_writer"></a> [package\_writer](#module\_package\_writer) | libre-devops/role-assignment/azurerm | ~> 5.0 |
| <a name="module_private_dns_zone"></a> [private\_dns\_zone](#module\_private\_dns\_zone) | libre-devops/private-dns-zone/azurerm | ~> 5.2 |
| <a name="module_rg"></a> [rg](#module\_rg) | libre-devops/rg/azurerm | ~> 5.0 |
| <a name="module_runner_ip"></a> [runner\_ip](#module\_runner\_ip) | libre-devops/get-ip-address/external | ~> 4.0 |
| <a name="module_storage_private_endpoints"></a> [storage\_private\_endpoints](#module\_storage\_private\_endpoints) | libre-devops/private-endpoint/azurerm | ~> 5.1 |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/azurerm | ~> 4.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [time_sleep.package_writer](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [azurerm_client_config.current](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/client_config) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_allow_runner_ip"></a> [allow\_runner\_ip](#input\_allow\_runner\_ip) | Let the public IP of whatever runs Terraform reach the package account (firewall ip\_rules and a network security perimeter inbound rule) and the workspace (perimeter inbound rule, for the verification queries). Set false for a runner inside the VNet or a peered one: the package account's public endpoint is then off altogether, the perimeter has no inbound rule, and the runner reaches the package through its private endpoint (see runner\_address\_prefixes). | `bool` | `true` | no |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Branch this was deployed from, for the tag module. | `string` | `"local"` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository this was deployed from, for the tag module. | `string` | `"terraform-azapi-logic-app-standard-workflows"` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Short region code used in resource names. | `string` | `"uks"` | no |
| <a name="input_nsp_access_mode"></a> [nsp\_access\_mode](#input\_nsp\_access\_mode) | Access mode of every network security perimeter association. Enforced (the default) obeys only the perimeter's rules; Learning falls back to each resource's own firewall when no perimeter rule matches, for a live run that Enforced blocks unexpectedly. Private endpoint traffic is not subject to the perimeter in either mode. | `string` | `"Enforced"` | no |
| <a name="input_runner_address_prefixes"></a> [runner\_address\_prefixes](#input\_runner\_address\_prefixes) | Address prefixes of a self-hosted runner inside the VNet or a peered one, allowed through the private endpoint subnet's NSG on 443 to upload the package. Use with allow\_runner\_ip = false; the runner's network also needs the privatelink.blob.core.windows.net zone. | `list(string)` | `[]` | no |
| <a name="input_short"></a> [short](#input\_short) | Short organisation prefix used in resource names. | `string` | `"ldo"` | no |
| <a name="input_web_api_version"></a> [web\_api\_version](#input\_web\_api\_version) | Microsoft.Web api-version app 2's workflow uses for the listCallbackUrl call to ARM. | `string` | `"2024-04-01"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_ase_name"></a> [ase\_name](#output\_ase\_name) | The internal App Service Environment v3. |
| <a name="output_ase_zone"></a> [ase\_zone](#output\_ase\_zone) | The ASE's private DNS zone: every app answers on <app>.<this>, and its scm site on <app>.scm.<this>. |
| <a name="output_data_collection_endpoint_id"></a> [data\_collection\_endpoint\_id](#output\_data\_collection\_endpoint\_id) | The DCE the workflows post to; its public network access is disabled. |
| <a name="output_deployment_ids"></a> [deployment\_ids](#output\_deployment\_ids) | Map of app name to its ZipDeploy deployment record id: GET it through ARM to read the status (4 is success). |
| <a name="output_logic_app_ids"></a> [logic\_app\_ids](#output\_logic\_app\_ids) | Map of app name to its resource id. |
| <a name="output_logs_ingestion_uri"></a> [logs\_ingestion\_uri](#output\_logs\_ingestion\_uri) | The logs ingestion URI the workflows read from the LOGS\_INGESTION\_URI app setting. |
| <a name="output_package_sha256"></a> [package\_sha256](#output\_package\_sha256) | Map of app name to its deployed package hash: the promotion and rollback record. |
| <a name="output_package_storage_account_name"></a> [package\_storage\_account\_name](#output\_package\_storage\_account\_name) | The deployment package account: public only for the runner's IP, or not at all with allow\_runner\_ip = false. |
| <a name="output_resource_group_name"></a> [resource\_group\_name](#output\_resource\_group\_name) | The resource group holding everything this example builds. |
| <a name="output_workspace_guid"></a> [workspace\_guid](#output\_workspace\_guid) | The Log Analytics workspace (customer) id, for az monitor log-analytics query. |
<!-- END_TF_DOCS -->
