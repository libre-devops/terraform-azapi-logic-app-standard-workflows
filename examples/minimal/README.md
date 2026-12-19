<!--
  Header for the minimal example README. Edit this file, then regenerate the section between the
  markers from this folder:
  pwsh -NoProfile -Command "Import-Module LibreDevOpsHelpers -Force; Update-LdoReadmeWithTerraformDocs -CodePath . -ReadmeHeaderFile HEADER.md"
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Minimal example

One Logic App Standard app on its own WS1 plan, one workflow, and a separate package account from
the storage-account module. The environment comes from the Terraform workspace
(`terraform.workspace`), not a variable. Run it with `just e2e minimal`, which applies the stack
then always destroys it. The plan bills for every hour it exists, so do not leave it running.

Whatever runs Terraform needs the Azure CLI signed in as the same identity: the default package SAS
is signed by `az`. The example grants that identity Storage Blob Data Contributor on the package
account and waits 180 seconds for the role to reach the data plane before the upload.

The package account allows public network access, so a hosted runner can write to it. To lock it
down, allow-list the runner's egress IP or use a blob private endpoint with a runner inside the
VNet; see Private networking in the [module README](../../README.md).

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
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
```

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) | >= 2.11.0, < 3.0.0 |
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
| <a name="module_logic_app_standard"></a> [logic\_app\_standard](#module\_logic\_app\_standard) | libre-devops/logic-app-standard/azurerm | ~> 5.2 |
| <a name="module_logic_app_workflows"></a> [logic\_app\_workflows](#module\_logic\_app\_workflows) | ../../ | n/a |
| <a name="module_package_storage"></a> [package\_storage](#module\_package\_storage) | libre-devops/storage-account/azurerm | ~> 5.2 |
| <a name="module_package_writer"></a> [package\_writer](#module\_package\_writer) | libre-devops/role-assignment/azurerm | ~> 5.0 |
| <a name="module_rg"></a> [rg](#module\_rg) | libre-devops/rg/azurerm | ~> 5.0 |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/azurerm | ~> 4.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [time_sleep.package_writer](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [azurerm_client_config.current](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/client_config) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Branch this was deployed from, for the tag module. | `string` | `"local"` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository this was deployed from, for the tag module. | `string` | `"terraform-azapi-logic-app-standard-workflows"` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Short region code used in resource names. | `string` | `"uks"` | no |
| <a name="input_short"></a> [short](#input\_short) | Short organisation prefix used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_package_sha256"></a> [package\_sha256](#output\_package\_sha256) | The deployed package hash: the promotion and rollback record. |
| <a name="output_workflow_names"></a> [workflow\_names](#output\_workflow\_names) | Workflows deployed into the app. |
<!-- END_TF_DOCS -->
