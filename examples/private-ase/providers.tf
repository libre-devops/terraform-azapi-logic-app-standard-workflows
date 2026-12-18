provider "azurerm" {
  features {}

  # azurerm 5 registers no resource providers by default, so name the ones this example needs:
  # the network, the ASE and its apps, storage, and Azure Monitor.
  resource_providers_to_register = [
    "Microsoft.Insights",
    "Microsoft.Network",
    "Microsoft.OperationalInsights",
    "Microsoft.Storage",
    "Microsoft.Web",
  ]

  # The package upload is an Entra data-plane write, not a shared key one.
  storage_use_azuread = true
}

provider "azapi" {}
