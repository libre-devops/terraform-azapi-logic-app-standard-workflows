provider "azurerm" {
  features {
    # Azure auto-creates a "Failure Anomalies - <name>" smart detector rule and an
    # "Application Insights Smart Detection" action group alongside the Application Insights
    # component; neither is in state, so without this the resource group delete fails the
    # provider's contains-resources check (proven in the first live run, 18 Dec 2026). The same
    # setting as libre-devops/application-insights' own examples.
    resource_group {
      prevent_deletion_if_contains_resources = false
    }

    # The dedicated proof vault and its secrets must go with the test stack.
    key_vault {
      purge_soft_delete_on_destroy = true
    }

    # azurerm only soft-deletes a Log Analytics workspace by default, and the next apply under the
    # same name within 14 days recovers it, custom table included. In the second live run (19 Dec
    # 2026) the data collection rule then failed on the recovered workspace's table with
    # InvalidOutputTable, before either app was created. Purging on destroy gives every run a new
    # workspace. Provider features can only be set in the root module, so this lives here.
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
