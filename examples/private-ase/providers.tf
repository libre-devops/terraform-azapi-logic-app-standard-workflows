provider "azurerm" {
  features {
    # Azure creates a "Failure Anomalies - <name>" smart detector rule and an "Application
    # Insights Smart Detection" action group with the Application Insights component; neither is
    # in state, so without this the resource group delete fails the contains-resources check.
    resource_group {
      prevent_deletion_if_contains_resources = false
    }

    # The dedicated proof vault and its secrets must go with the test stack.
    key_vault {
      purge_soft_delete_on_destroy = true
    }

    # A Log Analytics workspace is only soft-deleted by default, and an apply under the same name
    # within 14 days recovers it, custom table included, which the data collection rule refuses
    # (InvalidOutputTable). Purging on destroy gives every apply a new workspace.
    log_analytics_workspace {
      permanently_delete_on_destroy = true
    }
  }

  # azurerm 5 registers no resource providers by default, so name the ones this example needs:
  # the network, the ASE and its apps, storage, and Azure Monitor; external mode adds Microsoft
  # Sentinel.
  resource_providers_to_register = concat([
    "Microsoft.Insights",
    "Microsoft.KeyVault",
    "Microsoft.ManagedIdentity",
    "Microsoft.Network",
    "Microsoft.OperationalInsights",
    "Microsoft.Storage",
    "Microsoft.Web",
  ], var.ase_mode == "external" ? ["Microsoft.SecurityInsights"] : [])

  # The package upload is an Entra data-plane write, not a shared key one.
  storage_use_azuread = true
}

provider "azapi" {}

# External mode looks up Microsoft Sentinel's service principal (Azure Security Insights) in
# Microsoft Entra ID; whatever runs Terraform needs to be able to read service principals.
provider "azuread" {}
