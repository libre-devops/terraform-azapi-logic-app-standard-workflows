# These keep the address of a workflow package safe on its way to a Logic App Standard. In an HCP
# Terraform or Terraform Enterprise policy set they check every Microsoft.Web/sites/extensions request
# sent with azapi_resource_action, whichever module or resource block it comes from.
policy {
  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = ">= 2.11.0, < 3.0.0"
    }
  }
}

resource_policy "azapi_resource_action" "app_package_sas_not_in_state" {
  enforcement_level = "advisory"

  # Azure compares resource types without case.
  filter = core::startswith(core::lower(attrs.type), "microsoft.web/sites/extensions@")

  locals {
    # Null when the address is in sensitive_body, which Terraform never stores and no policy can read.
    package_uri = core::try(attrs.body.properties.packageUri, null)
  }

  enforce {
    condition     = local.package_uri != null ? core::length(core::regexall("[?&]sig=", local.package_uri)) == 0 : true
    error_message = "Move packageUri from body to sensitive_body, so that its SAS token is not stored in state. With the Libre DevOps module, use package_storage, and ignore this if you have to stage the package yourself with package_uri."
  }
}

resource_policy "azapi_resource_action" "app_package_over_https" {
  enforcement_level = "advisory"

  filter = core::startswith(core::lower(attrs.type), "microsoft.web/sites/extensions@")

  locals {
    package_uri = core::try(attrs.body.properties.packageUri, null)
  }

  enforce {
    condition     = local.package_uri != null ? core::startswith(core::lower(local.package_uri), "https://") : true
    error_message = "Set packageUri to an https address, so that nobody can read or change the package on its way to the app."
  }
}
