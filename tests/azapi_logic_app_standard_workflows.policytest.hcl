policytest {
  targets = ["azapi_logic_app_standard_workflows.policy.hcl"]
}

locals {
  deployment = "Microsoft.Web/sites/extensions@2024-04-01"
}

# What the module builds when only the required inputs are given, and package_storage. The address
# of the package is in sensitive_body, which is write-only.
resource "azapi_resource_action" "module_defaults" {
  attrs = {
    type = local.deployment
    body = null
  }
}

# A package the caller staged, at an address with no token in it.
resource "azapi_resource_action" "staged_package" {
  attrs = {
    type = local.deployment
    body = { properties = { packageUri = "https://packages.example.com/package.zip" } }
  }
}

# Other settings may stay in body while the address is in sensitive_body.
resource "azapi_resource_action" "address_not_in_body" {
  attrs = {
    type = local.deployment
    body = { properties = { appOffline = true } }
  }
}

resource "azapi_resource_action" "sas_in_body" {
  expect_failure = true
  attrs = {
    type = local.deployment
    body = { properties = { packageUri = "https://example.blob.core.windows.net/deployments/package.zip?sp=r&sig=example" } }
  }
}

resource "azapi_resource_action" "sas_that_starts_with_the_signature" {
  expect_failure = true
  attrs = {
    type = local.deployment
    body = { properties = { packageUri = "https://example.blob.core.windows.net/deployments/package.zip?sig=example&sp=r" } }
  }
}

resource "azapi_resource_action" "plain_http" {
  expect_failure = true
  attrs = {
    type = local.deployment
    body = { properties = { packageUri = "http://packages.example.com/package.zip" } }
  }
}

# Azure takes the type in any case, and so do the policies.
resource "azapi_resource_action" "type_in_lower_case" {
  expect_failure = true
  attrs = {
    type = "microsoft.web/sites/extensions@2024-04-01"
    body = { properties = { packageUri = "https://example.blob.core.windows.net/deployments/package.zip?sp=r&sig=example" } }
  }
}

# Other azapi actions are left alone, whatever their body holds.
resource "azapi_resource_action" "something_else" {
  attrs = {
    type = "Microsoft.Automation/automationAccounts/runbooks@2023-11-01"
    body = { properties = { packageUri = "http://example.blob.core.windows.net/deployments/package.zip?sp=r&sig=example" } }
  }
}
