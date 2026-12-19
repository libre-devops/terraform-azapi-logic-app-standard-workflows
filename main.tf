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

  # Which signature the package SAS carries. user_delegation (the default) is signed with a user
  # delegation key the Azure CLI fetches with the runner's Entra token, so the package account can
  # have shared key access off. service is signed by the storage resource provider with the account
  # key, for runners without the Azure CLI, and needs shared key access on.
  sas_type             = local.build_package ? var.package_storage.sas_type : null
  user_delegation_sas  = local.sas_type == "user_delegation"
  service_sas          = local.sas_type == "service"
  sas_expiry_hours_str = local.build_package ? "${var.package_storage.sas_expiry_hours}h" : null

  # The package blob's name carries the content hash (see the blob below).
  package_blob_name = local.build_package ? "${var.package_blob_prefix}-${substr(data.archive_file.package[0].output_sha256, 0, 16)}.zip" : null

  # Store only the blob URL for packages built here. A caller-staged URI passes through unchanged.
  package_location = local.build_package ? azurerm_storage_blob.package[0].url : var.package_uri
}

# The SAS window. Ephemeral, like everything that touches the SAS. During the plan it is counted from
# plantimestamp(), which is known, so an unchanged package mints a token at plan time that the
# deployment never sends (see sensitive_body_version below) and plans no change. During the apply
# it is counted from the apply itself, so a saved plan applied hours later still gets a full window.
locals {
  sas_expiry = local.build_package ? timeadd(terraform.applying ? timestamp() : plantimestamp(), local.sas_expiry_hours_str) : null

  # The blob is named by account, container and name. --blob-url does not work with a login: on
  # that path the CLI passes its own credential object to BlobClient.from_blob_url, which raises
  # "Unsupported credential" once the user delegation key has been fetched (Azure CLI 2.90.0,
  # generate_sas_blob_uri).
  #
  # The name is conditional on the uploaded blob's URL, which is unknown until a new blob exists.
  # The argument list is therefore unknown until then, and that keeps the command out of the plan
  # for a new package (see the resource below).
  delegation_arguments = local.user_delegation_sas ? [
    "storage", "blob", "generate-sas",
    "--account-name", local.storage.resource_name,
    "--container-name", var.package_storage.container_name,
    "--name", azurerm_storage_blob.package[0].url != "" ? local.package_blob_name : "",
    "--permissions", "r",
    "--https-only",
    "--expiry", formatdate("YYYY-MM-DD'T'hh:mm'Z'", local.sas_expiry),
    "--auth-mode", "login",
    "--as-user",
    "--only-show-errors",
    "--output", "tsv",
  ] : []

  service_sas_request = local.service_sas ? {
    canonicalizedResource = "/blob/${local.storage.resource_name}/${var.package_storage.container_name}/${local.package_blob_name}"
    signedResource        = "b"
    signedPermission      = "r"
    signedProtocol        = "https"
    signedExpiry          = formatdate("YYYY-MM-DD'T'hh:mm:ss'Z'", local.sas_expiry)
  } : null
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

# The blob name carries the content hash, so a content change is a NEW blob and therefore a new
# blob URL, which is what re-triggers the deployment below. Overwriting one blob in place would
# leave the URL unchanged and the deploy would not fire.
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

# sas_type = "user_delegation" (the default). A read-only, https-only, blob-scoped user delegation
# SAS, signed with a user delegation key that the Azure CLI fetches from the account's blob service
# with the runner's own Entra token. No account key is involved, so the package account can (and by
# default in libre-devops/storage-account 5.2 does) have shared key access off.
#
# No ARM action mints a user delegation key or SAS (listAccountSas and listServiceSas are both
# key-signed), azurerm and azapi offer nothing for it, and Terraform has no HMAC function, so the
# CLI is the signer. The resource is ephemeral and its only consumer is a write-only argument, so
# the token never reaches the plan or the state.
#
# Its blob name argument is unknown until a new blob is uploaded: for a new package the command
# therefore runs during the apply, after the upload (which is the proof that the runner's
# data-plane role has propagated). For an unchanged package it runs during the plan too, and that
# token is thrown away.
#
# Needs: az on PATH, logged in as the identity Terraform uses (az login, or azure/login in GitHub
# Actions), a network path to the account's blob endpoint, and Storage Blob Data Contributor at
# account scope (generateUserDelegationKey is an account-level action, and the SAS only grants what
# the delegating identity itself can read). Not available on HCP Terraform or images without az.
ephemeral "local_command" "package_sas" {
  count = local.user_delegation_sas ? 1 : 0

  # A runner without Azure CLI can use package_storage.sas_type = "service".
  command   = "az"
  arguments = local.delegation_arguments

  # A non-zero exit is left to fail in the provider, on purpose: its error shows the command and
  # what the CLI wrote to stderr ("Please run 'az login'", AuthorizationPermissionMismatch, a name
  # that does not resolve), which is the fastest way to the cause. Terraform will not print an
  # ephemeral value in a condition's error message, so a postcondition could only say that the
  # command failed, never why. The postcondition below covers the one case the provider passes:
  # exit code 0 with nothing on stdout.
  lifecycle {
    postcondition {
      condition     = self.exit_code == 0 && try(trimspace(self.stdout) != "", false)
      error_message = "The Azure CLI returned no user delegation SAS for the package (az storage blob generate-sas --as-user --auth-mode login). The runner needs az on PATH, logged in as the identity Terraform uses (az login, or azure/login in GitHub Actions), a network path to the package account's blob endpoint, and Storage Blob Data Contributor on the package account at account scope; a role granted in the same apply can take a few minutes to reach the data plane. On a runner without the Azure CLI (HCP Terraform, images without az), set package_storage.sas_type = \"service\" and turn shared key access on for the package account."
    }
  }
}

# sas_type = "service". A read-only, https-only service SAS for the one package blob, signed by the
# storage resource provider (listServiceSas, an ARM control-plane action) with the account key, so
# no key is read by Terraform. For runners without the Azure CLI. The account must keep shared key
# access on, which the deployment's precondition checks. Ephemeral, so the token never reaches the
# state either.
ephemeral "azapi_resource_action" "package_sas" {
  count = local.service_sas ? 1 : 0

  type        = "Microsoft.Storage/storageAccounts@${var.storage_api_version}"
  resource_id = var.package_storage.storage_account_id
  action      = "ListServiceSas"
  method      = "POST"

  body = local.service_sas_request

  response_export_values = ["serviceSasToken"]
}

# The service SAS path only: the package account's shared key setting, read through the control
# plane without its keys. A service SAS is signed with the account key, and an account with shared
# key access off rejects every request authorised that way, so the platform could never fetch the
# package.
data "azapi_resource" "package_account" {
  count = local.service_sas ? 1 : 0

  type                   = "Microsoft.Storage/storageAccounts@${var.storage_api_version}"
  resource_id            = var.package_storage.storage_account_id
  response_export_values = ["properties.allowSharedKeyAccess"]
}

locals {
  # Both signers return the token without a leading question mark. It is ephemeral,
  # and marked sensitive so it is redacted wherever it might otherwise be shown.
  package_sas = (
    local.user_delegation_sas ? sensitive(try(trimspace(ephemeral.local_command.package_sas[0].stdout), "")) :
    local.service_sas ? sensitive(one(ephemeral.azapi_resource_action.package_sas[*].output.serviceSasToken)) :
    null
  )
}

# The deployment. ZipDeploy is an ARM control-plane call: the platform fetches the package itself,
# so nothing here needs the site's publishing credentials and basic auth can stay disabled.
#
# It is sent as an action, not a resource. The PUT answers 202 with a Location that polls to the
# deployment record, but ARM has no GET route for sites/extensions/ZipDeploy (404 "No route
# registered"). azapi_resource reads every resource back after creating it, so up to 5.0.x the
# deploy landed in seconds and Terraform then retried that 404 until its 30 minute timeout. An
# action polls the Location and never reads back. Observed live on 18 December 2026.
#
# When the module builds the package, the packageUri (blob URL plus SAS) goes in sensitive_body, a
# write-only argument: it is sent with the request and never stored. sensitive_body_version decides
# when azapi sends it: a new package is a new blob name, so it is sent; an unchanged package keeps
# the version, so the SAS minted during that plan is not sent and nothing changes. A new blob URL or
# api_version also replaces this resource through terraform_data.package_version, and a create
# always sends the whole body.
#
# A caller-staged package_uri is the caller's own value and stays in the plain body, as before.
resource "azapi_resource_action" "deploy" {
  type        = "Microsoft.Web/sites/extensions@${var.api_version}"
  resource_id = "${var.logic_app_id}/extensions/ZipDeploy"
  method      = "PUT"

  body = local.build_package ? null : {
    properties = {
      packageUri = var.package_uri
    }
  }

  sensitive_body = local.build_package ? {
    properties = {
      packageUri = "${azurerm_storage_blob.package[0].url}?${local.package_sas}"
    }
  } : null

  sensitive_body_version = local.build_package ? {
    "properties.packageUri" = local.package_blob_name
  } : null

  # The final poll returns the Kudu deployment record. A failed fetch or extract answers 200 with
  # provisioningState Failed and status 3; azapi's poller already treats that as an error (seen
  # live), and the postcondition is a second guard should a provider release stop doing so.
  response_export_values = ["properties.provisioningState", "properties.status", "properties.complete", "properties.end_time"]

  lifecycle {
    replace_triggered_by = [terraform_data.package_version]

    precondition {
      condition     = !local.service_sas || try(data.azapi_resource.package_account[0].output.properties.allowSharedKeyAccess, null) != false
      error_message = "package_storage.sas_type is \"service\", but the package storage account has shared key access turned off (allowSharedKeyAccess = false). A service SAS is signed with the account key, so the platform could never fetch the package. Either set package_storage.sas_type = \"user_delegation\" (the default; the runner then needs the Azure CLI, logged in, and Storage Blob Data Contributor on the account), or turn shared key access on for the package account (a separate deployment-package account, never the app's runtime storage)."
    }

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

# The deployment's identity: where the package lives (the blob URL, never its SAS, or the staged
# package_uri) and the api-version the request is sent with. A change to either replaces the
# deployment through replace_triggered_by, so the whole body, SAS included, is sent again; an
# in-place update would send only what sensitive_body_version says has changed.
resource "terraform_data" "package_version" {
  input = {
    package_location = local.package_location
    api_version      = var.api_version
  }
}
