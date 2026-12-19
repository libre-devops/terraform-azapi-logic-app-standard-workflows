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
