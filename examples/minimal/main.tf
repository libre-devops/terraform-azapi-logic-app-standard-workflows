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

# The HOST. This module deliberately does not own it: plan, storage and site are the azurerm
# module's job, and duplicating a mature host module to make one call look tidier would be a
# worse trade than composing.
module "logic_app_standard" {
  source  = "libre-devops/logic-app-standard/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  logic_apps = {
    (local.logic_name) = {}
  }
}

# Somewhere to stage the deployment package. ARM carries no bytes, so the package has to sit
# somewhere the platform can GET it.
#
# Deliberately NOT the Logic App's own runtime storage account: that account holds the app's
# content share, state and run history, and mixing deployment artefacts into it makes the blast
# radius of a storage mistake much larger than it needs to be.
module "package_storage" {
  source  = "libre-devops/storage-account/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids[local.rg_name]
  location          = local.location
  tags              = module.tags.tags

  storage_accounts = {
    (local.sa_name) = {
      # The package SAS is a service SAS, which Azure signs with the account key.
      shared_access_key_enabled = true

      # Allow, deliberately, and this was PROVEN the hard way: an earlier version of this example
      # set default_action Deny with the AzureServices bypass to satisfy a Trivy finding, and the
      # live self-test failed with
      #
      #   checking for existing Blob "...zip" ... unexpected status 403 (This request is not
      #   authorized to perform this operation.)
      #
      # A deployment-package account has to be writable by the CI runner or agent doing the deploy
      # and readable by the app fetching the package, so denying by default breaks the deploy
      # rather than securing it.
      #
      # The working lockdowns are caller topology, not something an example can hardcode:
      #   - ip_rules allow-listing the build agent's egress IP and the app's outbound IPs, or
      #   - a private endpoint on the blob service with a self-hosted runner inside the VNet.
      #
      # Trivy AVD-AZU-0012 is waived for this example with that reasoning; see .trivyignore.yaml.
      network_rules = {
        default_action = "Allow"
      }
    }
  }
}

# No libre-devops module creates blob containers yet, so this one resource stays bare.
resource "azurerm_storage_container" "packages" {
  name                  = "deployments"
  storage_account_id    = module.package_storage.ids[local.sa_name]
  container_access_type = "private"
}

# The provider sets storage_use_azuread, so the package upload is an Entra data-plane write and
# whatever runs Terraform needs a blob data role on the package account. Owner on the subscription
# is not enough: data roles are separate, and the CI self-test failed with 403 "This request is not
# authorized to perform this operation using this permission" until this grant existed.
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

# A new role assignment takes a while to reach the storage data plane. The workflows module reads
# the account id through this resource, so the package upload waits for it.
resource "time_sleep" "package_writer" {
  create_duration = "180s"

  triggers = {
    storage_account_id = module.package_storage.ids[local.sa_name]
  }

  depends_on = [module.package_writer]
}

# The CONTENT. One workflow, rendered from a portal-shaped template with one scalar token, shipped
# as a package and deployed through the ARM ZipDeploy extension.
module "logic_app_workflows" {
  source = "../../"

  logic_app_id = module.logic_app_standard.logic_app_ids[local.logic_name]

  package_storage = {
    storage_account_id = time_sleep.package_writer.triggers.storage_account_id
    container_name     = azurerm_storage_container.packages.name
  }

  workflows = {
    "daily-greeting" = {
      definition = templatefile("${path.module}/templates/daily-greeting.json.tftpl", {
        greeting = "hello from ${local.logic_name}"
      })
    }
  }
}
