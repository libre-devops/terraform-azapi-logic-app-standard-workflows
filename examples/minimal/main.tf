locals {
  location   = "uksouth"
  rg_name    = "rg-${var.short}-${var.loc}-${terraform.workspace}-001"
  logic_name = "logic-${var.short}-${var.loc}-${terraform.workspace}-01"
  sa_name    = "st${var.short}${var.loc}${terraform.workspace}001"
}

module "tags" {
  source  = "libre-devops/tags/azurerm"
  version = "~> 4.0"

  cost_centre     = "1888/67"
  owner           = "platform@example.com"
  deployed_branch = var.deployed_branch
  deployed_repo   = var.deployed_repo
}

module "rg" {
  source  = "libre-devops/rg/azurerm"
  version = "~> 5.0"

  resource_groups = [{ name = local.rg_name, location = local.location, tags = module.tags.tags }]
}

# The host: plan, runtime storage and site. The workflows module never creates these.
module "logic_app_standard" {
  source  = "libre-devops/logic-app-standard/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  logic_apps = {
    (local.logic_name) = {
      # No Key Vault in this example. The private ASE example needs none for storage either: its
      # apps reach their runtime storage with a managed identity, so there is no key to keep.
      storage_connection_string_in_key_vault = false
    }
  }
}

# The package account. ZipDeploy sends only a URL, so the package sits in a blob the app fetches.
# It is a separate account from the app's runtime storage, which holds the app's state and run
# history.
module "package_storage" {
  source  = "libre-devops/storage-account/azurerm"
  version = "~> 5.2"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  storage_accounts = {
    (local.sa_name) = {
      containers = { deployments = {} }

      # Allow, so a hosted runner can write the package. With Deny and the AzureServices bypass
      # the upload fails with 403 "This request is not authorized to perform this operation":
      # the bypass covers the app fetching the package, not the runner writing it. To lock it
      # down, allow-list the runner's egress IP and the app's outbound IPs in ip_rules, or use a
      # blob private endpoint with a runner inside the VNet. Trivy AVD-AZU-0012 is waived for
      # this; see .trivyignore.yaml.
      network_rules = {
        default_action = "Allow"
      }
    }
  }
}

# The provider sets storage_use_azuread, so the upload uses Microsoft Entra ID and whatever runs
# Terraform needs a blob data role on the package account. Owner on the subscription is not
# enough: without this grant the upload fails with 403 "This request is not authorized to perform
# this operation using this permission".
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

# A new role assignment can take a few minutes to reach the storage data plane. The workflows
# module reads the account id through this resource, so the upload waits for it.
resource "time_sleep" "package_writer" {
  create_duration = "180s"

  triggers = {
    storage_account_id = module.package_storage.ids[local.sa_name]
  }

  depends_on = [module.package_writer, module.package_storage]
}

# The content: one workflow, rendered from a template with one token, deployed as a package
# through the ARM ZipDeploy extension.
module "logic_app_workflows" {
  source = "../../"

  logic_app_id = module.logic_app_standard.logic_app_ids[local.logic_name]

  package_storage = {
    storage_account_id = time_sleep.package_writer.triggers.storage_account_id
    container_name     = module.package_storage.containers["${local.sa_name}/deployments"].name
  }

  workflows = {
    "daily-greeting" = {
      definition = templatefile("${path.module}/templates/daily-greeting.json.tftpl", {
        greeting = "hello from ${local.logic_name}"
      })
    }
  }
}
