provider "azurerm" {
  features {}

  # azurerm 5 registers no resource providers by default, so name the ones this example needs: the
  # Logic App Standard host with its plan and storage, and the package storage account.
  resource_providers_to_register = [
    "Microsoft.Storage",
    "Microsoft.Web",
  ]

  storage_use_azuread = true
}

provider "azapi" {}
