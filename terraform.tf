terraform {
  # Terraform 1.17 supports ephemeral commands and the apply-time SAS window.
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = ">= 2.11.0, < 3.0.0"
    }
    # AzureRM uploads the zip using the storage data plane.
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
    # The archive provider writes a local zip for the upload.
    archive = {
      source  = "hashicorp/archive"
      version = ">= 2.4.0, < 3.0.0"
    }
    # The ephemeral local_command that runs the Azure CLI to mint the user delegation SAS (the
    # default sas_type). 2.7.0 is the first release with the ephemeral resource.
    local = {
      source  = "hashicorp/local"
      version = ">= 2.7.0, < 3.0.0"
    }
  }
}
