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
