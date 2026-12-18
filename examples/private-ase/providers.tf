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
  }

  # azurerm 5 registers no resource providers by default, so name the ones this example needs:
  # the network, the ASE and its apps, storage, and Azure Monitor; external mode adds Microsoft
  # Sentinel.
  resource_providers_to_register = concat([
    "Microsoft.Insights",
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
