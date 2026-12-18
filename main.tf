# Logic App Standard workflow content, deployed as one package through azapi.
#
# The design fact this module exists to encode: ON STANDARD, A WORKFLOW IS NOT AN ARM RESOURCE.
# There is no Microsoft.Web/sites/workflows type. A workflow is a file, <name>/workflow.json, in a
# package the Functions host loads, alongside connections.json and host.json. So the Consumption
# module's shape (one PUT per workflow, per-workflow lifecycle, deploy_tier ordering) has no
# equivalent here and is deliberately not imitated.
#
# What IS an ARM resource is the deployment itself: Microsoft.Web/sites/extensions named ZipDeploy,
# carrying a packageUri the platform fetches. That is the whole reason this module is azapi rather
# than a shell script:
#   - it is a control-plane call, so it needs NO basic-auth publishing profile. The azurerm
#     zip_deploy_file path does, which is why the Libre DevOps function app modules disable it and
#     tell you to push from outside Terraform.
#   - it plans, and the package hash is in the plan, so a content change is visible before apply.
#
# What it still cannot be is a per-workflow lifecycle. Removing a workflow means shipping a package
# without it. That is the platform's model, not a limitation of this module, and pretending
# otherwise would be the dishonest option.

locals {
  # The scaffolded Standard host.json. Overridable, but this is what a `func init` Standard project
  # is born with and what the portal expects to find. app_insights_enhanced_telemetry adds the
  # workflow runtime setting that switches Application Insights to the enhanced (v2) telemetry.
  default_host_json = jsonencode(merge(
    {
      version = "2.0"
      extensionBundle = {
        id      = "Microsoft.Azure.Functions.ExtensionBundle.Workflows"
        version = "[1.*, 2.0.0)"
      }
    },
    var.app_insights_enhanced_telemetry ? {
      extensions = {
        workflow = {
          Settings = {
            "Runtime.ApplicationInsightTelemetryVersion" = "v2"
          }
        }
      }
    } : {},
  ))

  # Each workflow becomes <name>/workflow.json. Two input shapes are accepted because both are
  # what Azure hands you: a Standard workflow.json already wrapped as {"definition": ..., "kind":
  # ...}, or a bare definition. A workflow definition has no top-level "definition" key of its own,
  # so the unwrap is unambiguous, exactly as in the Consumption module.
  #
  # The definition itself is never reshaped. That is what keeps a committed template diffable
  # against a fresh portal export.
  decoded = { for k, w in var.workflows : k => jsondecode(w.definition) }

  workflow_files = {
    for k, w in var.workflows : "${k}/workflow.json" => jsonencode({
      definition = try(local.decoded[k].definition, local.decoded[k])
      kind       = coalesce(w.kind, try(local.decoded[k].kind, null), "Stateful")
    })
  }

  # connections.json. The authentication block is written in the AZURE format, never the Visual
  # Studio Code format: locally a managed API connection authenticates with a Raw scheme and an
  # appsetting key, and releasing that shape unchanged is the classic Standard deployment failure.
  # ManagedServiceIdentity is what Azure expects, and what the app's own identity uses.
  #
  # authentication is the app reaching the connection's token store; connectionProperties is the
  # connection reaching its target, written only when target_audience is set. Each takes an
  # optional user-assigned identity; without one the platform uses the system-assigned identity.
  managed_api_connections = {
    for k, c in var.managed_api_connections : k => merge(
      {
        api                  = { id = c.managed_api_id }
        connection           = { id = c.connection_id }
        connectionRuntimeUrl = c.connection_runtime_url
        authentication = c.managed_identity_auth ? merge(
          { type = "ManagedServiceIdentity" },
          c.identity_id != null ? { identity = c.identity_id } : {},
        ) : { type = "Raw", scheme = "Key", parameter = "@appsetting('${k}-connectionKey')" }
      },
      c.target_audience != null ? {
        connectionProperties = {
          authentication = merge(
            { type = "ManagedServiceIdentity", audience = c.target_audience },
            c.target_identity_id != null ? { identity = c.target_identity_id } : {},
          )
        }
      } : {},
    )
  }

  connections_json = jsonencode(merge(
    length(local.managed_api_connections) > 0 ? { managedApiConnections = local.managed_api_connections } : {},
    length(var.service_provider_connections) > 0 ? { serviceProviderConnections = var.service_provider_connections } : {},
  ))

  package_files = merge(
    local.workflow_files,
    {
      "connections.json" = local.connections_json
      "host.json"        = coalesce(var.host_json, local.default_host_json)
    },
    var.extra_files,
  )

  build_package = var.package_uri == null
  output_path   = coalesce(var.package_output_path, "${path.root}/.terraform/${var.package_blob_prefix}-package.zip")

  storage = local.build_package ? provider::azurerm::parse_resource_id(var.package_storage.storage_account_id) : null

  # The package blob's name carries the content hash (see the blob below).
  package_blob_name = local.build_package ? "${var.package_blob_prefix}-${substr(data.archive_file.package[0].output_sha256, 0, 16)}.zip" : null
}

locals {
  # The URI the platform fetches. Either the blob just uploaded, with its read SAS, or whatever the
  # caller staged themselves. listServiceSas returns the token without the leading "?".
  package_uri = local.build_package ? "${azurerm_storage_blob.package[0].url}?${azapi_resource_action.package_sas[0].sensitive_output.serviceSasToken}" : var.package_uri
}

# The package, built in memory from rendered content. Nothing is read from disk, so a plan in CI
# needs no working tree beyond the configuration itself.
data "archive_file" "package" {
  count = local.build_package ? 1 : 0

  type        = "zip"
  output_path = local.output_path

  dynamic "source" {
    for_each = local.package_files
    content {
      content  = source.value
      filename = source.key
    }
  }
}

