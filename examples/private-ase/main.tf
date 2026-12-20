# Two Logic App Standard apps on an App Service Environment v3. ase_mode picks the build:
#
#   internal  (the default) An internal ASE: nothing has a public address.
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
# Not built with monitor_private_link = false; the README says when to leave it out.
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
  source = "git::https://github.com/libre-devops/terraform-azapi-logic-app-standard.git?ref=5.0.0"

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
