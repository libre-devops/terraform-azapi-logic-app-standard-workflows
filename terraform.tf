terraform {
  # 1.11 floor, matching terraform-azapi-logic-app-workflow: this module does not use write-only
  # attributes today, but the two are deployed side by side in the same roots and a split floor
  # is a support burden with no upside.
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = ">= 2.11.0, < 3.0.0"
    }
    # The package has to reach the platform through a URI it can GET, and neither azapi nor the
    # ARM control plane can carry bytes. azurerm uploads the blob; the read SAS comes from the
    # listServiceSas action through azapi, so no account key is read.
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
    # Builds the deployment zip from rendered content in memory. No files are written to disk, so
    # a plan in CI needs no working directory and nothing lands beside the configuration.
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