# Pins the SAS window to the package VERSION rather than to wall clock. A timestamp() in the SAS
# start would otherwise re-plan on every run for ever, which is the usual way this pattern rots.
resource "time_static" "sas" {
  count = local.build_package ? 1 : 0

  triggers = {
    package_sha256 = data.archive_file.package[0].output_sha256
  }
}

# The package account's shared key setting, read through the control plane without its keys. A
# service SAS is signed with the account key, and an account with shared key access turned off
# rejects every request authorised that way, so the platform could never fetch the package.
data "azapi_resource" "package_account" {
  count = local.build_package ? 1 : 0

  type                   = "Microsoft.Storage/storageAccounts@${var.storage_api_version}"
  resource_id            = var.package_storage.storage_account_id
  response_export_values = ["properties.allowSharedKeyAccess"]
}

# A read-only, https-only, short-lived SAS for the one package blob. It has one job: outlive the
# apply so the platform can GET the package once. The storage resource provider signs it
# (listServiceSas, an ARM control-plane action), so minting it reads no account key and no key or
# connection string reaches the state file. Only the SAS itself is kept, marked sensitive, because
# the packageUri has to carry it. (The blob upload is azurerm's: with storage_use_azuread on the
# caller's provider it uses Entra ID, otherwise azurerm fetches a key for it, without storing it.)
#
# The body is pinned to the package version through time_static and the hashed blob name, so an
# unchanged package plans no change here, and a new package changes the body, which runs the action
# again and yields a new SAS.
resource "azapi_resource_action" "package_sas" {
  count = local.build_package ? 1 : 0

  type        = "Microsoft.Storage/storageAccounts@${var.storage_api_version}"
  resource_id = var.package_storage.storage_account_id
  action      = "ListServiceSas"
  method      = "POST"

  body = {
    canonicalizedResource = "/blob/${local.storage.resource_name}/${var.package_storage.container_name}/${local.package_blob_name}"
    signedResource        = "b"
    signedPermission      = "r"
    signedProtocol        = "https"
    signedStart           = time_static.sas[0].rfc3339
    signedExpiry          = timeadd(time_static.sas[0].rfc3339, "${var.package_storage.sas_expiry_hours}h")
  }

  sensitive_response_export_values = ["serviceSasToken"]

  lifecycle {
    precondition {
      condition     = try(data.azapi_resource.package_account[0].output.properties.allowSharedKeyAccess, null) != false
      error_message = "The package storage account has shared key access turned off (allowSharedKeyAccess = false). The package SAS is a service SAS, signed with the account key, so the platform could never fetch the package. Use a separate deployment-package account with shared key access on (not the app's runtime storage), or stage the package yourself and set package_uri."
    }
  }
}

# The blob name carries the content hash, so a content change is a NEW blob and therefore a new
# packageUri, which is what re-triggers the deployment below. Overwriting one blob in place would
# leave packageUri unchanged and the deploy would not fire.
resource "azurerm_storage_blob" "package" {
  count = local.build_package ? 1 : 0

  name = local.package_blob_name
  # storage_container_id rather than the account/container name pair: azurerm 5 removed the pair.
  storage_container_id = "${var.package_storage.storage_account_id}/blobServices/default/containers/${var.package_storage.container_name}"
  type                 = "Block"
  source               = data.archive_file.package[0].output_path
  content_md5          = data.archive_file.package[0].output_md5
  content_type         = "application/zip"
}

# The deployment. ZipDeploy is an ARM control-plane call: the platform fetches the package itself,
# so nothing here needs the site's publishing credentials and basic auth can stay disabled.
#
# It is sent as an action, not a resource. The PUT answers 202 with a Location that polls to the
# deployment record, but ARM has no GET route for sites/extensions/ZipDeploy (404 "No route
# registered"). azapi_resource reads every resource back after creating it, so up to 5.0.x the
# deploy landed in seconds and Terraform then retried that 404 until its 30 minute timeout. An
# action polls the Location and never reads back. Observed live on 18 December 2026.
resource "azapi_resource_action" "deploy" {
  type        = "Microsoft.Web/sites/extensions@${var.api_version}"
  resource_id = "${var.logic_app_id}/extensions/ZipDeploy"
  method      = "PUT"

  body = {
    properties = {
      packageUri = local.package_uri
    }
  }

  # The final poll returns the Kudu deployment record. A failed fetch or extract answers 200 with
  # provisioningState Failed and status 3; azapi's poller already treats that as an error (seen
  # live), and the postcondition is a second guard should a provider release stop doing so.
  response_export_values = ["properties.provisioningState", "properties.status", "properties.complete", "properties.end_time"]

  lifecycle {
    replace_triggered_by = [terraform_data.package_version]

    postcondition {
      condition     = try(self.output.properties.provisioningState, "") != "Failed" && try(self.output.properties.status, 0) != 3
      error_message = "The ZipDeploy deployment failed (provisioningState Failed, Kudu status 3). The app's previous content is still in place. The usual causes are a package the app cannot fetch (SAS expired, blob missing, or package storage the app cannot reach over its network) and a malformed package. The app's deployment log is under Deployment Center, or GET <app id>/deployments."
    }
  }
}

# 5.0.x declared the deployment as azapi_resource.deploy. Forget it without a DELETE: there is
# nothing to delete, since the extension has no resource behind it.
removed {
  from = azapi_resource.deploy

  lifecycle {
    destroy = false
  }
}

# Carries the package identity into a replace trigger, so a content change re-runs the deployment
# rather than being a no-op update on an action-shaped resource.
resource "terraform_data" "package_version" {
  input = local.package_uri
}
